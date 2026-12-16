use crate::config::{APP_VERSION, AppConfig, NetworkSettings};
use crate::engine::{self, ApplyOutcome, MtuProbeOutcome, NicInfo, StopOutcome};
use crate::icons::{self, UiIcon};
use crate::install::{self, UpdateCheckResult};
use crate::presets::{self, Preset};
use eframe::egui;
use fastframe_shell::{Closed, Headless, Resident, Waker};
use fastframe_tray::{Config as TrayConfig, Event as TrayEvent, MenuItem, Tray};
use fastframe_ui::{
    Button, Dialog, GroupBox, Input, Picker, Slider, Tag, Theme, Toggle, picker_styles, tokens,
};
use std::collections::BTreeSet;
use std::path::PathBuf;
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::mpsc::{self, Receiver, Sender};
use std::time::Instant;

const LOOK_NAMES: [&str; 4] = ["Default", "Studio", "Shadcn", "Signal"];
const REPO_URL: &str = "https://github.com/id7mgh/OpenGhast";
const THIRD_PARTY_NOTICES: &str = include_str!("../THIRD_PARTY_NOTICES.md");
const HEADER_HEIGHT: f32 = 52.0;
const TAB_ANIM_SECS: f32 = 0.24;

#[derive(Debug)]
enum WorkerMsg {
    Applied(Result<ApplyOutcome, String>),
    Stopped {
        result: Result<StopOutcome, String>,
        quit_after: bool,
    },
    Uninstalled(Result<(), String>),
    MtuDetected(Option<MtuProbeOutcome>),
    UpdateChecked {
        result: Result<UpdateCheckResult, String>,
        silent: bool,
    },
    UpdateDownloaded(Result<PathBuf, String>),
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum PendingAction {
    Start,
    Restart,
}

pub fn spawn_tray(waker: Waker, running: bool) -> Option<Tray> {
    Tray::spawn(
        TrayConfig {
            id: "openghast",
            title: if running {
                "OpenGhast: Running".to_owned()
            } else {
                "OpenGhast: Stopped".to_owned()
            },
            icon: icons::tray_icon_rgba,
            template_icon: None,
            themed_icon: false,
            menu: vec![
                MenuItem::action("show", "Show OpenGhast"),
                MenuItem::Separator,
                MenuItem::action("toggle", if running { "Stop" } else { "Run" }),
                MenuItem::Separator,
                MenuItem::action("quit", "Stop & Quit"),
            ],
        },
        move || waker.wake(),
    )
}

pub struct OpenGhastApp {
    config_dir: PathBuf,
    state_dir: PathBuf,
    is_portable: bool,
    pub cfg: AppConfig,
    presets: Vec<Preset>,
    /// 0 = Settings, 1 = Presets, 2 = Advanced
    tab: usize,
    show_preferences: bool,
    tab_anim_start: Instant,

    // Runtime & worker state
    busy: bool,
    busy_label: String,
    status_notice: Option<(bool, String)>,
    status_notice_last: Option<String>,
    status_notice_at: Option<Instant>,
    primary_nic: Option<NicInfo>,
    detected_mtu: Option<MtuProbeOutcome>,
    mtu_input: String,
    update_info: Option<UpdateCheckResult>,
    startup_enabled: bool,
    installed_on_pc: bool,
    exe_fingerprint: String,

    // Presets UI state
    search_presets: String,
    select_mode: bool,
    selected_presets: BTreeSet<u64>,
    show_create_preset: bool,
    new_preset_name: String,
    rename_preset_id: Option<u64>,
    rename_preset_buf: String,

    // Confirmation modals
    show_disclaimer: bool,
    show_first_run_install: bool,
    show_licenses: bool,
    install_dir_input: String,
    install_desktop_shortcut: bool,
    confirm_adapter_restart: Option<PendingAction>,
    confirm_stop: bool,
    confirm_close_running: bool,
    confirm_restore_defaults: bool,
    logs: Vec<String>,

    // Theme cache
    themes: Vec<Theme>,
    theme_dirty: bool,
    logo_tex: Option<egui::TextureHandle>,

    // Shell / tray / instance coordination
    tray: Option<Tray>,
    waker: Waker,
    show_flag: Arc<AtomicBool>,
    remote_quit_flag: Arc<AtomicBool>,
    hide_intent: bool,
    wants_show: bool,
    quit_requested: bool,
    auto_apply_pending: bool,

    // Worker channel
    tx: Sender<WorkerMsg>,
    rx: Receiver<WorkerMsg>,

    // Optional CLI screenshot capture
    screenshot_out: Option<PathBuf>,
    screenshot_frames: u32,
    screenshot_requested: bool,
    screenshot_done: Arc<AtomicBool>,
}

impl OpenGhastApp {
    #[allow(clippy::too_many_arguments)]
    pub fn new(
        config_dir: PathBuf,
        state_dir: PathBuf,
        is_portable: bool,
        waker: Waker,
        show_flag: Arc<AtomicBool>,
        remote_quit_flag: Arc<AtomicBool>,
        auto_apply: bool,
        is_screenshot_mode: bool,
    ) -> Self {
        let cfg = AppConfig::load_or_create(&config_dir);
        let presets = presets::load_presets(&config_dir);
        let startup_enabled = install::query_launch_at_startup();
        let running_installed = install::is_running_installed();
        let installed_on_pc = install::is_installed_on_pc() || running_installed;
        let exe_fingerprint = install::current_exe_fingerprint();
        let primary_nic = engine::discover_primary_nic();
        let mtu_input = if cfg.settings.mtu >= 576 {
            cfg.settings.mtu.to_string()
        } else {
            cfg.manual_mtu_value.clamp(576, 1500).to_string()
        };
        let themes: Vec<Theme> = Theme::built_in()
            .into_iter()
            .chain(fastframe_ui::presets::themes().iter().cloned())
            .collect();
        let (tx, rx) = mpsc::channel();

        let tray = if cfg.show_tray_icon && !is_screenshot_mode {
            spawn_tray(waker.clone(), cfg.running)
        } else {
            None
        };

        // Silent background update check on normal launch so users see new releases right away.
        if !is_screenshot_mode {
            let tx_upd = tx.clone();
            let waker_upd = waker.clone();
            std::thread::spawn(move || {
                let res = install::check_github_update();
                let _ = tx_upd.send(WorkerMsg::UpdateChecked {
                    result: res,
                    silent: true,
                });
                waker_upd.wake();
            });
        }

        let show_disclaimer = !is_screenshot_mode && !auto_apply && !cfg.disclaimer_accepted;
        let install_dir_input = install::installed_dir()
            .unwrap_or_else(|| PathBuf::from(r"C:\Program Files\OpenGhast"))
            .to_string_lossy()
            .into_owned();

        // Always ask Install/Portable (or Update/Uninstall) whenever running a newly downloaded exe
        // outside the install directory that has not been dismissed yet.
        let show_first_run_install = !is_screenshot_mode
            && !auto_apply
            && !is_portable
            && !running_installed
            && cfg.dismissed_install_fingerprint.as_deref() != Some(exe_fingerprint.as_str());

        let init_log = if let Some(nic) = &primary_nic {
            format!(
                "[{}] OpenGhast v{APP_VERSION} ready ({}, MTU {})",
                local_hms(),
                nic.friendly_name,
                nic.mtu
            )
        } else {
            format!("[{}] OpenGhast v{APP_VERSION} ready", local_hms())
        };

        Self {
            config_dir,
            state_dir,
            is_portable,
            cfg,
            presets,
            tab: 0,
            show_preferences: false,
            tab_anim_start: Instant::now(),
            busy: false,
            busy_label: String::new(),
            status_notice: None,
            status_notice_last: None,
            status_notice_at: None,
            primary_nic,
            detected_mtu: None,
            mtu_input,
            update_info: None,
            startup_enabled,
            installed_on_pc,
            exe_fingerprint,
            search_presets: String::new(),
            select_mode: false,
            selected_presets: BTreeSet::new(),
            show_create_preset: false,
            new_preset_name: String::new(),
            rename_preset_id: None,
            rename_preset_buf: String::new(),
            show_disclaimer,
            show_first_run_install,
            show_licenses: false,
            install_dir_input,
            install_desktop_shortcut: true,
            confirm_adapter_restart: None,
            confirm_stop: false,
            confirm_close_running: false,
            confirm_restore_defaults: false,
            logs: vec![init_log],
            themes,
            theme_dirty: true,
            logo_tex: None,
            tray,
            waker,
            show_flag,
            remote_quit_flag,
            hide_intent: false,
            wants_show: false,
            quit_requested: false,
            auto_apply_pending: auto_apply,
            tx,
            rx,
            screenshot_out: None,
            screenshot_frames: 0,
            screenshot_requested: false,
            screenshot_done: Arc::new(AtomicBool::new(false)),
        }
    }

    pub fn set_screenshot_target(&mut self, path: PathBuf, tab_arg: Option<&str>) {
        self.screenshot_out = Some(path);
        self.show_first_run_install = false;
        match tab_arg {
            Some("presets") | Some("1") => self.tab = 1,
            Some("advanced") | Some("2") => self.tab = 2,
            Some("advanced_manual") => {
                self.tab = 2;
                self.cfg.settings.mtu = 1492;
                self.mtu_input = "1492".to_owned();
            }
            Some("config") | Some("prefs") => self.show_preferences = true,
            Some("install") => self.show_first_run_install = true,
            _ => self.tab = 0,
        }
    }

    fn switch_tab(&mut self, next: usize) {
        if self.tab != next || self.show_preferences {
            self.tab = next;
            self.show_preferences = false;
            self.tab_anim_start = Instant::now();
        }
    }

    fn set_preferences_open(&mut self, open: bool) {
        if self.show_preferences != open {
            self.show_preferences = open;
            self.tab_anim_start = Instant::now();
        }
    }

    pub fn apply_appearance(&mut self, ctx: &egui::Context) {
        let theme = self
            .cfg
            .theme
            .as_deref()
            .and_then(|name| self.themes.iter().find(|t| t.name.eq_ignore_ascii_case(name)))
            .cloned();
        let mut look = match self.cfg.look.to_ascii_lowercase().as_str() {
            "studio" => fastframe_ui::Look::studio(),
            "shadcn" => fastframe_ui::Look::shadcn(),
            "signal" => fastframe_ui::Look::signal(),
            _ => fastframe_ui::Look::fastframe(),
        };
        if let Some(t) = theme {
            look = look.with_theme(t);
        }
        fastframe_ui::set_look(ctx, look);
        ctx.set_theme(if self.cfg.dark_mode {
            egui::Theme::Dark
        } else {
            egui::Theme::Light
        });
        // Prevent accidental text selection over labels/titlebar and make (i) tooltips appear instantly on hover.
        ctx.all_styles_mut(|style| {
            style.interaction.selectable_labels = false;
            style.interaction.tooltip_delay = 0.0;
            style.interaction.show_tooltips_only_when_still = false;
        });
        self.theme_dirty = false;
    }

    fn save_cfg(&mut self) {
        if let Err(err) = self.cfg.save(&self.config_dir) {
            let msg = format!("Could not save config.json: {err}");
            self.push_log(format!("[ERR] {msg}"));
            self.status_notice = Some((true, msg));
        }
    }

    fn save_presets(&mut self) {
        if let Err(err) = presets::save_presets(&self.config_dir, &self.presets) {
            let msg = format!("Could not save presets.json: {err}");
            self.push_log(format!("[ERR] {msg}"));
            self.status_notice = Some((true, msg));
        }
    }

    fn sync_tray_presence(&mut self) {
        if self.cfg.show_tray_icon {
            if self.tray.is_none() {
                self.tray = spawn_tray(self.waker.clone(), self.cfg.running);
            }
            self.sync_tray_labels();
        } else {
            self.tray = None;
            self.cfg.close_to_tray = false;
        }
    }

    fn sync_tray_labels(&mut self) {
        if let Some(tray) = &mut self.tray {
            tray.set_label("toggle", if self.cfg.running { "Stop" } else { "Run" });
            let tip = if self.cfg.running {
                "OpenGhast: Running"
            } else {
                "OpenGhast: Stopped"
            };
            tray.set_tooltip(tip);
        }
    }

    fn push_log(&mut self, line: impl AsRef<str>) {
        self.logs.push(format!("[{}] {}", local_hms(), line.as_ref()));
        if self.logs.len() > 400 {
            let drain = self.logs.len() - 400;
            self.logs.drain(0..drain);
        }
    }

