#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

mod config;
mod engine;
mod icons;
mod install;
mod presets;
mod ui;

use crate::ui::{AppWindow, OpenGhastApp};
use fastframe_dirs::{App as DirApp, Mode};
use fastframe_instance::{Claim, Slot};
use fastframe_shell::{Shell, Waker};
use fastframe_tray::{Config as TrayConfig, MenuItem, Tray};
use std::path::PathBuf;
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, Ordering};

const DIRS: DirApp = DirApp {
    not_copied: &["instance", "openghast.log"],
    ..DirApp::new("openghast", "org", "openghast", "OpenGhast")
};

fn resolve_dirs() -> (PathBuf, PathBuf, bool) {
    let discovery = DIRS.discover(|_, _| Ok(()));
    let is_portable = matches!(discovery.mode, Mode::Portable { .. });
    if let Some(d) = discovery.dirs {
        return (d.config, d.state, is_portable);
    }
    let fallback = std::env::var_os("APPDATA")
        .map(|a| PathBuf::from(a).join("OpenGhast"))
        .unwrap_or_else(|| PathBuf::from("."));
    (fallback.clone(), fallback, is_portable)
}

fn run_self_test(config_dir: &std::path::Path) -> i32 {
    println!("OpenGhast v{} self-test", config::APP_VERSION);
    let elevated = engine::is_elevated();
    println!("ELEVATED={elevated}");

    match engine::discover_primary_nic() {
        Some(nic) => println!(
            "NIC_OK={} ({}) mtu={} speed={} eee={}",
            nic.friendly_name, nic.guid, nic.mtu, nic.link_speed_bps, nic.eee_supported
        ),
        None => {
            println!("NIC_MISSING");
            return 1;
        }
    }

    match engine::discover_max_path_mtu() {
        Some(mtu) => println!("MTU_OK={mtu}"),
        None => println!("MTU_OFFLINE"),
    }

    let ns = engine::capture_netsh_snapshot();
    println!(
        "NETSH_OK autotuning={:?} rss={:?} cong={:?}",
        ns.autotuning, ns.rss, ns.congestion
    );

    match config::import_ghast_dpapi_config() {
        Ok(g) => println!(
            "GHAST_DPAPI_OK latency={} resp={} tuning={} cong={}",
            g.latency, g.responsiveness, g.tuning, g.congestion_provider
        ),
        Err(e) => println!("GHAST_DPAPI_SKIP={e}"),
    }

    let defs = presets::default_presets();
    let json = serde_json::to_string(&defs).expect("serialize presets");
    let back: Vec<presets::Preset> = serde_json::from_str(&json).expect("deserialize presets");
    assert_eq!(back.len(), 3);
    println!("PRESETS_ROUNDTRIP_OK={}", back.len());

    let cfg = config::AppConfig::load_or_create(config_dir);
    println!("CONFIG_OK schema={} look={}", cfg.schema_version, cfg.look);
    println!("SELF_TEST_PASS");
    0
}

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let start_hidden = args
        .iter()
        .any(|a| a == "--start-hidden" || a == "--startup");
    let is_install = args.iter().any(|a| a == "--install");
    let is_uninstall = args.iter().any(|a| a == "--uninstall");
    let is_portable_cmd = args.iter().any(|a| a == "--portable");
    let is_self_test = args.iter().any(|a| a == "--self-test");
    let screenshot_path = args
        .iter()
        .position(|a| a == "--screenshot")
        .and_then(|i| args.get(i + 1))
        .map(PathBuf::from);
    let initial_tab = args
        .iter()
        .position(|a| a == "--tab")
        .and_then(|i| args.get(i + 1))
        .cloned();

    let (config_dir, state_dir, is_portable) = resolve_dirs();

    if is_self_test {
        std::process::exit(run_self_test(&config_dir));
    }
    if is_portable_cmd {
        let _ = install::enable_portable_here();
        return;
    }
    if is_install {
        let _ = install::install_to_pc();
        return;
    }
    if is_uninstall {
        let _ = install::uninstall_from_pc(&state_dir);
        return;
    }

    let waker = Waker::default();
    let show_flag = Arc::new(AtomicBool::new(false));

    // Single-instance guard via fastframe-instance
    let mut slot = Slot::new("org.openghast.OpenGhast");
    if let Some(scope) = DIRS.portable().instance_scope() {
        slot = slot.scoped(&scope);
    }
    let show_cb = Arc::clone(&show_flag);
    let waker_cb = waker.clone();
    let _instance_guard = match slot.claim("show", move |req| {
        if req == "show" {
            show_cb.store(true, Ordering::SeqCst);
            waker_cb.wake();
            Some("ok".to_owned())
        } else {
            None
        }
    }) {
        Claim::First(guard) => guard,
        Claim::Running(_) | Claim::Declined | Claim::Unanswered | _ => return,
    };

    // Native Windows tray icon via fastframe-tray
    let waker_tray = waker.clone();
    let tray = Tray::spawn(
        TrayConfig {
            id: "openghast",
            title: "OpenGhast".to_owned(),
            icon: icons::tray_icon_rgba,
            template_icon: None,
            themed_icon: false,
            menu: vec![
                MenuItem::action("show", "Show OpenGhast"),
                MenuItem::Separator,
                MenuItem::action("toggle", "Run"),
                MenuItem::Separator,
                MenuItem::action("quit", "Stop & Quit"),
            ],
        },
        move || waker_tray.wake(),
    );

    let mut app = OpenGhastApp::new(
        config_dir,
        state_dir,
        is_portable,
        tray,
        waker.clone(),
        show_flag,
        start_hidden,
    );
    if let Some(path) = screenshot_path {
        app.set_screenshot_target(path, initial_tab.as_deref());
    }

    let shell = Shell::new(app, &waker).start_hidden(start_hidden);
    let _ = shell.run(|lease| {
        let options = eframe::NativeOptions {
            viewport: egui::ViewportBuilder::default()
                .with_title("OpenGhast")
                .with_inner_size([820.0, 620.0])
                .with_min_inner_size([700.0, 540.0])
                .with_icon(icons::viewport_icon()),
            ..Default::default()
        };
        eframe::run_native(
            "OpenGhast",
            options,
            Box::new(move |cc| {
                let mut fonts = fastframe_fonts::FontSetup::default().definitions();
                let rendering = fastframe_text::detect();
                rendering.apply_to(&mut fonts);
                cc.egui_ctx.set_fonts(fonts);
                cc.egui_ctx
                    .all_styles_mut(|style| rendering.apply_to_visuals(&mut style.visuals));
                let mut held = lease.take(&cc.egui_ctx);
                held.apply_appearance(&cc.egui_ctx);
                Ok(Box::new(AppWindow(held)))
            }),
        )
    });
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn self_test_diagnostics() {
        let tmp = std::env::temp_dir().join("openghast_rs_unit_test");
        let _ = std::fs::remove_dir_all(&tmp);
        std::fs::create_dir_all(&tmp).unwrap();

        let rc = run_self_test(&tmp);
        assert_eq!(rc, 0, "run_self_test should succeed");

        // Verify Ghast JSON array & single-object preset import
        let defs = presets::default_presets();
        let arr_path = tmp.join("ghast_arr.json");
        presets::export_presets_to_file(&arr_path, &defs).unwrap();
        let imported = presets::import_presets_from_file(&arr_path).unwrap();
        assert_eq!(imported.len(), 3);
        assert_eq!(imported[0].name, "Responsive (Fastest)");

        let single_path = tmp.join("ghast_one.json");
        std::fs::write(&single_path, serde_json::to_string(&defs[1]).unwrap()).unwrap();
        let imported_one = presets::import_presets_from_file(&single_path).unwrap();
        assert_eq!(imported_one.len(), 1);
        assert_eq!(imported_one[0].config.latency, 128);

        let _ = std::fs::remove_dir_all(&tmp);
    }
}
