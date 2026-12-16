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

fn is_dir_writable(dir: &std::path::Path) -> bool {
    if std::fs::create_dir_all(dir).is_err() {
        return false;
    }
    let probe = dir.join(format!(".og_write_probe_{}", std::process::id()));
    match std::fs::write(&probe, b"ok") {
        Ok(()) => {
            let _ = std::fs::remove_file(&probe);
            true
        }
        Err(_) => false,
    }
}

/// Resolves config & state directories:
/// - Installed (`C:\Program Files\OpenGhast\OpenGhast.exe`): stores files in the install folder
///   when writable (elevated), with automatic fallback + migration to `%ProgramData%\OpenGhast`.
/// - Portable (`openghast-portable.txt` next to exe): stores files beside `OpenGhast.exe`.
/// - Standalone (downloaded exe before installing): uses installed folder if present, else beside exe.
fn resolve_dirs() -> (PathBuf, PathBuf, bool) {
    let exe_dir = std::env::current_exe()
        .ok()
        .and_then(|p| p.parent().map(PathBuf::from))
        .unwrap_or_else(|| PathBuf::from("."));

    if install::is_portable_here() {
        return (exe_dir.clone(), exe_dir, true);
    }

    if install::is_running_installed() || install::is_installed_on_pc() {
        let inst_dir = install::installed_dir().unwrap_or_else(|| exe_dir.clone());
        if is_dir_writable(&inst_dir) {
            return (inst_dir.clone(), inst_dir, false);
        }
        if let Some(pd_dir) = install::fallback_program_data_dir() {
            let _ = std::fs::create_dir_all(&pd_dir);
            for fname in ["config.json", "presets.json", "rollback_snapshot.json"] {
                let dst = pd_dir.join(fname);
                let src = inst_dir.join(fname);
                if !dst.is_file() && src.is_file() {
                    let _ = std::fs::copy(&src, &dst);
                }
            }
            return (pd_dir.clone(), pd_dir, false);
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

    // Native self-helper modes (zero PowerShell / zero CMD).
    if let Some(pos) = args.iter().position(|a| a == "--finish-update") {
        if let Some(target) = args.get(pos + 1) {
            install::run_finish_update_helper(std::path::Path::new(target));
        }
        return;
    }
    if let Some(pos) = args.iter().position(|a| a == "--cleanup-dir") {
        if let Some(dir) = args.get(pos + 1) {
            install::run_cleanup_dir_helper(std::path::Path::new(dir));
        }
        return;
    }
    if let Some(pos) = args.iter().position(|a| a == "--cleanup-path")
        && let Some(p) = args.get(pos + 1) {
            install::spawn_cleanup_path_thread(PathBuf::from(p));
        }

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
                    "CURRENT={} LATEST={} AVAILABLE={} ASSET={} SHA256={}",
                    config::APP_VERSION,
                    info.latest_version,
                    info.update_available,
                    info.download_url.as_deref().unwrap_or("none"),
                    info.sha256_url.as_deref().unwrap_or("none")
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
        // Ask any running tray-minimized instance to restore tweaks and exit cleanly, waiting up to 5s.
        let slot = Slot::new("org.openghast.OpenGhast");
        if matches!(slot.claim("quit", |_| None), Claim::Running(_)) {
            install::wait_for_other_instances_exit(5000);
        }
        let _ = install::uninstall_from_pc(&state_dir);
        return;
    }

    // Keep Add/Remove Programs DisplayVersion synced after in-app updates.
    install::refresh_installed_display_version();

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

        let _ = std::fs::remove_dir_all(&tmp);
    }

    #[test]
    fn default_settings_match_serde_defaults() {
        let from_default = config::NetworkSettings::default();
        let from_empty_json: config::NetworkSettings =
            serde_json::from_str("{}").expect("empty json should deserialize");
        assert_eq!(from_default, from_empty_json);
    }

    #[test]
    fn native_com_shortcut_creates_valid_lnk() {
        let tmp = std::env::temp_dir().join("openghast_com_lnk_test");
        let _ = std::fs::remove_dir_all(&tmp);
        std::fs::create_dir_all(&tmp).unwrap();
        let lnk = tmp.join("OpenGhastTest.lnk");
        let cur_exe = std::env::current_exe().unwrap();
        let workdir = cur_exe.parent().unwrap();
        install::create_shortcut_com(&lnk, &cur_exe, workdir)
            .expect("COM IShellLinkW shortcut creation must succeed");
        let bytes = std::fs::read(&lnk).expect("shortcut file must exist");
        assert!(bytes.len() >= 76, "valid .lnk must have Shell Link header");
        assert_eq!(&bytes[0..4], &[0x4C, 0x00, 0x00, 0x00]);
        let _ = std::fs::remove_dir_all(&tmp);
    }

    #[test]
    #[ignore = "requires live HTTPS access to GitHub Releases"]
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