    fn request_start(&mut self, action: PendingAction) {
        if self.busy {
            return;
        }
        if engine::will_require_adapter_restart(&self.cfg.settings) {
            self.confirm_adapter_restart = Some(action);
        } else {
            self.spawn_apply(false);
        }
    }

    fn spawn_apply(&mut self, allow_adapter_restart: bool) {
        if self.busy {
            return;
        }
        self.busy = true;
        self.busy_label = "Applying tweaks...".to_owned();
        self.status_notice = None;
        let state_dir = self.state_dir.clone();
        let settings = self.cfg.settings.clone();
        let tx = self.tx.clone();
        let waker = self.waker.clone();

        std::thread::spawn(move || {
            let res = engine::apply_optimizations(&state_dir, &settings, allow_adapter_restart);
            let _ = tx.send(WorkerMsg::Applied(res));
            waker.wake();
        });
    }

    fn spawn_stop(&mut self, allow_adapter_restart: bool, quit_after: bool) {
        if self.busy {
            return;
        }
        self.busy = true;
        self.busy_label = if quit_after {
            "Stopping...".to_owned()
        } else {
            "Restoring tweaks...".to_owned()
        };
        self.status_notice = None;
        let state_dir = self.state_dir.clone();
        let tx = self.tx.clone();
        let waker = self.waker.clone();

        std::thread::spawn(move || {
            let res = engine::stop_and_restore(&state_dir, allow_adapter_restart);
            let _ = tx.send(WorkerMsg::Stopped {
                result: res,
                quit_after,
            });
            waker.wake();
        });
    }

    fn spawn_mtu_detect(&mut self) {
        if self.busy {
            return;
        }
        self.busy = true;
        self.busy_label = "Detecting MTU...".to_owned();
        let tx = self.tx.clone();
        let waker = self.waker.clone();
        std::thread::spawn(move || {
            let mtu = engine::discover_max_path_mtu_detailed();
            let _ = tx.send(WorkerMsg::MtuDetected(mtu));
            waker.wake();
        });
    }

    fn spawn_update_check(&mut self) {
        if self.busy {
            return;
        }
        self.busy = true;
        self.busy_label = "Checking updates...".to_owned();
        let tx = self.tx.clone();
        let waker = self.waker.clone();
        std::thread::spawn(move || {
            let res = install::check_github_update();
            let _ = tx.send(WorkerMsg::UpdateChecked {
                result: res,
                silent: false,
            });
            waker.wake();
        });
    }

    fn spawn_uninstall(&mut self) {
        if self.busy {
            return;
        }
        self.busy = true;
        self.busy_label = "Uninstalling...".to_owned();
        self.status_notice = Some((false, "Uninstalling OpenGhast...".to_owned()));
        let state_dir = self.state_dir.clone();
        let tx = self.tx.clone();
        let waker = self.waker.clone();
        std::thread::spawn(move || {
            let res = install::uninstall_from_pc(&state_dir);
            let _ = tx.send(WorkerMsg::Uninstalled(res));
            waker.wake();
        });
    }

    fn spawn_download_update(&mut self, url: String, sha256_url: Option<String>) {
        if self.busy {
            return;
        }
        self.busy = true;
        self.busy_label = "Downloading update...".to_owned();
        self.status_notice = Some((false, "Downloading and verifying update...".to_owned()));
        let tx = self.tx.clone();
        let waker = self.waker.clone();
        std::thread::spawn(move || {
            let res = install::download_and_install_update(&url, sha256_url.as_deref());
            let _ = tx.send(WorkerMsg::UpdateDownloaded(res));
            waker.wake();
        });
    }

    fn poll_background(&mut self, ctx: &egui::Context) {
        if self.auto_apply_pending {
            self.auto_apply_pending = false;
            if self.cfg.apply_on_startup {
                self.spawn_apply(false);
            }
        }

        if self.remote_quit_flag.swap(false, Ordering::SeqCst) {
            if self.cfg.running {
                self.spawn_stop(false, true);
            } else {
                self.quit_requested = true;
                ctx.send_viewport_cmd(egui::ViewportCommand::Close);
            }
            return;
        }

        if self.show_flag.swap(false, Ordering::SeqCst) {
            self.wants_show = true;
            self.hide_intent = false;
            ctx.send_viewport_cmd(egui::ViewportCommand::Visible(true));
            ctx.send_viewport_cmd(egui::ViewportCommand::Focus);
        }

        let events = self.tray.as_ref().map(Tray::events).unwrap_or_default();
        for ev in events {
            match ev {
                TrayEvent::Toggle | TrayEvent::Show | TrayEvent::Menu("show") => {
                    self.wants_show = true;
                    self.hide_intent = false;
                    ctx.send_viewport_cmd(egui::ViewportCommand::Visible(true));
                    ctx.send_viewport_cmd(egui::ViewportCommand::Focus);
                }
                TrayEvent::Menu("toggle") => {
                    if self.cfg.running {
                        self.spawn_stop(false, false);
                    } else {
                        self.spawn_apply(false);
                    }
                }
                TrayEvent::Menu("quit") => {
                    if self.cfg.running {
                        self.wants_show = true;
                        self.hide_intent = false;
                        self.confirm_close_running = true;
                        ctx.send_viewport_cmd(egui::ViewportCommand::Visible(true));
                        ctx.send_viewport_cmd(egui::ViewportCommand::Focus);
                    } else {
                        self.quit_requested = true;
                        ctx.send_viewport_cmd(egui::ViewportCommand::Close);
                    }
                }
                _ => {}
            }
        }

        while let Ok(msg) = self.rx.try_recv() {
            let is_silent_update = matches!(msg, WorkerMsg::UpdateChecked { silent: true, .. });
            if !is_silent_update {
                self.busy = false;
                self.busy_label.clear();
            }
            match msg {
                WorkerMsg::Applied(Ok(out)) => {
                    self.cfg.running = true;
                    if let Some(mtu) = out.discovered_mtu {
                        self.detected_mtu = Some(MtuProbeOutcome {
                            mtu,
                            host: "auto".to_owned(),
                            rtt_ms: 0,
                        });
                    }
                    for line in &out.logs {
                        self.push_log(line);
                    }
                    self.cfg.last_run_settings = Some(self.cfg.settings.clone());
                    self.save_cfg();
                    self.sync_tray_labels();
                    let msg = if !out.notes.is_empty() {
                        format!("Network tweaks applied. {}", out.notes.join(" "))
                    } else {
                        "Network tweaks applied.".to_owned()
                    };
                    self.status_notice = Some((false, msg));
                }
                WorkerMsg::Applied(Err(err)) => {
                    self.push_log(format!("[ERR] Apply failed: {err}"));
                    self.status_notice = Some((true, err));
                }
                WorkerMsg::Stopped { result, quit_after } => {
                    match result {
                        Ok(out) => {
                            let _ = out.restored;
                            for line in &out.logs {
                                self.push_log(line);
                            }
                            self.cfg.running = false;
                            self.cfg.last_run_settings = None;
                            self.save_cfg();
                            self.sync_tray_labels();
                            self.status_notice =
                                Some((false, "Network tweaks restored.".to_owned()));
                        }
                        Err(err) => {
                            self.push_log(format!("[ERR] Restore failed: {err}"));
                            self.status_notice = Some((true, err));
                        }
                    }
                    if quit_after {
                        self.quit_requested = true;
                        ctx.send_viewport_cmd(egui::ViewportCommand::Close);
                    }
                }
                WorkerMsg::Uninstalled(res) => match res {
                    Ok(()) => {
                        self.installed_on_pc = false;
                        self.cfg.running = false;
                        self.cfg.last_run_settings = None;
                        self.quit_requested = true;
                        ctx.send_viewport_cmd(egui::ViewportCommand::Close);
                    }
                    Err(err) => {
                        self.push_log(format!("[ERR] Uninstall failed: {err}"));
                        self.status_notice = Some((true, err));
                    }
                },
                WorkerMsg::MtuDetected(outcome) => {
                    self.detected_mtu = outcome.clone();
                    match outcome {
                        Some(o) => {
                            self.cfg.manual_mtu_value = o.mtu;
                            self.mtu_input = o.mtu.to_string();
                            if self.cfg.settings.mtu != 0 {
                                self.cfg.settings.mtu = o.mtu;
                            }
                            self.save_cfg();
                            self.status_notice = Some((
                                false,
                                format!("Optimal MTU: {} ({} ms via {})", o.mtu, o.rtt_ms, o.host),
                            ));
                        }
                        None => {
                            self.status_notice =
                                Some((true, "MTU probe failed. Check internet.".to_owned()));
                        }
                    }
                }
                WorkerMsg::UpdateChecked { result, silent } => match result {
                    Ok(info) => {
                        if info.update_available {
                            let ver = info.latest_version.clone();
                            self.update_info = Some(info);
                            self.status_notice =
                                Some((false, format!("Update available: v{ver}")));
                        } else {
                            self.update_info = Some(info);
                            if !silent {
                                self.status_notice =
                                    Some((false, format!("Up to date (v{APP_VERSION}).")));
                            }
                        }
                    }
                    Err(err) => {
                        if !silent {
                            self.status_notice = Some((true, err));
                        }
                    }
                },
                WorkerMsg::UpdateDownloaded(res) => match res {
                    Ok(_) => {
                        self.status_notice =
                            Some((false, "Update ready. Restarting...".to_owned()));
                        self.quit_requested = true;
                        ctx.send_viewport_cmd(egui::ViewportCommand::Close);
                    }
                    Err(err) => {
                        self.status_notice = Some((true, err));
                    }
                },
            }
            ctx.request_repaint();
        }
    }

    fn info_icon(ui: &mut egui::Ui, tip: &str) {
        let ctx = ui.ctx().clone();
        let t = tokens(&ctx);
        let (rect, resp) = ui.allocate_exact_size(egui::vec2(20.0, 20.0), egui::Sense::hover());
        let hover_t = ctx.animate_bool_with_time(resp.id.with("hover"), resp.hovered(), 0.12);
        let tint = egui::Color32::from_rgba_unmultiplied(
            lerp_u8(t.muted_foreground.r(), t.foreground.r(), hover_t),
            lerp_u8(t.muted_foreground.g(), t.foreground.g(), hover_t),
            lerp_u8(t.muted_foreground.b(), t.foreground.b(), hover_t),
            lerp_u8(t.muted_foreground.a(), t.foreground.a(), hover_t),
        );
        if hover_t > 0.01 {
            ui.painter().circle_filled(
                rect.center(),
                10.0,
                t.muted.gamma_multiply(hover_t * 0.85),
            );
        }
        let img_rect = egui::Rect::from_center_size(rect.center(), egui::vec2(14.5, 14.5));
        UiIcon::Info.image(tint, 14.5).paint_at(ui, img_rect);
        resp.on_hover_text(tip);
    }

