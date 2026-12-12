#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

mod config;
mod engine;
mod icons;
mod install;
mod presets;
mod ui;

use crate::ui::{AppWindow, OpenGhastApp};
use fastframe_dirs::App as DirApp;
use fastframe_instance::{Claim, Slot};
use fastframe_shell::{Shell, Waker};
use std::path::PathBuf;
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, Ordering};

const DIRS: DirApp = DirApp {
    not_copied: &["instance", "openghast.log"],
    ..DirApp::new("openghast", "org", "openghast", "OpenGhast")
};

/// Resolves config & state directories without using `%APPDATA%`:
/// - Installed (`C:\Program Files\OpenGhast\OpenGhast.exe`): stores everything in `C:\Program Files\OpenGhast`.
/// - Portable (`openghast-portable.txt` next to exe): stores everything beside `OpenGhast.exe`.
/// - Standalone (downloaded exe before installing): uses `C:\Program Files\OpenGhast` if already installed,
///   otherwise beside the executable.
fn resolve_dirs() -> (PathBuf, PathBuf, bool) {
    let exe_dir = std::env::current_exe()
        .ok()
        .and_then(|p| p.parent().map(PathBuf::from))
        .unwrap_or_else(|| PathBuf::from("."));

    if install::is_running_installed() {
        let dir = install::installed_dir().unwrap_or(exe_dir);
        return (dir.clone(), dir, false);
    }
    if install::is_portable_here() {
        return (exe_dir.clone(), exe_dir, true);
    }
    if install::is_installed_on_pc() {
        if let Some(dir) = install::installed_dir() {
            return (dir.clone(), dir, false);
        }
    }
    (exe_dir.clone(), exe_dir, false)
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
    let is_check_update = args.iter().any(|a| a == "--check-update");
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
    if is_check_update {
        match install::check_github_update() {
            Ok(info) => {
                println!(
                    "CURRENT={} LATEST={} AVAILABLE={} ASSET={}",
                    config::APP_VERSION,
                    info.latest_version,
                    info.update_available,
                    info.download_url.as_deref().unwrap_or("none")
                );
                std::process::exit(0);
            }
            Err(err) => {
                eprintln!("UPDATE_CHECK_ERR={err}");
                std::process::exit(1);
            }
        }
    }
    if is_portable_cmd {
        let _ = install::enable_portable_here();
        return;
    }
    if is_install {
        let _ = install::install_to_pc(None, true, Some(&config_dir));
        return;
    }
    if is_uninstall {
        // Ask any running tray-minimized instance to restore tweaks and exit cleanly first.
        let slot = Slot::new("org.openghast.OpenGhast");
        if matches!(slot.claim("quit", |_| None), Claim::Running(_)) {
            std::thread::sleep(std::time::Duration::from_millis(500));
        }
        let _ = install::uninstall_from_pc(&state_dir);
        return;
    }

    fastframe_titlebar::init();
    fastframe_titlebar::set_enabled(true);

    let waker = Waker::default();
    let show_flag = Arc::new(AtomicBool::new(false));
    let remote_quit_flag = Arc::new(AtomicBool::new(false));
    let is_screenshot = screenshot_path.is_some();

    // Single-instance guard via fastframe-instance (skip in screenshot capture mode).
    // Include our executable fingerprint in the handshake so launching a DIFFERENT / NEWER
    // downloaded OpenGhast.exe takes over from an older tray instance instead of opening the old UI!
    let my_fp = install::current_exe_fingerprint();
    let _instance_guard = if !is_screenshot {
        let make_slot = || {
            let mut slot = Slot::new("org.openghast.OpenGhast");
            if let Some(scope) = DIRS.portable().instance_scope() {
                slot = slot.scoped(&scope);
            }
            slot
        };
        let hello_msg = format!("show|{my_fp}");
        let try_claim = |req_msg: &str| {
            let show_cb = Arc::clone(&show_flag);
            let quit_cb = Arc::clone(&remote_quit_flag);
            let waker_cb = waker.clone();
            let own_fp = my_fp.clone();
            make_slot().claim(req_msg, move |req| {
                if req == "quit" {
                    quit_cb.store(true, Ordering::SeqCst);
                    waker_cb.wake();
                    Some("quitting".to_owned())
                } else if let Some(other_fp) = req.strip_prefix("show|") {
                    if other_fp == own_fp {
                        show_cb.store(true, Ordering::SeqCst);
                        waker_cb.wake();
                        Some("same".to_owned())
                    } else {
                        // A newer or different OpenGhast.exe wants to take over; exit cleanly.
                        quit_cb.store(true, Ordering::SeqCst);
                        waker_cb.wake();
                        Some("replaced".to_owned())
                    }
                } else if req == "show" {
                    show_cb.store(true, Ordering::SeqCst);
                    waker_cb.wake();
                    Some("same".to_owned())
                } else {
                    None
                }
            })
        };

        match try_claim(&hello_msg) {
            Claim::First(guard) => Some(guard),
            Claim::Running(reply) if reply == "same" => return,
            Claim::Running(_) | Claim::Declined | Claim::Unanswered | _ => {
                // Another (older or different) OpenGhast.exe was running in the tray.
                // Give it a brief moment to exit cleanly if it understood our handshake;
                // if it is an older build that ignored it, close the stale instance and take over.
                std::thread::sleep(std::time::Duration::from_millis(300));
                match try_claim(&hello_msg) {
                    Claim::First(guard) => Some(guard),
                    _ => {
                        install::stop_other_instances();
                        std::thread::sleep(std::time::Duration::from_millis(200));
                        match try_claim(&hello_msg) {
                            Claim::First(guard) => Some(guard),
                            _ => None,
                        }
                    }
                }
            }
        }
    } else {
        None
    };

    let mut app = OpenGhastApp::new(
        config_dir,
        state_dir,
        is_portable,
        waker.clone(),
        show_flag,
        remote_quit_flag,
        start_hidden,
        is_screenshot,
    );
    if let Some(path) = screenshot_path {
        app.set_screenshot_target(path, initial_tab.as_deref());
    }

    let shell = Shell::new(app, &waker).start_hidden(start_hidden);
    let _ = shell.run(|lease| {
        let options = eframe::NativeOptions {
            viewport: egui::ViewportBuilder::default()
                .with_title("OpenGhast")
                .with_decorations(!fastframe_titlebar::enabled())
                .with_inner_size([840.0, 680.0])
                .with_min_inner_size([720.0, 580.0])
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
                icons::install_svg_icons(&cc.egui_ctx);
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

        let defs = presets::default_presets();
        let arr_path = tmp.join("ghast_arr.json");
        presets::export_presets_to_file(&arr_path, &defs).unwrap();
        let imported = presets::import_presets_from_file(&arr_path).unwrap();
        assert_eq!(imported.len(), 3);
        assert_eq!(imported[0].name, "Low Latency");

        let single_path = tmp.join("ghast_one.json");
        std::fs::write(&single_path, serde_json::to_string(&defs[1]).unwrap()).unwrap();
        let imported_one = presets::import_presets_from_file(&single_path).unwrap();
        assert_eq!(imported_one.len(), 1);
        assert_eq!(imported_one[0].config.latency, 128);

        let _ = std::fs::remove_dir_all(&tmp);
    }

    #[test]
    fn import_preset_for_hab_json() {
        let tmp = std::env::temp_dir().join("openghast_hab_test");
        let _ = std::fs::remove_dir_all(&tmp);
        std::fs::create_dir_all(&tmp).unwrap();

        let hab_json = r#"[
  {
    "id": 1796376351988,
    "name": "Preset for Hab",
    "config": {
      "smartPackets": true,
      "latency": 1,
      "responsiveness": 1,
      "tuning": "highly restricted",
      "isConnectionStable": true,
      "competitiveMode": true,
      "connectionType": "fiber",
      "packetsDelay": 0,
      "networkPriority": 0,
      "congestionProvider": "cubic",
      "ghastPriorityMode": true,
      "networkPowerSaving": true,
      "mtu": 0
    }
  }
]"#;
        let p = tmp.join("preset_for_hab.json");
        std::fs::write(&p, hab_json).unwrap();
        let imported = presets::import_presets_from_file(&p).expect("preset_for_hab must import");
        assert_eq!(imported.len(), 1);
        let item = &imported[0];
        assert_eq!(item.name, "Preset for Hab");
        assert!(item.config.smart_packets);
        assert_eq!(item.config.latency, 1);
        assert_eq!(item.config.responsiveness, 1);
        assert_eq!(item.config.tuning, "highly restricted");
        assert!(item.config.is_connection_stable);
        assert!(item.config.competitive_mode);
        assert_eq!(item.config.connection_type, "fiber");
        assert_eq!(item.config.packets_delay, 0);
        assert_eq!(item.config.network_priority, 0);
        assert_eq!(item.config.congestion_provider, "cubic");
        assert!(item.config.ghast_priority_mode);
        assert!(item.config.network_power_saving);
        assert_eq!(item.config.mtu, 0);

        // Also test direct user file path if present on disk
        let real_path = std::path::Path::new(r"d:\Users\Administrator\Downloads\preset_for_hab.json");
        if real_path.is_file() {
            let real_imp = presets::import_presets_from_file(real_path)
                .expect("real preset_for_hab.json must import cleanly");
            assert_eq!(real_imp.len(), 1);
            assert_eq!(real_imp[0].name, "Preset for Hab");
            assert_eq!(real_imp[0].config.tuning, "highly restricted");
            assert_eq!(real_imp[0].config.congestion_provider, "cubic");
        }

        let _ = std::fs::remove_dir_all(&tmp);
    }

    #[test]
    fn updater_checks_github_release() {
        let info = install::check_github_update_against("1.0.0")
            .expect("GitHub releases/latest check should succeed over HTTPS");
        assert!(
            info.update_available,
            "1.0.0 must see newer release (latest={})",
            info.latest_version
        );
        assert!(
            info.download_url
                .as_deref()
                .is_some_and(|u| u.ends_with("OpenGhast.exe")),
            "Latest release must include OpenGhast.exe asset: {:?}",
            info.download_url
        );
        println!(
            "UPDATER_LIVE_OK latest={} asset={}",
            info.latest_version,
            info.download_url.as_deref().unwrap_or("")
        );
    }
}