    fn draw_caption_buttons(&self, ui: &mut egui::Ui, header_rect: egui::Rect) {
        let ctx = ui.ctx().clone();
        let t = tokens(&ctx);
        let maximized = ctx.input(|i| i.viewport().maximized.unwrap_or(false));

        let btn_w = 32.0;
        let btn_h = 28.0;
        let gap = 4.0;
        let right_pad = 10.0;
        let cy = header_rect.center().y;
        let close_right = header_rect.right() - right_pad;

        let close_rect = egui::Rect::from_min_size(
            egui::pos2(close_right - btn_w, cy - btn_h * 0.5),
            egui::vec2(btn_w, btn_h),
        );
        let max_rect = egui::Rect::from_min_size(
            egui::pos2(close_rect.left() - gap - btn_w, cy - btn_h * 0.5),
            egui::vec2(btn_w, btn_h),
        );
        let min_rect = egui::Rect::from_min_size(
            egui::pos2(max_rect.left() - gap - btn_w, cy - btn_h * 0.5),
            egui::vec2(btn_w, btn_h),
        );

        let painter = ui.painter();

        // Minimize
        let min_resp = ui
            .interact(min_rect, ui.scope_id().with("cap_min"), egui::Sense::click())
            .on_hover_cursor(egui::CursorIcon::PointingHand);
        let min_hov = ctx.animate_bool_with_time(min_resp.id.with("h"), min_resp.hovered(), 0.12);
        if min_hov > 0.01 {
            let alpha = if min_resp.is_pointer_button_down_on() {
                0.95
            } else {
                0.75 * min_hov
            };
            painter.rect_filled(min_rect, 7.0, t.muted.gamma_multiply(alpha));
        }
        let min_col = blend_color(t.muted_foreground, t.foreground, min_hov);
        let mc = min_rect.center();
        painter.line_segment(
            [egui::pos2(mc.x - 5.0, mc.y + 0.5), egui::pos2(mc.x + 5.0, mc.y + 0.5)],
            egui::Stroke::new(1.5, min_col),
        );
        if min_resp.clicked() {
            ctx.send_viewport_cmd(egui::ViewportCommand::Minimized(true));
        }

        // Maximize / Restore
        let max_resp = ui
            .interact(max_rect, ui.scope_id().with("cap_max"), egui::Sense::click())
            .on_hover_cursor(egui::CursorIcon::PointingHand);
        let max_hov = ctx.animate_bool_with_time(max_resp.id.with("h"), max_resp.hovered(), 0.12);
        if max_hov > 0.01 {
            let alpha = if max_resp.is_pointer_button_down_on() {
                0.95
            } else {
                0.75 * max_hov
            };
            painter.rect_filled(max_rect, 7.0, t.muted.gamma_multiply(alpha));
        }
        let max_col = blend_color(t.muted_foreground, t.foreground, max_hov);
        let xc = max_rect.center();
        if maximized {
            let front = egui::Rect::from_center_size(
                egui::pos2(xc.x - 1.0, xc.y + 1.0),
                egui::vec2(7.5, 7.5),
            );
            painter.rect_stroke(front, 1.5, egui::Stroke::new(1.35, max_col), egui::StrokeKind::Middle);
            painter.line_segment(
                [egui::pos2(front.left() + 2.0, front.top() - 2.0), egui::pos2(front.right() + 2.0, front.top() - 2.0)],
                egui::Stroke::new(1.35, max_col),
            );
            painter.line_segment(
                [egui::pos2(front.right() + 2.0, front.top() - 2.0), egui::pos2(front.right() + 2.0, front.bottom() - 2.0)],
                egui::Stroke::new(1.35, max_col),
            );
        } else {
            let sq = egui::Rect::from_center_size(xc, egui::vec2(9.0, 9.0));
            painter.rect_stroke(sq, 2.0, egui::Stroke::new(1.4, max_col), egui::StrokeKind::Middle);
        }
        if max_resp.clicked() {
            ctx.send_viewport_cmd(egui::ViewportCommand::Maximized(!maximized));
        }

        // Close
        let close_resp = ui
            .interact(close_rect, ui.scope_id().with("cap_close"), egui::Sense::click())
            .on_hover_cursor(egui::CursorIcon::PointingHand);
        let close_hov =
            ctx.animate_bool_with_time(close_resp.id.with("h"), close_resp.hovered(), 0.12);
        if close_hov > 0.01 {
            let fill = if close_resp.is_pointer_button_down_on() {
                t.danger.background
            } else {
                t.danger.background.gamma_multiply(0.9 * close_hov)
            };
            painter.rect_filled(close_rect, 7.0, fill);
        }
        let close_col = blend_color(t.muted_foreground, egui::Color32::WHITE, close_hov);
        let cc = close_rect.center();
        let d = 4.2;
        painter.line_segment(
            [egui::pos2(cc.x - d, cc.y - d), egui::pos2(cc.x + d, cc.y + d)],
            egui::Stroke::new(1.5, close_col),
        );
        painter.line_segment(
            [egui::pos2(cc.x + d, cc.y - d), egui::pos2(cc.x - d, cc.y + d)],
            egui::Stroke::new(1.5, close_col),
        );
        if close_resp.clicked() {
            ctx.send_viewport_cmd(egui::ViewportCommand::Close);
        }
    }

    /// Custom borderless window header:
    /// - Left: pixel-glitch G logo + OpenGhast
    /// - True dead-center: Settings | Presets | Advanced (with animated sliding underline)
    /// - Right: Gear icon button + sleek rounded Minimize / Maximize / Close caption buttons
    fn draw_header(&mut self, ui: &mut egui::Ui) {
        let ctx = ui.ctx().clone();
        let t = tokens(&ctx);
        let tex = self
            .logo_tex
            .get_or_insert_with(|| {
                ctx.load_texture(
                    "openghast-logo",
                    icons::egui_logo_image(),
                    egui::TextureOptions::LINEAR,
                )
            })
            .clone();

        let (header_rect, _) = ui.allocate_exact_size(
            egui::vec2(ui.available_width(), HEADER_HEIGHT),
            egui::Sense::hover(),
        );

        // Background + bottom divider
        ui.painter().rect_filled(header_rect, 0.0, t.background);
        ui.painter().line_segment(
            [
                egui::pos2(header_rect.left(), header_rect.bottom()),
                egui::pos2(header_rect.right(), header_rect.bottom()),
            ],
            egui::Stroke::new(1.0, t.border),
        );

        // Register window drag & double-click maximize before interactive controls so clicks win.
        fastframe_titlebar::drag(ui, header_rect);

        // 1. Left brand block (purely painted / non-interactive so dragging on logo or title drags the window)
        let brand_y = header_rect.center().y;
        let logo_rect = egui::Rect::from_min_size(
            egui::pos2(header_rect.left() + 14.0, brand_y - 13.0),
            egui::vec2(26.0, 26.0),
        );
        egui::Image::new((tex.id(), egui::vec2(26.0, 26.0))).paint_at(ui, logo_rect);
        ui.painter().text(
            egui::pos2(logo_rect.right() + 9.0, brand_y),
            egui::Align2::LEFT_CENTER,
            "OpenGhast",
            fastframe_fonts::Weight::SemiBold.font_id(15.0),
            t.foreground,
        );

        // 2. True dead-center 3-tab navigation (or "App Settings" title)
        let center_w = 270.0;
        let cx = header_rect.center().x;
        let center_rect = egui::Rect::from_min_max(
            egui::pos2(cx - center_w * 0.5, header_rect.top()),
            egui::pos2(cx + center_w * 0.5, header_rect.bottom()),
        );
        if self.show_preferences {
            ui.painter().text(
                center_rect.center(),
                egui::Align2::CENTER_CENTER,
                "App Settings",
                fastframe_fonts::Weight::SemiBold.font_id(15.0),
                t.foreground,
            );
        } else {
            let mut active_rect: Option<egui::Rect> = None;
            let mut clicked_tab: Option<usize> = None;
            ui.scope_builder(
                egui::UiBuilder::new()
                    .max_rect(center_rect)
                    .layout(egui::Layout::centered_and_justified(
                        egui::Direction::LeftToRight,
                    )),
                |ui| {
                    ui.horizontal(|ui| {
                        ui.spacing_mut().item_spacing.x = 24.0;
                        for (idx, label) in ["Settings", "Presets", "Advanced"].iter().enumerate() {
                            let active = self.tab == idx;
                            let id = ui.scope_id().with(("nav_tab", idx));
                            let hover_t = ctx.animate_bool_with_time(
                                id,
                                ui.ctx().data(|d| d.get_temp::<bool>(id).unwrap_or(false)),
                                0.12,
                            );
                            let color = if active {
                                t.foreground
                            } else {
                                blend_color(t.muted_foreground, t.foreground, hover_t * 0.7)
                            };
                            let weight = if active {
                                fastframe_fonts::Weight::SemiBold
                            } else {
                                fastframe_fonts::Weight::Medium
                            };
                            let resp = ui
                                .add(
                                    egui::Button::new(
                                        egui::RichText::new(*label)
                                            .font(weight.font_id(14.5))
                                            .color(color),
                                    )
                                    .frame(false)
                                    .sense(egui::Sense::click()),
                                )
                                .on_hover_cursor(egui::CursorIcon::PointingHand);
                            ctx.data_mut(|d| d.insert_temp(id, resp.hovered()));
                            if resp.clicked() {
                                clicked_tab = Some(idx);
                            }
                            if active {
                                active_rect = Some(resp.rect);
                            }
                        }
                    });
                },
            );
            if let Some(next) = clicked_tab {
                self.switch_tab(next);
            }
            if let Some(rect) = active_rect {
                let anim_x = ctx.animate_value_with_time(
                    egui::Id::unique("og_tab_ind_x"),
                    rect.left(),
                    0.18,
                );
                let anim_w = ctx.animate_value_with_time(
                    egui::Id::unique("og_tab_ind_w"),
                    rect.width(),
                    0.18,
                );
                let y = rect.bottom() + 4.0;
                ui.painter().rect_filled(
                    egui::Rect::from_min_size(egui::pos2(anim_x, y), egui::vec2(anim_w, 2.5)),
                    1.25,
                    t.primary.background,
                );
            }
        }

        // 3. Right Gear/Back button sitting cleanly left of our sleek caption buttons
        let caption_total_w = 3.0 * 32.0 + 2.0 * 4.0 + 10.0; // 114px
        let divider_x = header_rect.right() - caption_total_w - 8.0;
        ui.painter().line_segment(
            [
                egui::pos2(divider_x, header_rect.center().y - 9.0),
                egui::pos2(divider_x, header_rect.center().y + 9.0),
            ],
            egui::Stroke::new(1.0, t.border),
        );

        let right_edge = divider_x - 8.0;
        let right_rect = egui::Rect::from_min_max(
            egui::pos2(right_edge - 96.0, header_rect.top()),
            egui::pos2(right_edge, header_rect.bottom()),
        );
        ui.scope_builder(
            egui::UiBuilder::new()
                .max_rect(right_rect)
                .layout(egui::Layout::right_to_left(egui::Align::Center)),
            |ui| {
                if self.show_preferences {
                    if ui
                        .add(
                            Button::new("Back")
                                .icon(UiIcon::ArrowLeft.image(t.foreground, 15.0))
                                .small(),
                        )
                        .clicked()
                    {
                        self.set_preferences_open(false);
                    }
                } else {
                    let gear_btn = Button::icon_only(UiIcon::Settings.image(t.foreground, 17.0))
                        .tooltip("App Settings")
                        .height(30.0);
                    if ui.add(gear_btn).clicked() {
                        self.set_preferences_open(true);
                    }
                }
            },
        );

        // 4. Custom sleek rounded caption buttons (Minimize / Maximize / Close)
        self.draw_caption_buttons(ui, header_rect);
    }

    fn draw_footer(&mut self, ui: &mut egui::Ui) {
        let t = tokens(ui.ctx());
        let frame = egui::Frame::NONE
            .fill(t.muted)
            .inner_margin(egui::Margin::symmetric(18, 12))
            .stroke(egui::Stroke::new(1.0, t.border));

        frame.show(ui, |ui| {
            ui.allocate_ui_with_layout(
                egui::vec2(ui.available_width(), 34.0),
                egui::Layout::left_to_right(egui::Align::Center),
                |ui| {
                    if self.busy {
                        ui.add(Tag::info(&self.busy_label));
                    } else if self.cfg.running {
                        ui.add(Tag::success("Running"));
                    } else {
                        ui.add(Tag::new("Stopped"));
                    }

                ui.add_space(10.0);
                // Auto-clear bottom-left status notices 5 seconds after completion.
                if let Some((_, msg)) = &self.status_notice {
                    if self.status_notice_last.as_deref() != Some(msg.as_str()) {
                        self.status_notice_last = Some(msg.clone());
                        self.status_notice_at = Some(Instant::now());
                    }
                    if !self.busy
                        && let Some(at) = self.status_notice_at {
                            if at.elapsed().as_secs_f32() >= 5.0 {
                                self.status_notice = None;
                                self.status_notice_last = None;
                                self.status_notice_at = None;
                            } else {
                                ui.ctx()
                                    .request_repaint_after(std::time::Duration::from_millis(250));
                            }
                        }
                } else {
                    self.status_notice_last = None;
                    self.status_notice_at = None;
                }

                if let Some((is_err, msg)) = &self.status_notice {
                    let color = if *is_err {
                        t.danger.background
                    } else {
                        t.muted_foreground
                    };
                    ui.label(egui::RichText::new(msg).size(13.5).color(color));
                } else if let Some(nic) = &self.primary_nic {
                    ui.label(
                        egui::RichText::new(format!("{} (MTU {})", nic.friendly_name, nic.mtu))
                            .size(13.5)
                            .color(t.muted_foreground),
                    );
                }

                ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                    if self.cfg.running {
                        if ui
                            .add_enabled(!self.busy, Button::destructive("Stop").height(34.0))
                            .clicked()
                        {
                            self.confirm_stop = true;
                        }
                        if self.cfg.is_dirty() {
                            ui.add_space(8.0);
                            if ui
                                .add_enabled(!self.busy, Button::primary("Restart").height(34.0))
                                .clicked()
                            {
                                self.request_start(PendingAction::Restart);
                            }
                        }
                    } else if ui
                        .add_enabled(!self.busy, Button::primary("Run").height(34.0))
                        .clicked()
                    {
                        self.request_start(PendingAction::Start);
                    }

                    if let Some(info) = self.update_info.clone()
                        && info.update_available {
                            ui.add_space(8.0);
                            let upd_lbl = format!("Update v{}", info.latest_version);
                            if ui
                                .add_enabled(!self.busy, Button::new(upd_lbl).height(34.0))
                                .clicked()
                            {
                                if let Some(dl) = info.download_url {
                                    self.spawn_download_update(dl, info.sha256_url);
                                } else {
                                    install::open_url_in_browser(&info.release_url);
                                }
                            }
                        }
                });
            });
        });
    }

    fn draw_settings_tab(&mut self, ui: &mut egui::Ui) {
        let mut changed = false;
        let t = tokens(ui.ctx());
        let col_w = 520.0_f32.min(ui.available_width() - 32.0);
        let side_pad = ((ui.available_width() - col_w) * 0.5).max(12.0);

        ui.add_space(18.0);
        let pad_i8 = side_pad.round().clamp(12.0, 127.0) as i8;
        egui::Frame::NONE
            .inner_margin(egui::Margin::symmetric(pad_i8, 0))
            .show(ui, |ui| {
                ui.set_width(col_w);
                ui.spacing_mut().item_spacing.y = 15.0;

                // Packet Optimization
                ui.horizontal(|ui| {
                    ui.label(
                        egui::RichText::new("Packet Optimization")
                            .font(fastframe_fonts::Weight::Medium.font_id(14.0)),
                    );
                    Self::info_icon(
                        ui,
                        "Boosts BITS service host priority while running for smoother packet handling.",
                    );
                    ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                        if ui
                            .add(Toggle::without_label(&mut self.cfg.settings.smart_packets))
                            .changed()
                        {
                            changed = true;
                        }
                    });
                });

                // Latency
                ui.vertical(|ui| {
                    ui.spacing_mut().item_spacing.y = 6.0;
                    ui.horizontal(|ui| {
                        ui.set_width(col_w);
                        ui.label(
                            egui::RichText::new("Latency")
                                .font(fastframe_fonts::Weight::Medium.font_id(14.0)),
                        );
                        Self::info_icon(
                            ui,
                            "TCP ACK frequency (TcpAckFrequency). 1 = fastest (immediate ACK), 255 = slowest (batched).",
                        );
                        ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                            ui.label(
                                egui::RichText::new(format!("{}", self.cfg.settings.latency))
                                    .size(13.5)
                                    .color(t.muted_foreground),
                            );
                        });
                    });
                    let mut lat = self.cfg.settings.latency as f32;
                    let lat_resp = ui
                        .add(Slider::new(&mut lat, 1.0..=255.0).step(1.0).length(col_w))
                        .on_hover_text("1 = fastest (immediate ACK), 255 = slowest (batched)");
                    if lat_resp.changed() {
                        self.cfg.settings.latency = (lat.round() as u32).clamp(1, 255);
                        changed = true;
                    }
                });

                // Responsiveness
                ui.vertical(|ui| {
                    ui.spacing_mut().item_spacing.y = 6.0;
                    ui.horizontal(|ui| {
                        ui.set_width(col_w);
                        ui.label(
                            egui::RichText::new("Responsiveness")
                                .font(fastframe_fonts::Weight::Medium.font_id(14.0)),
                        );
                        Self::info_icon(
                            ui,
                            "Outgoing game QoS bandwidth limit. 1 = strictest cap (100 Mbps), 100 = No Limit.",
                        );
                        ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                            let lbl = if self.cfg.settings.responsiveness >= 100 {
                                "No Limit".to_owned()
                            } else {
                                format!("{}%", self.cfg.settings.responsiveness)
                            };
                            ui.label(egui::RichText::new(lbl).size(13.5).color(t.muted_foreground));
                        });
                    });
                    let mut resp = self.cfg.settings.responsiveness as f32;
                    let resp_r = ui
                        .add(Slider::new(&mut resp, 1.0..=100.0).step(1.0).length(col_w))
                        .on_hover_text("1% = strictest cap, 100% = No Limit");
                    if resp_r.changed() {
                        self.cfg.settings.responsiveness = (resp.round() as u32).clamp(1, 100);
                        changed = true;
                    }
                });

                // Tuning & Type side-by-side
                ui.add_space(2.0);
                let gap = 16.0;
                let half_w = (col_w - gap) * 0.5;
                ui.horizontal_top(|ui| {
                    ui.vertical(|ui| {
                        ui.set_width(half_w);
                        ui.spacing_mut().item_spacing.y = 6.0;
                        ui.horizontal(|ui| {
                            ui.label(
                                egui::RichText::new("Tuning")
                                    .font(fastframe_fonts::Weight::Medium.font_id(14.0)),
                            );
                            Self::info_icon(ui, "Windows TCP Receive Window Auto-Tuning level.");
                        });
                        let mut tuning = self.cfg.settings.tuning.clone();
                        let r = ui.add(
                            Picker::new("tuning_pick", &mut tuning)
                                .items([
                                    ("disabled".to_owned(), "Disabled"),
                                    ("highly restricted".to_owned(), "Highly Restricted"),
                                    ("restricted".to_owned(), "Restricted"),
                                    ("normal".to_owned(), "Normal"),
                                    ("experimental".to_owned(), "Experimental"),
                                ])
                                .width(half_w),
                        );
                        if r.changed() && tuning != self.cfg.settings.tuning {
                            self.cfg.settings.tuning = tuning;
                            changed = true;
                        }
                    });

                    ui.add_space(gap);

                    ui.vertical(|ui| {
                        ui.set_width(half_w);
                        ui.spacing_mut().item_spacing.y = 6.0;
                        ui.horizontal(|ui| {
                            ui.label(
                                egui::RichText::new("Type")
                                    .font(fastframe_fonts::Weight::Medium.font_id(14.0)),
                            );
                            Self::info_icon(
                                ui,
                                "Tunes packet TTL and TCP window profile for your line (ADSL: 64, VDSL: 128, Fiber: 255).",
                            );
                        });
                        let mut conn = self.cfg.settings.connection_type.clone();
                        let r = ui.add(
                            Picker::new("conn_type_pick", &mut conn)
                                .items([
                                    ("adsl".to_owned(), "ADSL"),
                                    ("vdsl".to_owned(), "VDSL"),
                                    ("fiber".to_owned(), "Fiber"),
                                ])
                                .width(half_w),
                        );
                        if r.changed() && conn != self.cfg.settings.connection_type {
                            self.cfg.settings.connection_type = conn;
                            changed = true;
                        }
                    });
                });

                ui.add_space(4.0);

                // Stable Connection
                ui.horizontal(|ui| {
                    ui.label(
                        egui::RichText::new("Stable Connection")
                            .font(fastframe_fonts::Weight::Medium.font_id(14.0)),
                    );
                    Self::info_icon(
                        ui,
                        "Toggles Windows TCP Explicit Congestion Notification (ECN) for stable links.",
                    );
                    ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                        if ui
                            .add(Toggle::without_label(
                                &mut self.cfg.settings.is_connection_stable,
                            ))
                            .changed()
                        {
                            changed = true;
                        }
                    });
                });

                // Low-Latency Mode
                ui.horizontal(|ui| {
                    ui.label(
                        egui::RichText::new("Low-Latency Mode")
                            .font(fastframe_fonts::Weight::Medium.font_id(14.0)),
                    );
                    Self::info_icon(
                        ui,
                        "Keeps Windows compatibility services (DiagTrack, SysMain, DPS, DusmSvc, WSearch, PcaSvc, Appinfo, BITS) active while running.",
                    );
                    ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                        if ui
                            .add(Toggle::without_label(
                                &mut self.cfg.settings.competitive_mode,
                            ))
                            .changed()
                        {
                            changed = true;
                        }
                    });
                });

                if self.cfg.is_dirty() {
                    ui.add_space(4.0);
                    ui.vertical_centered(|ui| {
                        ui.label(
                            egui::RichText::new(
                                "Settings changed. Stop and Run again to apply.",
                            )
                            .size(13.5)
                            .color(t.danger.background),
                        );
                    });
                }
            });

        if changed {
            self.cfg.settings.normalize();
            self.save_cfg();
        }
    }

    fn draw_presets_tab(&mut self, ui: &mut egui::Ui) {
        let t = tokens(ui.ctx());
        let max_w = 740.0_f32.min(ui.available_width() - 32.0);
        let side_pad = ((ui.available_width() - max_w) * 0.5).max(12.0);

        let mut apply_cfg: Option<(String, NetworkSettings)> = None;
        let mut commit_rename: Option<(u64, String)> = None;

        ui.add_space(14.0);
        let pad_i8 = side_pad.round().clamp(12.0, 127.0) as i8;
        egui::Frame::NONE
            .inner_margin(egui::Margin::symmetric(pad_i8, 0))
            .show(ui, |ui| {
                ui.set_width(max_w);

                // Toolbar row
                ui.horizontal(|ui| {
                    ui.add(
                        Input::search(&mut self.search_presets)
                            .placeholder("Search Presets")
                            .width(220.0),
                    );
                    ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                        if self.select_mode {
                            if ui.add(Button::primary("Done").small()).clicked() {
                                self.select_mode = false;
                                self.selected_presets.clear();
                            }
                            let deletable_count = self
                                .selected_presets
                                .iter()
                                .filter(|&&id| id > 3)
                                .count();
                            if ui
                                .add_enabled(
                                    deletable_count > 0,
                                    Button::destructive("Delete Selected").small(),
                                )
                                .clicked()
                            {
                                let sel = self.selected_presets.clone();
                                self.presets.retain(|p| p.id <= 3 || !sel.contains(&p.id));
                                self.selected_presets.clear();
                                self.save_presets();
                                self.status_notice =
                                    Some((false, format!("Deleted {deletable_count} preset(s).")));
                            }
                            if ui
                                .add_enabled(
                                    !self.selected_presets.is_empty(),
                                    Button::new("Export Selected").small(),
                                )
                                .clicked()
                            {
                                let chosen: Vec<Preset> = self
                                    .presets
                                    .iter()
                                    .filter(|p| self.selected_presets.contains(&p.id))
                                    .cloned()
                                    .collect();
                                if let Some(path) = rfd::FileDialog::new()
                                    .set_file_name("openghast-presets.json")
                                    .add_filter("Preset JSON", &["json"])
                                    .save_file()
                                {
                                    match presets::export_presets_to_file(&path, &chosen) {
                                        Ok(()) => {
                                            self.status_notice =
                                                Some((false, "Presets exported.".to_owned()))
                                        }
                                        Err(err) => self.status_notice = Some((true, err)),
                                    }
                                }
                            }
                            let all_sel = self.selected_presets.len() == self.presets.len()
                                && !self.presets.is_empty();
                            let sel_lbl = if all_sel { "Deselect All" } else { "Select All" };
                            if ui.add(Button::new(sel_lbl).small()).clicked() {
                                if all_sel {
                                    self.selected_presets.clear();
                                } else {
                                    self.selected_presets =
                                        self.presets.iter().map(|p| p.id).collect();
                                }
                            }
                        } else {
                            if ui.add(Button::primary("New Preset").small()).clicked() {
                                self.new_preset_name.clear();
                                self.show_create_preset = true;
                            }
                            if ui.add(Button::new("Import").small()).clicked()
                                && let Some(path) = rfd::FileDialog::new()
                                    .add_filter("Preset JSON or INI", &["json", "ini"])
                                    .pick_file()
                                {
                                    match presets::import_presets_from_file(&path) {
                                        Ok(mut imported) => {
                                            let count = imported.len();
                                            self.presets.append(&mut imported);
                                            self.save_presets();
                                            self.status_notice = Some((
                                                false,
                                                format!("Imported {count} preset(s)."),
                                            ));
                                        }
                                        Err(err) => self.status_notice = Some((true, err)),
                                    }
                                }
                            if ui.add(Button::new("Select").small()).clicked() {
                                self.select_mode = true;
                                self.selected_presets.clear();
                            }
                        }
                    });
                });

                ui.add_space(16.0);

                let query = self.search_presets.trim().to_ascii_lowercase();
                let visible: Vec<Preset> = self
                    .presets
                    .iter()
                    .filter(|p| query.is_empty() || p.name.to_ascii_lowercase().contains(&query))
                    .cloned()
                    .collect();

                if visible.is_empty() {
                    ui.vertical_centered(|ui| {
                        ui.add_space(40.0);
                        ui.label(
                            egui::RichText::new("No matching presets.")
                                .size(14.0)
                                .color(t.muted_foreground),
                        );
                    });
                } else {
                    let gap = 16.0;
                    let card_w = (max_w - gap) * 0.5;
                    egui::ScrollArea::vertical()
                        .auto_shrink([false, false])
                        .show(ui, |ui| {
                            for pair in visible.chunks(2) {
                                ui.horizontal_top(|ui| {
                                    for (idx, p) in pair.iter().enumerate() {
                                        if idx == 1 {
                                            ui.add_space(gap);
                                        }
                                        let card = egui::Frame::NONE
                                            .fill(t.muted)
                                            .corner_radius(8.0)
                                            .stroke(egui::Stroke::new(1.0, t.border))
                                            .inner_margin(egui::Margin::symmetric(14, 10));
                                        card.show(ui, |ui| {
                                            ui.set_width(card_w - 30.0);
                                            ui.set_min_height(32.0);
                                            ui.horizontal(|ui| {
                                                if self.select_mode {
                                                    let mut checked =
                                                        self.selected_presets.contains(&p.id);
                                                    if ui.checkbox(&mut checked, "").changed() {
                                                        if checked {
                                                            self.selected_presets.insert(p.id);
                                                        } else {
                                                            self.selected_presets.remove(&p.id);
                                                        }
                                                    }
                                                }

                                                let summary = format!(
                                                    "Latency {} | Responsiveness {}% | {} | {}",
                                                    p.config.latency,
                                                    p.config.responsiveness,
                                                    p.config.tuning,
                                                    p.config.congestion_provider.to_uppercase()
                                                );

                                                if self.rename_preset_id == Some(p.id) {
                                                    let resp = ui.add(
                                                        Input::new(&mut self.rename_preset_buf)
                                                            .width(150.0)
                                                            .small(),
                                                    );
                                                    if resp.lost_focus()
                                                        && ui.input(|i| {
                                                            i.key_pressed(egui::Key::Enter)
                                                        })
                                                    {
                                                        commit_rename = Some((
                                                            p.id,
                                                            self.rename_preset_buf.clone(),
                                                        ));
                                                    }
                                                } else {
                                                    let lbl = ui
                                                        .label(
                                                            egui::RichText::new(&p.name).font(
                                                                fastframe_fonts::Weight::Medium
                                                                    .font_id(14.0),
                                                            ),
                                                        )
                                                        .on_hover_text(summary);
                                                    if p.id > 3 && lbl.double_clicked() {
                                                        self.rename_preset_id = Some(p.id);
                                                        self.rename_preset_buf = p.name.clone();
                                                    }
                                                }

                                                ui.with_layout(
                                                    egui::Layout::right_to_left(egui::Align::Center),
                                                    |ui| {
                                                        if self.rename_preset_id == Some(p.id) {
                                                            if ui
                                                                .add(Button::primary("Save").small())
                                                                .clicked()
                                                            {
                                                                commit_rename = Some((
                                                                    p.id,
                                                                    self.rename_preset_buf.clone(),
                                                                ));
                                                            }
                                                        } else if ui
                                                            .add(Button::new("Apply").small())
                                                            .clicked()
                                                        {
                                                            apply_cfg = Some((
                                                                p.name.clone(),
                                                                p.config.clone(),
                                                            ));
                                                        }
                                                    },
                                                );
                                            });
                                        });
                                    }
                                });
                                ui.add_space(10.0);
                            }
                        });
                }
            });

        if let Some((name, cfg)) = apply_cfg {
            self.cfg.settings = cfg;
            if self.cfg.settings.mtu >= 576 {
                self.cfg.manual_mtu_value = self.cfg.settings.mtu;
                self.mtu_input = self.cfg.settings.mtu.to_string();
            }
            self.save_cfg();
            self.status_notice = Some((false, format!("Applied preset '{name}'.")));
        }
        if let Some((id, new_name)) = commit_rename {
            let trimmed = new_name.trim();
            if !trimmed.is_empty() {
                if let Some(p) = self.presets.iter_mut().find(|p| p.id == id) {
                    p.name = trimmed.to_owned();
                }
                self.save_presets();
            }
            self.rename_preset_id = None;
        }
    }

    fn draw_advanced_tab(&mut self, ui: &mut egui::Ui) {
        let mut changed = false;
        let t = tokens(ui.ctx());
        let col_w = 520.0_f32.min(ui.available_width() - 32.0);
        let side_pad = ((ui.available_width() - col_w) * 0.5).max(12.0);

        ui.add_space(18.0);
        let pad_i8 = side_pad.round().clamp(12.0, 127.0) as i8;
        egui::Frame::NONE
            .inner_margin(egui::Margin::symmetric(pad_i8, 0))
            .show(ui, |ui| {
                ui.set_width(col_w);
                ui.spacing_mut().item_spacing.y = 15.0;

                // MTU Size: Auto picks the best packet size automatically (recommended);
                // Manual lets you drag (1400..=1500) or type a value (576..=1500) directly.
                ui.vertical(|ui| {
                    ui.spacing_mut().item_spacing.y = 8.0;
                    ui.allocate_ui_with_layout(
                        egui::vec2(col_w, 32.0),
                        egui::Layout::left_to_right(egui::Align::Center),
                        |ui| {
                            ui.label(
                                egui::RichText::new("MTU Size")
                                    .font(fastframe_fonts::Weight::Medium.font_id(14.0)),
                            );
                            Self::info_icon(
                                ui,
                                "Packet size limit. Auto is recommended for most connections. Manual lets you pick 1400-1500 or type 576-1500.",
                            );
                            let seg_id = ui.scope_id().with("mtu_seg_w");
                            let last_w = ui
                                .ctx()
                                .data(|d| d.get_temp::<f32>(seg_id).unwrap_or(116.0));
                            let pad = (ui.available_width() - last_w).max(8.0);
                            ui.add_space(pad);
                            let mut is_auto = self.cfg.settings.mtu == 0;
                            let r = ui.add(
                                Picker::new("mtu_mode_pick", &mut is_auto)
                                    .style(&picker_styles::Segmented)
                                    .items([(true, "Auto"), (false, "Manual")]),
                            );
                            let w = r.rect.width();
                            if (w - last_w).abs() > 0.5 && w > 20.0 {
                                ui.ctx().data_mut(|d| {
                                    d.insert_temp(seg_id, w);
                                });
                                ui.ctx().request_repaint();
                            }
                            if r.changed() {
                                if is_auto {
                                    self.cfg.settings.mtu = 0;
                                } else {
                                    let val = self.cfg.manual_mtu_value.clamp(576, 1500);
                                    self.cfg.settings.mtu = val;
                                    self.mtu_input = val.to_string();
                                }
                                changed = true;
                            }
                        },
                    );

                    if self.cfg.settings.mtu != 0 {
                        ui.horizontal(|ui| {
                            let mut mtu_f = (self.cfg.settings.mtu as f32).clamp(1400.0, 1500.0);
                            let mtu_r = ui
                                .add(
                                    Slider::new(&mut mtu_f, 1400.0..=1500.0)
                                        .step(1.0)
                                        .length((col_w - 154.0).max(150.0)),
                                )
                                .on_hover_text("1400 = smaller packets, 1500 = standard Ethernet MTU");
                            if mtu_r.changed() {
                                let v = (mtu_f.round() as u32).clamp(576, 1500);
                                self.cfg.settings.mtu = v;
                                self.cfg.manual_mtu_value = v;
                                self.mtu_input = v.to_string();
                                changed = true;
                            }
                            ui.add_space(6.0);
                            let inp = ui.add(
                                Input::new(&mut self.mtu_input)
                                    .placeholder("1500")
                                    .width(70.0)
                                    .small(),
                            );
                            if inp.changed() {
                                self.mtu_input.retain(|c| c.is_ascii_digit());
                                if self.mtu_input.len() > 4 {
                                    self.mtu_input.truncate(4);
                                }
                                if let Ok(v) = self.mtu_input.parse::<u32>()
                                    && (576..=1500).contains(&v) {
                                        self.cfg.settings.mtu = v;
                                        self.cfg.manual_mtu_value = v;
                                        changed = true;
                                    }
                            }
                            if inp.lost_focus() {
                                let clamped = self
                                    .mtu_input
                                    .parse::<u32>()
                                    .unwrap_or(self.cfg.settings.mtu)
                                    .clamp(576, 1500);
                                let prev = self.cfg.settings.mtu;
                                self.cfg.settings.mtu = clamped;
                                self.cfg.manual_mtu_value = clamped;
                                self.mtu_input = clamped.to_string();
                                if clamped != prev {
                                    changed = true;
                                }
                            }
                            ui.add_space(4.0);
                            if ui
                                .add_enabled(!self.busy, Button::new("Detect").small())
                                .clicked()
                            {
                                self.spawn_mtu_detect();
                            }
                        });
                    } else {
                        ui.label(
                            egui::RichText::new(
                                "Recommended: automatically uses the best packet size for your connection.",
                            )
                            .size(12.5)
                            .color(t.muted_foreground),
                        );
                    }
                });

                // Packets Delay
                ui.vertical(|ui| {
                    ui.spacing_mut().item_spacing.y = 6.0;
                    ui.horizontal(|ui| {
                        ui.set_width(col_w);
                        ui.label(
                            egui::RichText::new("Packets Delay")
                                .font(fastframe_fonts::Weight::Medium.font_id(14.0)),
                        );
                        Self::info_icon(
                            ui,
                            "Wait timer before sending TCP ACK packets (TcpDelAckTicks). 0 = fastest (off), 6 = slowest.",
                        );
                        ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                            ui.label(
                                egui::RichText::new(format!("{}", self.cfg.settings.packets_delay))
                                    .size(13.5)
                                    .color(t.muted_foreground),
                            );
                        });
                    });
                    let mut pd = self.cfg.settings.packets_delay as f32;
                    let pd_r = ui
                        .add(Slider::new(&mut pd, 0.0..=6.0).step(1.0).length(col_w))
                        .on_hover_text("0 = fastest (no delay), 6 = slowest");
                    if pd_r.changed() {
                        self.cfg.settings.packets_delay = (pd.round() as u32).clamp(0, 6);
                        changed = true;
                    }
                });

                // Network Priority
                ui.vertical(|ui| {
                    ui.spacing_mut().item_spacing.y = 6.0;
                    ui.horizontal(|ui| {
                        ui.set_width(col_w);
                        ui.label(
                            egui::RichText::new("Network Priority")
                                .font(fastframe_fonts::Weight::Medium.font_id(14.0)),
                        );
                        Self::info_icon(
                            ui,
                            "Windows multimedia share (SystemResponsiveness). 0 = highest priority, 100 = lowest priority.",
                        );
                        ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                            ui.label(
                                egui::RichText::new(format!(
                                    "{}",
                                    self.cfg.settings.network_priority
                                ))
                                .size(13.5)
                                .color(t.muted_foreground),
                            );
                        });
                    });
                    let mut np = self.cfg.settings.network_priority as f32;
                    let np_r = ui
                        .add(Slider::new(&mut np, 0.0..=100.0).step(1.0).length(col_w))
                        .on_hover_text("0 = highest priority, 100 = lowest priority");
                    if np_r.changed() {
                        self.cfg.settings.network_priority = (np.round() as u32).clamp(0, 100);
                        changed = true;
                    }
                });

                // Congestion Provider
                ui.horizontal(|ui| {
                    ui.label(
                        egui::RichText::new("Congestion Provider")
                            .font(fastframe_fonts::Weight::Medium.font_id(14.0)),
                    );
                    Self::info_icon(
                        ui,
                        "Windows TCP congestion control algorithm (falls back to CUBIC if unsupported).",
                    );
                    ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                        let mut cong = self.cfg.settings.congestion_provider.clone();
                        let r = ui.add(
                            Picker::new("cong_pick", &mut cong)
                                .items([
                                    ("default".to_owned(), "Default"),
                                    ("cubic".to_owned(), "CUBIC"),
                                    ("newreno".to_owned(), "NewReno"),
                                    ("ledbat".to_owned(), "LEDBAT"),
                                    ("bbr2".to_owned(), "BBR2"),
                                    ("ctcp".to_owned(), "CTCP"),
                                ])
                                .width(200.0),
                        );
                        if r.changed() && cong != self.cfg.settings.congestion_provider {
                            self.cfg.settings.congestion_provider = cong;
                            changed = true;
                        }
                    });
                });

                ui.add_space(2.0);

                // Process Priority
                ui.horizontal(|ui| {
                    ui.label(
                        egui::RichText::new("Process Priority")
                            .font(fastframe_fonts::Weight::Medium.font_id(14.0)),
                    );
                    Self::info_icon(
                        ui,
                        "Sets running game process priority class to High while active.",
                    );
                    ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                        if ui
                            .add(Toggle::without_label(
                                &mut self.cfg.settings.ghast_priority_mode,
                            ))
                            .changed()
                        {
                            changed = true;
                        }
                    });
                });

                // Network Power Saving
                ui.horizontal(|ui| {
                    ui.label(
                        egui::RichText::new("Network Power Saving")
                            .font(fastframe_fonts::Weight::Medium.font_id(14.0)),
                    );
                    Self::info_icon(
                        ui,
                        "Enable to turn off NIC power-saving features (*EEE, Flow Control, Green Ethernet) to avoid latency spikes.",
                    );
                    ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                        if ui
                            .add(Toggle::without_label(
                                &mut self.cfg.settings.network_power_saving,
                            ))
                            .changed()
                        {
                            changed = true;
                        }
                    });
                });

                // Optional System Optimizations (off by default)
                ui.horizontal(|ui| {
                    ui.label(
                        egui::RichText::new("System Optimizations")
                            .font(fastframe_fonts::Weight::Medium.font_id(14.0)),
                    );
                    Self::info_icon(
                        ui,
                        "Optional: adjusts Windows memory paging/cache and disables telemetry/feedback notifications while running.",
                    );
                    ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                        if ui
                            .add(Toggle::without_label(
                                &mut self.cfg.settings.system_optimizations,
                            ))
                            .changed()
                        {
                            changed = true;
                        }
                    });
                });

                if self.cfg.is_dirty() {
                    ui.add_space(4.0);
                    ui.vertical_centered(|ui| {
                        ui.label(
                            egui::RichText::new(
                                "Settings changed. Stop and Run again to apply.",
                            )
                            .size(13.5)
                            .color(t.danger.background),
                        );
                    });
                }
            });

        if changed {
            self.cfg.settings.normalize();
            self.save_cfg();
        }
    }

    /// Clean, spacious 2-column App Settings view opened by the top-right Gear icon.
    fn draw_preferences_page(&mut self, ui: &mut egui::Ui) {
        let t = tokens(ui.ctx());
        let max_w = 760.0_f32.min(ui.available_width() - 32.0);
        let side_pad = ((ui.available_width() - max_w) * 0.5).max(12.0);
        let gap = 16.0;
        let col_w = (max_w - gap) * 0.5;

        let pad_i8 = side_pad.round().clamp(12.0, 127.0) as i8;
        egui::ScrollArea::vertical()
            .auto_shrink([false, false])
            .show(ui, |ui| {
                ui.add_space(16.0);
                egui::Frame::NONE
                    .inner_margin(egui::Margin::symmetric(pad_i8, 0))
                    .show(ui, |ui| {
                        ui.horizontal_top(|ui| {
                    // Left column: Startup & Tray + Appearance
                    ui.vertical(|ui| {
                        ui.set_width(col_w);
                        ui.spacing_mut().item_spacing.y = 12.0;

                        GroupBox::new().title("Startup & Tray").show(ui, |ui| {
                            ui.spacing_mut().item_spacing.y = 10.0;
                            let mode_chosen = self.installed_on_pc || self.is_portable;
                            let can_apply_startup = mode_chosen && self.startup_enabled;

                            ui.horizontal(|ui| {
                                let lbl_color = if mode_chosen {
                                    t.foreground
                                } else {
                                    t.muted_foreground
                                };
                                ui.label(egui::RichText::new("Launch at Startup").color(lbl_color));
                                ui.with_layout(
                                    egui::Layout::right_to_left(egui::Align::Center),
                                    |ui| {
                                        let r = ui
                                            .add_enabled(
                                                mode_chosen,
                                                Toggle::without_label(&mut self.startup_enabled),
                                            )
                                            .on_disabled_hover_text(
                                                "Choose Install or Portable mode first.",
                                            );
                                        if r.changed() {
                                            match install::set_launch_at_startup(
                                                self.startup_enabled,
                                            ) {
                                                Ok(()) => {
                                                    self.cfg.launch_at_startup =
                                                        self.startup_enabled;
                                                    self.save_cfg();
                                                }
                                                Err(err) => {
                                                    self.startup_enabled = !self.startup_enabled;
                                                    self.status_notice = Some((true, err));
                                                }
                                            }
                                        }
                                    },
                                );
                            });
                            ui.separator();
                            ui.horizontal(|ui| {
                                let lbl_color = if can_apply_startup {
                                    t.foreground
                                } else {
                                    t.muted_foreground
                                };
                                ui.label(egui::RichText::new("Apply on Startup").color(lbl_color));
                                ui.with_layout(
                                    egui::Layout::right_to_left(egui::Align::Center),
                                    |ui| {
                                        let r = ui
                                            .add_enabled(
                                                can_apply_startup,
                                                Toggle::without_label(
                                                    &mut self.cfg.apply_on_startup,
                                                ),
                                            )
                                            .on_disabled_hover_text(if !mode_chosen {
                                                "Choose Install or Portable mode first."
                                            } else {
                                                "Enable Launch at Startup first."
                                            });
                                        if r.changed() {
                                            self.save_cfg();
                                        }
                                    },
                                );
                            });
                            ui.separator();
                            ui.horizontal(|ui| {
                                ui.label("System Tray Icon");
                                ui.with_layout(
                                    egui::Layout::right_to_left(egui::Align::Center),
                                    |ui| {
                                        if ui
                                            .add(Toggle::without_label(
                                                &mut self.cfg.show_tray_icon,
                                            ))
                                            .changed()
                                        {
                                            self.sync_tray_presence();
                                            self.save_cfg();
                                        }
                                    },
                                );
                            });
                            ui.separator();
                            ui.horizontal(|ui| {
                                let lbl_color = if self.cfg.show_tray_icon {
                                    t.foreground
                                } else {
                                    t.muted_foreground
                                };
                                ui.label(
                                    egui::RichText::new("Minimize to Tray on Close")
                                        .color(lbl_color),
                                );
                                ui.with_layout(
                                    egui::Layout::right_to_left(egui::Align::Center),
                                    |ui| {
                                        if ui
                                            .add_enabled(
                                                self.cfg.show_tray_icon,
                                                Toggle::without_label(&mut self.cfg.close_to_tray),
                                            )
                                            .changed()
                                        {
                                            self.save_cfg();
                                        }
                                    },
                                );
                            });
                        });

                        GroupBox::new().title("Appearance").show(ui, |ui| {
                            ui.spacing_mut().item_spacing.y = 10.0;
                            ui.horizontal(|ui| {
                                ui.label("Mode");
                                ui.with_layout(
                                    egui::Layout::right_to_left(egui::Align::Center),
                                    |ui| {
                                        let mut dark = self.cfg.dark_mode;
                                        let r = ui.add(
                                            Picker::new("mode_pick", &mut dark)
                                                .style(&picker_styles::Segmented)
                                                .items([(true, "Dark"), (false, "Light")]),
                                        );
                                        if r.changed() && dark != self.cfg.dark_mode {
                                            self.cfg.dark_mode = dark;
                                            self.theme_dirty = true;
                                            self.save_cfg();
                                        }
                                    },
                                );
                            });
                            ui.separator();
                            ui.vertical(|ui| {
                                ui.label(
                                    egui::RichText::new("Style")
                                        .size(13.0)
                                        .color(t.muted_foreground),
                                );
                                ui.add_space(4.0);
                                let mut cur = self.cfg.look.clone();
                                let r = ui.add(
                                    Picker::new("look_pick", &mut cur)
                                        .style(&picker_styles::Segmented)
                                        .items(LOOK_NAMES.map(|n| (n.to_ascii_lowercase(), n))),
                                );
                                if r.changed() && cur != self.cfg.look {
                                    self.cfg.look = cur;
                                    self.theme_dirty = true;
                                    self.save_cfg();
                                }
                            });
                            ui.separator();
                            ui.horizontal(|ui| {
                                ui.label("Theme");
                                ui.with_layout(
                                    egui::Layout::right_to_left(egui::Align::Center),
                                    |ui| {
                                        let mut chosen = self.cfg.theme.clone();
                                        let mut items: Vec<(Option<String>, String)> =
                                            vec![(None, "Default".to_owned())];
                                        for th in &self.themes {
                                            items.push((Some(th.name.clone()), th.name.clone()));
                                        }
                                        let r = ui.add(
                                            Picker::new("theme_pick", &mut chosen)
                                                .items(items)
                                                .width(175.0),
                                        );
                                        if r.changed() && chosen != self.cfg.theme {
                                            self.cfg.theme = chosen;
                                            self.theme_dirty = true;
                                            self.save_cfg();
                                        }
                                    },
                                );
                            });
                        });
                    });

                    ui.add_space(gap);

                    // Right column: Config & Reset + Install & Updates
                    ui.vertical(|ui| {
                        ui.set_width(col_w);
                        ui.spacing_mut().item_spacing.y = 12.0;

                        GroupBox::new().title("Config & Reset").show(ui, |ui| {
                            ui.spacing_mut().item_spacing.y = 10.0;
                            ui.horizontal(|ui| {
                                ui.label("Import Config File");
                                ui.with_layout(
                                    egui::Layout::right_to_left(egui::Align::Center),
                                    |ui| {
                                        if ui.add(Button::new("Import").small()).clicked()
                                            && let Some(path) = rfd::FileDialog::new()
                                                .add_filter("Config / Preset", &["json", "ini"])
                                                .pick_file()
                                            {
                                                match presets::import_presets_from_file(&path) {
                                                    Ok(mut list) if !list.is_empty() => {
                                                        let imported = list.remove(0).config;
                                                        self.cfg.settings = imported;
                                                        if self.cfg.settings.mtu >= 576 {
                                                            self.cfg.manual_mtu_value =
                                                                self.cfg.settings.mtu;
                                                            self.mtu_input =
                                                                self.cfg.settings.mtu.to_string();
                                                        }
                                                        self.save_cfg();
                                                        self.push_log(format!(
                                                            "[OK] Imported config from {}",
                                                            path.display()
                                                        ));
                                                        self.status_notice = Some((
                                                            false,
                                                            "Imported config file.".to_owned(),
                                                        ));
                                                    }
                                                    Ok(_) => {
                                                        self.status_notice = Some((
                                                            true,
                                                            "File did not contain any settings."
                                                                .to_owned(),
                                                        ));
                                                    }
                                                    Err(err) => {
                                                        self.status_notice = Some((true, err));
                                                    }
                                                }
                                            }
                                    },
                                );
                            });
                            ui.separator();
                            ui.horizontal(|ui| {
                                ui.label("Windows Settings");
                                ui.with_layout(
                                    egui::Layout::right_to_left(egui::Align::Center),
                                    |ui| {
                                        if ui
                                            .add_enabled(
                                                !self.busy,
                                                Button::destructive("Restore").small(),
                                            )
                                            .clicked()
                                        {
                                            self.confirm_restore_defaults = true;
                                        }
                                    },
                                );
                            });
                        });

                        GroupBox::new().title("Install & Updates").show(ui, |ui| {
                            ui.spacing_mut().item_spacing.y = 10.0;
                            ui.horizontal(|ui| {
                                let mode_text = if self.is_portable {
                                    "Portable"
                                } else if self.installed_on_pc {
                                    "Installed"
                                } else {
                                    "Standalone"
                                };
                                ui.label("Mode");
                                ui.add(Tag::new(mode_text).small());
                                ui.with_layout(
                                    egui::Layout::right_to_left(egui::Align::Center),
                                    |ui| {
                                        if self.installed_on_pc {
                                            if ui
                                                .add_enabled(
                                                    !self.busy,
                                                    Button::destructive("Uninstall").small(),
                                                )
                                                .clicked()
                                            {
                                                self.spawn_uninstall();
                                            }
                                        } else {
                                            if ui.add(Button::primary("Install").small()).clicked()
                                            {
                                                self.show_first_run_install = true;
                                            }
                                            if !self.is_portable
                                                && ui.add(Button::new("Portable").small()).clicked()
                                            {
                                                match install::enable_portable_here() {
                                                    Ok(_) => {
                                                        self.is_portable = true;
                                                        self.cfg.install_prompt_seen = true;
                                                        self.cfg.dismissed_install_fingerprint =
                                                            Some(self.exe_fingerprint.clone());
                                                        self.save_cfg();
                                                        self.status_notice = Some((
                                                            false,
                                                            "Portable mode enabled.".to_owned(),
                                                        ));
                                                    }
                                                    Err(err) => {
                                                        self.status_notice = Some((true, err));
                                                    }
                                                }
                                            }
                                        }
                                    },
                                );
                            });
                            ui.separator();
                            ui.horizontal(|ui| {
                                ui.label(
                                    egui::RichText::new(format!("v{APP_VERSION}"))
                                        .size(13.5)
                                        .color(t.muted_foreground),
                                );
                                ui.add_space(4.0);
                                {
                                    let ctx = ui.ctx().clone();
                                    let (rect, resp) = ui.allocate_exact_size(
                                        egui::vec2(26.0, 26.0),
                                        egui::Sense::click(),
                                    );
                                    let resp = resp
                                        .on_hover_cursor(egui::CursorIcon::PointingHand)
                                        .on_hover_text("Open OpenGhast on GitHub");
                                    let hov = ctx.animate_bool_with_time(
                                        resp.id.with("gh_cfg_h"),
                                        resp.hovered(),
                                        0.12,
                                    );
                                    if hov > 0.01 {
                                        ui.painter().rect_filled(
                                            rect,
                                            6.0,
                                            t.muted.gamma_multiply(0.85 * hov),
                                        );
                                    }
                                    let tint = blend_color(t.muted_foreground, t.foreground, hov);
                                    let img_rect = egui::Rect::from_center_size(
                                        rect.center(),
                                        egui::vec2(16.0, 16.0),
                                    );
                                    UiIcon::Github.image(tint, 16.0).paint_at(ui, img_rect);
                                    if resp.clicked() {
                                        install::open_url_in_browser(REPO_URL);
                                    }
                                }
                                if ui.add(Button::ghost("Licenses").small()).clicked() {
                                    self.show_licenses = true;
                                }
                                ui.with_layout(
                                    egui::Layout::right_to_left(egui::Align::Center),
                                    |ui| {
                                        if ui
                                            .add_enabled(
                                                !self.busy,
                                                Button::new("Check Updates").small(),
                                            )
                                            .clicked()
                                        {
                                            self.spawn_update_check();
                                        }
                                        if let Some(info) = self.update_info.clone()
                                            && info.update_available {
                                                if let Some(dl) = info.download_url {
                                                    if ui
                                                        .add_enabled(
                                                            !self.busy,
                                                            Button::primary("Update Now").small(),
                                                        )
                                                        .clicked()
                                                    {
                                                        self.spawn_download_update(
                                                            dl,
                                                            info.sha256_url,
                                                        );
                                                    }
                                                } else if ui
                                                    .add(Button::primary("Open Release").small())
                                                    .clicked()
                                                {
                                                    install::open_url_in_browser(&info.release_url);
                                                }
                                            }
                                    },
                                );
                            });
                        });

                        GroupBox::new().title("Logs").show(ui, |ui| {
                            ui.spacing_mut().item_spacing.y = 8.0;
                            let log_bg = if self.cfg.dark_mode {
                                egui::Color32::from_rgb(14, 14, 15)
                            } else {
                                egui::Color32::from_rgb(244, 244, 246)
                            };
                            egui::Frame::NONE
                                .fill(log_bg)
                                .corner_radius(egui::CornerRadius::same(6))
                                .inner_margin(egui::Margin::same(8))
                                .stroke(egui::Stroke::new(1.0, t.border))
                                .show(ui, |ui| {
                                    ui.set_width(ui.available_width());
                                    egui::ScrollArea::vertical()
                                        .id_salt("og_logs_scroll")
                                        .max_height(132.0)
                                        .min_scrolled_height(132.0)
                                        .stick_to_bottom(true)
                                        .show(ui, |ui| {
                                            ui.set_width(ui.available_width());
                                            if self.logs.is_empty() {
                                                ui.label(
                                                    egui::RichText::new("No activity yet.")
                                                        .font(egui::FontId::monospace(11.5))
                                                        .color(t.muted_foreground),
                                                );
                                            } else {
                                                for entry in &self.logs {
                                                    let col = if entry.contains("[ERR]") {
                                                        t.danger.background
                                                    } else if entry.contains("[WARN]") {
                                                        egui::Color32::from_rgb(234, 179, 8)
                                                    } else if entry.contains("[DONE]") {
                                                        egui::Color32::from_rgb(34, 197, 94)
                                                    } else {
                                                        t.muted_foreground
                                                    };
                                                    ui.label(
                                                        egui::RichText::new(entry)
                                                            .font(egui::FontId::monospace(11.0))
                                                            .color(col),
                                                    );
                                                }
                                            }
                                        });
                                });
                            ui.horizontal(|ui| {
                                ui.with_layout(
                                    egui::Layout::right_to_left(egui::Align::Center),
                                    |ui| {
                                        if ui.add(Button::ghost("Clear").small()).clicked() {
                                            self.logs.clear();
                                        }
                                        if ui.add(Button::new("Copy").small()).clicked() {
                                            let all = self.logs.join("\n");
                                            ui.ctx().copy_text(all);
                                            self.status_notice =
                                                Some((false, "Logs copied.".to_owned()));
                                        }
                                    },
                                );
                            });
                        });
                    });
                });
                });
                ui.add_space(18.0);
            });
    }

    fn draw_dialogs(&mut self, ctx: &egui::Context) {
        // 1. First-launch Safety Disclaimer (shown once before using OpenGhast)
        let mut disclaimer_action: Option<&str> = None;
        let mut show_disc = self.show_disclaimer;
        if show_disc {
            let t = tokens(ctx);
            Dialog::new("first_run_disclaimer_dlg")
                .title("Safety Disclaimer")
                .description("Please read before using OpenGhast:")
                .footer(|ui| {
                    if ui.add(Button::primary("Accept and Continue")).clicked() {
                        disclaimer_action = Some("accept");
                        ui.close();
                    }
                    if ui.add(Button::ghost("Exit Program")).clicked() {
                        disclaimer_action = Some("exit");
                        ui.close();
                    }
                })
                .show(ctx, &mut show_disc, |ui| {
                    ui.spacing_mut().item_spacing.y = 10.0;
                    ui.vertical(|ui| {
                        ui.spacing_mut().item_spacing.y = 3.0;
                        ui.label(
                            egui::RichText::new("1. Everything is \"use at your own risk\".")
                                .font(fastframe_fonts::Weight::Medium.font_id(13.5)),
                        );
                        ui.horizontal_wrapped(|ui| {
                            ui.spacing_mut().item_spacing.x = 4.0;
                            ui.label("We are");
                            ui.label(
                                egui::RichText::new("NOT LIABLE")
                                    .font(fastframe_fonts::Weight::SemiBold.font_id(13.5))
                                    .color(t.danger.background),
                            );
                            ui.label("if you damage your system in any way");
                        });
                        ui.label(
                            egui::RichText::new("(ex. not following the disclaimers carefully).")
                                .size(12.5)
                                .color(t.muted_foreground),
                        );
                    });
                    ui.vertical(|ui| {
                        ui.spacing_mut().item_spacing.y = 3.0;
                        ui.label(
                            egui::RichText::new(
                                "2. OpenGhast modifies Windows TCP/IP, QoS, NIC registry keys, and optional services.",
                            )
                            .font(fastframe_fonts::Weight::Medium.font_id(13.5)),
                        );
                        ui.label(
                            egui::RichText::new(
                                "A baseline snapshot is saved before changes so Stop can restore your previous settings.",
                            )
                            .size(12.5)
                            .color(t.muted_foreground),
                        );
                    });
                });
            match disclaimer_action {
                Some("accept") => {
                    self.show_disclaimer = false;
                    self.cfg.disclaimer_accepted = true;
                    self.save_cfg();
                }
                Some("exit") => {
                    self.show_disclaimer = false;
                    self.quit_requested = true;
                    ctx.send_viewport_cmd(egui::ViewportCommand::Close);
                    return;
                }
                _ => {
                    // Keep disclaimer open until the user accepts or exits.
                    self.show_disclaimer = true;
                }
            }
            Self::draw_modal_drag_strip(ctx);
            return;
        }

        // 2. First-time / Setup Install (with custom install folder & optional Desktop shortcut)
        let mut choice: Option<&str> = None;
        let already_installed = self.installed_on_pc;
        let dlg_title = if already_installed {
            "OpenGhast Setup"
        } else {
            "Install OpenGhast"
        };
        let dlg_desc = if already_installed {
            "OpenGhast is already installed. Update your installation or uninstall it right away."
        } else {
            "Choose where to install OpenGhast, or run it in portable mode."
        };
        Dialog::new("first_run_install_dlg")
            .title(dlg_title)
            .description(dlg_desc)
            .footer(|ui| {
                if already_installed {
                    if ui.add(Button::primary("Update Install")).clicked() {
                        choice = Some("install");
                        ui.close();
                    }
                    if ui.add(Button::destructive("Uninstall")).clicked() {
                        choice = Some("uninstall");
                        ui.close();
                    }
                    if ui.add(Button::ghost("Open App")).clicked() {
                        choice = Some("skip");
                        ui.close();
                    }
                } else {
                    if ui.add(Button::primary("Install")).clicked() {
                        choice = Some("install");
                        ui.close();
                    }
                    if ui.add(Button::new("Portable")).clicked() {
                        choice = Some("portable");
                        ui.close();
                    }
                    if ui.add(Button::ghost("Not Now")).clicked() {
                        choice = Some("skip");
                        ui.close();
                    }
                }
            })
            .show(ctx, &mut self.show_first_run_install, |ui| {
                ui.spacing_mut().item_spacing.y = 10.0;
                ui.vertical(|ui| {
                    ui.spacing_mut().item_spacing.y = 5.0;
                    ui.label(
                        egui::RichText::new("Install Location")
                            .font(fastframe_fonts::Weight::Medium.font_id(13.0)),
                    );
                    ui.horizontal(|ui| {
                        ui.add(
                            Input::new(&mut self.install_dir_input)
                                .placeholder(r"C:\Program Files\OpenGhast")
                                .width(275.0)
                                .small(),
                        );
                        if ui.add(Button::new("Browse").small()).clicked() {
                            let start_dir = PathBuf::from(self.install_dir_input.trim());
                            let mut dlg = rfd::FileDialog::new().set_title("Choose Install Folder");
                            if start_dir.is_dir() {
                                dlg = dlg.set_directory(&start_dir);
                            }
                            if let Some(mut picked) = dlg.pick_folder() {
                                let ends_with_og = picked
                                    .file_name()
                                    .and_then(|n| n.to_str())
                                    .is_some_and(|n| n.eq_ignore_ascii_case("OpenGhast"));
                                if !ends_with_og {
                                    picked = picked.join("OpenGhast");
                                }
                                self.install_dir_input = picked.to_string_lossy().into_owned();
                            }
                        }
                    });
                });
                ui.horizontal(|ui| {
                    ui.label("Create Desktop shortcut");
                    ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                        ui.add(Toggle::without_label(&mut self.install_desktop_shortcut));
                    });
                });
            });
        if let Some(act) = choice {
            self.cfg.install_prompt_seen = true;
            self.cfg.dismissed_install_fingerprint = Some(self.exe_fingerprint.clone());
            match act {
                "install" => {
                    let chosen = PathBuf::from(self.install_dir_input.trim());
                    let target_opt = if chosen.as_os_str().is_empty() {
                        None
                    } else {
                        Some(chosen.as_path())
                    };
                    match install::install_to_pc(
                        target_opt,
                        self.install_desktop_shortcut,
                        Some(&self.config_dir),
                    ) {
                        Ok(dst) => {
                            self.installed_on_pc = true;
                            self.startup_enabled = true;
                            self.cfg.launch_at_startup = true;
                            if let Some(dir) = dst.parent() {
                                let _ = self.cfg.save(dir);
                            }
                            if !install::is_running_installed() {
                                install::handoff_to_installed(&dst);
                                self.quit_requested = true;
                                ctx.send_viewport_cmd(egui::ViewportCommand::Close);
                            } else {
                                self.status_notice =
                                    Some((false, format!("Installed to {}", dst.display())));
                            }
                        }
                        Err(err) => self.status_notice = Some((true, err)),
                    }
                }
                "uninstall" => {
                    self.spawn_uninstall();
                }
                "portable" => match install::enable_portable_here() {
                    Ok(_) => {
                        self.is_portable = true;
                        self.status_notice = Some((false, "Portable mode enabled.".to_owned()));
                    }
                    Err(err) => self.status_notice = Some((true, err)),
                },
                _ => {}
            }
            self.save_cfg();
        } else if !self.show_first_run_install
            && self.cfg.dismissed_install_fingerprint.as_deref()
                != Some(self.exe_fingerprint.as_str())
            && !install::is_running_installed()
            && !self.is_portable
            && self.screenshot_out.is_none()
        {
            // Closed via Escape or overlay click
            self.cfg.install_prompt_seen = true;
            self.cfg.dismissed_install_fingerprint = Some(self.exe_fingerprint.clone());
            self.save_cfg();
        }

        // Create Preset modal
        let mut create_ok = false;
        Dialog::new("create_preset_dlg")
            .title("New Preset")
            .description("Saves current Settings and Advanced values as a reusable preset.")
            .footer(|ui| {
                if ui.add(Button::primary("Create")).clicked() {
                    create_ok = true;
                    ui.close();
                }
                if ui.add(Button::new("Cancel")).clicked() {
                    ui.close();
                }
            })
            .show(ctx, &mut self.show_create_preset, |ui| {
                ui.add(Input::new(&mut self.new_preset_name).placeholder("Preset Name"));
            });
        if create_ok {
            let name = self.new_preset_name.trim().to_owned();
            if !name.is_empty() {
                self.presets.push(Preset {
                    id: presets::new_preset_id(),
                    name: name.clone(),
                    config: self.cfg.settings.clone(),
                });
                self.save_presets();
                self.status_notice = Some((false, format!("Saved preset '{name}'.")));
            }
        }

        // Start network tweaks simple confirmation modal
        if let Some(_pending) = self.confirm_adapter_restart {
            let mut open = true;
            let mut confirm = false;
            Dialog::new("nic_restart_dlg")
                .title("Start Network Tweaks?")
                .description("Your internet may briefly reconnect.")
                .footer(|ui| {
                    if ui.add(Button::primary("Continue")).clicked() {
                        confirm = true;
                        ui.close();
                    }
                    if ui.add(Button::new("Cancel")).clicked() {
                        ui.close();
                    }
                })
                .show(ctx, &mut open, |_| {});
            if confirm {
                self.confirm_adapter_restart = None;
                self.spawn_apply(true);
            } else if !open {
                self.confirm_adapter_restart = None;
            }
        }

        // Stop network tweaks simple confirmation modal
        let mut stop_confirmed = false;
        Dialog::new("stop_tweaks_dlg")
            .title("Stop Network Tweaks?")
            .description("This will stop tweaks and restore your network settings.")
            .footer(|ui| {
                if ui.add(Button::destructive("Stop")).clicked() {
                    stop_confirmed = true;
                    ui.close();
                }
                if ui.add(Button::new("Cancel")).clicked() {
                    ui.close();
                }
            })
            .show(ctx, &mut self.confirm_stop, |_| {});
        if stop_confirmed {
            self.spawn_stop(true, false);
        }

        // Closing app while tweaks are still running modal
        let mut stop_and_exit = false;
        Dialog::new("close_while_running_dlg")
            .title("Tweaks Still Running")
            .description("You need to stop network tweaks before closing.")
            .footer(|ui| {
                if ui.add(Button::destructive("Stop & Exit")).clicked() {
                    stop_and_exit = true;
                    ui.close();
                }
                if ui.add(Button::new("Cancel")).clicked() {
                    ui.close();
                }
            })
            .show(ctx, &mut self.confirm_close_running, |_| {});
        if stop_and_exit {
            self.spawn_stop(true, true);
        }

        // Restore Windows defaults modal
        let mut restore_confirmed = false;
        Dialog::new("restore_defaults_dlg")
            .title("Restore Windows Settings")
            .description(
                "Reverts TCP/IP, QoS, and network tweaks back to your captured Windows baseline.",
            )
            .footer(|ui| {
                if ui.add(Button::destructive("Restore")).clicked() {
                    restore_confirmed = true;
                    ui.close();
                }
                if ui.add(Button::new("Cancel")).clicked() {
                    ui.close();
                }
            })
            .show(ctx, &mut self.confirm_restore_defaults, |_| {});
        if restore_confirmed {
            self.spawn_stop(true, false);
        }

        // Embedded Open-Source Licenses modal
        if self.show_licenses {
            let t = tokens(ctx);
            Dialog::new("licenses_dlg")
                .title("Open-Source Licenses")
                .description("Third-party libraries, fonts, and icons bundled with OpenGhast.")
                .footer(|ui| {
                    if ui.add(Button::primary("Close")).clicked() {
                        ui.close();
                    }
                })
                .show(ctx, &mut self.show_licenses, |ui| {
                    egui::ScrollArea::vertical()
                        .id_salt("og_licenses_scroll")
                        .max_height(300.0)
                        .show(ui, |ui| {
                            ui.set_width(420.0);
                            ui.label(
                                egui::RichText::new(THIRD_PARTY_NOTICES)
                                    .font(egui::FontId::monospace(11.0))
                                    .color(t.muted_foreground),
                            );
                        });
                });
        }

        if self.show_first_run_install
            || self.show_licenses
            || self.show_create_preset
            || self.rename_preset_id.is_some()
            || self.confirm_adapter_restart.is_some()
            || self.confirm_stop
            || self.confirm_close_running
            || self.confirm_restore_defaults
        {
            Self::draw_modal_drag_strip(ctx);
        }
    }

    fn draw_modal_drag_strip(ctx: &egui::Context) {
        let drag_w = (ctx.content_rect().width() - 136.0).max(160.0);
        let area = egui::Area::new(egui::Id::unique("modal_titlebar_drag"))
            .order(egui::Order::Foreground)
            .fixed_pos(egui::pos2(0.0, 0.0))
            .show(ctx, |ui| {
                let (_, resp) = ui.allocate_exact_size(
                    egui::vec2(drag_w, HEADER_HEIGHT),
                    egui::Sense::drag(),
                );
                if resp.drag_started_by(egui::PointerButton::Primary) {
                    ctx.send_viewport_cmd(egui::ViewportCommand::StartDrag);
                }
            });
        ctx.move_to_top(area.response.layer_id);
    }
}

fn local_hms() -> String {
    use windows_sys::Win32::Foundation::SYSTEMTIME;
    use windows_sys::Win32::System::SystemInformation::GetLocalTime;

    let mut st: SYSTEMTIME = unsafe { std::mem::zeroed() };
    unsafe { GetLocalTime(&mut st) };
    format!("{:02}:{:02}:{:02}", st.wHour, st.wMinute, st.wSecond)
}

fn lerp_u8(a: u8, b: u8, t: f32) -> u8 {
    let t = t.clamp(0.0, 1.0);
    (a as f32 + (b as f32 - a as f32) * t).round().clamp(0.0, 255.0) as u8
}

fn blend_color(a: egui::Color32, b: egui::Color32, t: f32) -> egui::Color32 {
    egui::Color32::from_rgba_unmultiplied(
        lerp_u8(a.r(), b.r(), t),
        lerp_u8(a.g(), b.g(), t),
        lerp_u8(a.b(), b.b(), t),
        lerp_u8(a.a(), b.a(), t),
    )
}

pub struct AppWindow(pub fastframe_shell::Held<OpenGhastApp>);

impl eframe::App for AppWindow {
    fn logic(&mut self, ctx: &egui::Context, _frame: &mut eframe::Frame) {
        self.0.waker.attach(ctx);
        if self.0.theme_dirty {
            self.0.apply_appearance(ctx);
        }
        self.0.poll_background(ctx);

        if ctx.input(|i| i.viewport().close_requested()) && !self.0.quit_requested {
            if self.0.cfg.show_tray_icon
                && self.0.cfg.close_to_tray
                && self.0.tray.as_ref().is_some_and(Tray::is_shown)
            {
                self.0.hide_intent = true;
            } else if self.0.cfg.running {
                ctx.send_viewport_cmd(egui::ViewportCommand::CancelClose);
                self.0.confirm_close_running = true;
            }
        }
    }

    fn ui(&mut self, ui: &mut egui::Ui, frame: &mut eframe::Frame) {
        let ctx = ui.ctx().clone();
        let bg = tokens(&ctx).background;

        egui::Panel::top("og_header")
            .frame(egui::Frame::NONE.fill(bg))
            .show(ui, |ui| {
                ui.spacing_mut().item_spacing = egui::Vec2::ZERO;
                self.0.draw_header(ui);
            });

        egui::Panel::bottom("og_footer")
            .frame(egui::Frame::NONE)
            .show(ui, |ui| {
                ui.spacing_mut().item_spacing = egui::Vec2::ZERO;
                self.0.draw_footer(ui);
            });

        egui::CentralPanel::default()
            .frame(egui::Frame::NONE.fill(bg))
            .show(ui, |ui| {
                ui.spacing_mut().item_spacing = egui::vec2(8.0, 8.0);
                // Smooth slide-up + fade-in animation whenever switching between tabs or App Settings.
                let (slide_y, alpha) = if self.0.screenshot_out.is_some() {
                    (0.0_f32, 1.0_f32)
                } else {
                    let elapsed = self.0.tab_anim_start.elapsed().as_secs_f32();
                    let raw = (elapsed / TAB_ANIM_SECS).clamp(0.0, 1.0);
                    if raw < 1.0 {
                        ctx.request_repaint();
                    }
                    let ease = 1.0 - (1.0 - raw).powi(3);
                    ((1.0 - ease) * 24.0, ease.clamp(0.04, 1.0))
                };
                if slide_y > 0.05 {
                    ui.add_space(slide_y);
                }
                ui.multiply_opacity(alpha);

                if self.0.show_preferences {
                    self.0.draw_preferences_page(ui);
                } else {
                    match self.0.tab {
                        0 => self.0.draw_settings_tab(ui),
                        1 => self.0.draw_presets_tab(ui),
                        _ => self.0.draw_advanced_tab(ui),
                    }
                }
            });

        self.0.draw_dialogs(&ctx);

        // Borderless window resize edges & right-click system menu
        fastframe_titlebar::resize(ui);
        fastframe_titlebar::window_menu(frame, &ctx);

        if let Some(out_path) = self.0.screenshot_out.clone() {
            self.0.screenshot_frames += 1;
            if self.0.screenshot_done.load(Ordering::SeqCst) {
                self.0.screenshot_out = None;
                self.0.quit_requested = true;
                ctx.send_viewport_cmd(egui::ViewportCommand::Close);
            } else if !self.0.screenshot_requested && self.0.screenshot_frames >= 5 {
                self.0.screenshot_requested = true;
                let done_flag = Arc::clone(&self.0.screenshot_done);
                let waker = self.0.waker.clone();
                ctx.request_screenshot(move |image| {
                    let [w, h] = image.resolution();
                    let rgba: Vec<u8> = image
                        .pixels()
                        .iter()
                        .flat_map(|c| c.to_srgba_unmultiplied())
                        .collect();
                    let _ = image::save_buffer(
                        &out_path,
                        &rgba,
                        w as u32,
                        h as u32,
                        image::ColorType::Rgba8,
                    );
                    done_flag.store(true, Ordering::SeqCst);
                    waker.wake();
                });
            }
            ctx.request_repaint();
        }

        if self.0.busy {
            ctx.request_repaint_after(std::time::Duration::from_millis(80));
        }
    }
}

impl Resident for OpenGhastApp {
    fn closed(&self) -> Closed {
        if !self.quit_requested && self.hide_intent {
            Closed::Hide
        } else {
            Closed::Quit
        }
    }

    fn window_gone(&mut self) {
        self.waker.detach();
        self.hide_intent = false;
        self.wants_show = false;
        self.logo_tex = None;
        self.theme_dirty = true;
    }

    fn headless_frame(&mut self, ctx: &egui::Context) -> Headless {
        self.poll_background(ctx);
        if self.quit_requested {
            Headless::Quit
        } else if self.wants_show {
            Headless::Show
        } else {
            Headless::Wait
        }
    }

    fn start_hidden(&mut self) -> bool {
        if self.cfg.show_tray_icon && self.tray.as_ref().is_some_and(Tray::is_shown) {
            self.hide_intent = true;
            true
        } else {
            false
        }
    }

    fn shutdown(&mut self) {
        if self.cfg.running && !self.quit_requested {
            let _ = engine::stop_and_restore(&self.state_dir, false);
            self.cfg.running = false;
            self.cfg.last_run_settings = None;
            self.save_cfg();
        }
    }
}
