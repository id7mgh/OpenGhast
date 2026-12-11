use crate::config::{APP_VERSION, AppConfig, NetworkSettings, import_ghast_dpapi_config};
use crate::engine::{self, ApplyOutcome, NicInfo};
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

const LOOK_NAMES: [&str; 4] = ["Fastframe", "Studio", "Shadcn", "Signal"];
const HEADER_HEIGHT: f32 = 52.0;

#[derive(Debug)]
enum WorkerMsg {
    Applied(Result<ApplyOutcome, String>),
    Stopped {
        result: Result<usize, String>,
        quit_after: bool,
    },
    MtuDetected(Option<u32>),
    UpdateChecked(Result<UpdateCheckResult, String>),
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

    // Runtime & worker state
    busy: bool,
    busy_label: String,
    status_notice: Option<(bool, String)>,
    primary_nic: Option<NicInfo>,
    detected_mtu: Option<u32>,
    update_info: Option<UpdateCheckResult>,
    startup_enabled: bool,
    installed_on_pc: bool,

    // Presets UI state
    search_presets: String,
    select_mode: bool,
    selected_presets: BTreeSet<u64>,
    show_create_preset: bool,
    new_preset_name: String,
    rename_preset_id: Option<u64>,
    rename_preset_buf: String,

    // Confirmation modals
    show_first_run_install: bool,
    confirm_adapter_restart: Option<PendingAction>,
    confirm_restore_defaults: bool,
    confirm_uninstall: bool,

    // Theme cache
    themes: Vec<Theme>,
    theme_dirty: bool,
    logo_tex: Option<egui::TextureHandle>,

    // Shell / tray / instance coordination
    tray: Option<Tray>,
    waker: Waker,
    show_flag: Arc<AtomicBool>,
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
    pub fn new(
        config_dir: PathBuf,
        state_dir: PathBuf,
        is_portable: bool,
        waker: Waker,
        show_flag: Arc<AtomicBool>,
        auto_apply: bool,
        is_screenshot_mode: bool,
    ) -> Self {
        let cfg = AppConfig::load_or_create(&config_dir);
        let presets = presets::load_presets(&config_dir);
        let startup_enabled = install::query_launch_at_startup();
        let installed_on_pc = install::is_installed_on_pc() || install::is_running_installed();
        let primary_nic = engine::discover_primary_nic();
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

        let show_first_run_install = !is_screenshot_mode
            && !auto_apply
            && !is_portable
            && !installed_on_pc
            && !cfg.install_prompt_seen;

        Self {
            config_dir,
            state_dir,
            is_portable,
            cfg,
            presets,
            tab: 0,
            show_preferences: false,
            busy: false,
            busy_label: String::new(),
            status_notice: None,
            primary_nic,
            detected_mtu: None,
            update_info: None,
            startup_enabled,
            installed_on_pc,
            search_presets: String::new(),
            select_mode: false,
            selected_presets: BTreeSet::new(),
            show_create_preset: false,
            new_preset_name: String::new(),
            rename_preset_id: None,
            rename_preset_buf: String::new(),
            show_first_run_install,
            confirm_adapter_restart: None,
            confirm_restore_defaults: false,
            confirm_uninstall: false,
            themes,
            theme_dirty: true,
            logo_tex: None,
            tray,
            waker,
            show_flag,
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
            Some("config") | Some("prefs") => self.show_preferences = true,
            _ => self.tab = 0,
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
        self.theme_dirty = false;
    }

    fn save_cfg(&self) {
        let _ = self.cfg.save(&self.config_dir);
    }

    fn save_presets(&self) {
        let _ = presets::save_presets(&self.config_dir, &self.presets);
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
            let mtu = engine::discover_max_path_mtu();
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
            let _ = tx.send(WorkerMsg::UpdateChecked(res));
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
                        self.spawn_stop(false, true);
                    } else {
                        self.quit_requested = true;
                        ctx.send_viewport_cmd(egui::ViewportCommand::Close);
                    }
                }
                _ => {}
            }
        }

        while let Ok(msg) = self.rx.try_recv() {
            self.busy = false;
            self.busy_label.clear();
            match msg {
                WorkerMsg::Applied(Ok(out)) => {
                    self.cfg.running = true;
                    if let Some(mtu) = out.discovered_mtu {
                        self.detected_mtu = Some(mtu);
                    }
                    self.cfg.last_run_settings = Some(self.cfg.settings.clone());
                    self.save_cfg();
                    self.sync_tray_labels();
                    let msg = if !out.notes.is_empty() {
                        format!("Tweaks applied. {}", out.notes.join(" "))
                    } else if out.adapter_restarted {
                        "Tweaks applied. Adapter restarted.".to_owned()
                    } else {
                        "Tweaks applied.".to_owned()
                    };
                    self.status_notice = Some((false, msg));
                }
                WorkerMsg::Applied(Err(err)) => {
                    self.status_notice = Some((true, err));
                }
                WorkerMsg::Stopped { result, quit_after } => {
                    match result {
                        Ok(_) => {
                            self.cfg.running = false;
                            self.cfg.last_run_settings = None;
                            self.save_cfg();
                            self.sync_tray_labels();
                            self.status_notice =
                                Some((false, "Stopped. Tweaks restored.".to_owned()));
                        }
                        Err(err) => {
                            self.status_notice = Some((true, err));
                        }
                    }
                    if quit_after {
                        self.quit_requested = true;
                        ctx.send_viewport_cmd(egui::ViewportCommand::Close);
                    }
                }
                WorkerMsg::MtuDetected(mtu) => {
                    self.detected_mtu = mtu;
                    match mtu {
                        Some(m) => {
                            self.cfg.manual_mtu_value = m;
                            if self.cfg.settings.mtu != 0 {
                                self.cfg.settings.mtu = m;
                            }
                            self.save_cfg();
                            self.status_notice = Some((false, format!("Optimal MTU: {m}")));
                        }
                        None => {
                            self.status_notice =
                                Some((true, "MTU probe failed. Check internet.".to_owned()));
                        }
                    }
                }
                WorkerMsg::UpdateChecked(res) => match res {
                    Ok(info) => {
                        let msg = if info.update_available {
                            format!("Update available: v{}", info.latest_version)
                        } else {
                            format!("Up to date (v{APP_VERSION}).")
                        };
                        self.update_info = Some(info);
                        self.status_notice = Some((false, msg));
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
        let t = tokens(ui.ctx());
        let resp = ui.add(UiIcon::Info.image(t.muted_foreground, 15.0));
        resp.on_hover_text(tip);
    }

    /// Custom borderless window header:
    /// - Left: pixel-glitch G logo + OpenGhast
    /// - True dead-center: Settings | Presets | Advanced
    /// - Right: Gear icon button + native Windows caption buttons (Minimize / Maximize / Close)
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

        // Register window drag & double-click maximize before widgets so clicks on controls win.
        fastframe_titlebar::drag(ui, header_rect);

        let room = fastframe_titlebar::footprint(&ctx, HEADER_HEIGHT);

        // 1. Left brand block
        let left_rect = egui::Rect::from_min_max(
            egui::pos2(header_rect.left() + 14.0 + room.left, header_rect.top()),
            egui::pos2(header_rect.left() + 200.0, header_rect.bottom()),
        );
        ui.scope_builder(
            egui::UiBuilder::new()
                .max_rect(left_rect)
                .layout(egui::Layout::left_to_right(egui::Align::Center)),
            |ui| {
                ui.add(egui::Image::new((tex.id(), egui::vec2(26.0, 26.0))));
                ui.add_space(8.0);
                ui.label(
                    egui::RichText::new("OpenGhast")
                        .font(fastframe_fonts::Weight::SemiBold.font_id(15.0)),
                );
            },
        );

        // 2. True dead-center 3-tab navigation (or "App Settings" title)
        let center_w = 260.0;
        let cx = header_rect.center().x;
        let center_rect = egui::Rect::from_min_max(
            egui::pos2(cx - center_w * 0.5, header_rect.top()),
            egui::pos2(cx + center_w * 0.5, header_rect.bottom()),
        );
        ui.scope_builder(
            egui::UiBuilder::new()
                .max_rect(center_rect)
                .layout(egui::Layout::centered_and_justified(
                    egui::Direction::LeftToRight,
                )),
            |ui| {
                if self.show_preferences {
                    ui.label(
                        egui::RichText::new("App Settings")
                            .font(fastframe_fonts::Weight::SemiBold.font_id(15.0)),
                    );
                } else {
                    ui.horizontal(|ui| {
                        ui.spacing_mut().item_spacing.x = 24.0;
                        for (idx, label) in ["Settings", "Presets", "Advanced"].iter().enumerate() {
                            let active = self.tab == idx;
                            let color = if active {
                                t.foreground
                            } else {
                                t.muted_foreground
                            };
                            let weight = if active {
                                fastframe_fonts::Weight::SemiBold
                            } else {
                                fastframe_fonts::Weight::Medium
                            };
                            let resp = ui.add(
                                egui::Button::new(
                                    egui::RichText::new(*label)
                                        .font(weight.font_id(14.5))
                                        .color(color),
                                )
                                .frame(false)
                                .sense(egui::Sense::click()),
                            );
                            if resp.clicked() {
                                self.tab = idx;
                            }
                            if active {
                                let rect = resp.rect;
                                ui.painter().line_segment(
                                    [
                                        egui::pos2(rect.left(), rect.bottom() + 4.0),
                                        egui::pos2(rect.right(), rect.bottom() + 4.0),
                                    ],
                                    egui::Stroke::new(2.0, t.primary.background),
                                );
                            }
                        }
                    });
                }
            },
        );

        // 3. Right Gear icon button (sits neatly left of Windows Minimize/Maximize/Close)
        let right_edge = header_rect.right() - room.right - 10.0;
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
                        self.show_preferences = false;
                    }
                } else {
                    let gear_btn = Button::icon_only(UiIcon::Settings.image(t.foreground, 18.0))
                        .tooltip("App Settings")
                        .height(32.0);
                    if ui.add(gear_btn).clicked() {
                        self.show_preferences = true;
                    }
                }
            },
        );

        // 4. Native Windows caption buttons (Minimize / Maximize / Close)
        fastframe_titlebar::controls(
            ui,
            &fastframe_titlebar::Style {
                icon: t.foreground,
                button: t.muted,
                header_height: HEADER_HEIGHT,
            },
            &fastframe_titlebar::Labels {
                minimize: "Minimize",
                maximize: "Maximize",
                restore: "Restore",
                close: "Close",
            },
        );
    }

    fn draw_footer(&mut self, ui: &mut egui::Ui) {
        let t = tokens(ui.ctx());
        let frame = egui::Frame::NONE
            .fill(t.muted)
            .inner_margin(egui::Margin::symmetric(18, 12))
            .stroke(egui::Stroke::new(1.0, t.border));

        frame.show(ui, |ui| {
            ui.set_width(ui.available_width());
            ui.horizontal(|ui| {
                if self.busy {
                    ui.add(Tag::info(&self.busy_label));
                } else if self.cfg.running {
                    ui.add(Tag::success("Running"));
                } else {
                    ui.add(Tag::new("Stopped"));
                }

                ui.add_space(10.0);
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
                            self.spawn_stop(true, false);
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
                        "Sends TCP packets immediately without Nagle buffering (TCPNoDelay and TcpAckFrequency).",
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
                        ui.label(
                            egui::RichText::new("Latency")
                                .font(fastframe_fonts::Weight::Medium.font_id(14.0)),
                        );
                        Self::info_icon(
                            ui,
                            "Sets TCP acknowledgment aggressiveness. Lower values acknowledge faster.",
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
                    if ui
                        .add(Slider::new(&mut lat, 1.0..=255.0).step(1.0).length(col_w))
                        .changed()
                    {
                        self.cfg.settings.latency = (lat.round() as u32).clamp(1, 255);
                        changed = true;
                    }
                });

                // Responsiveness
                ui.vertical(|ui| {
                    ui.spacing_mut().item_spacing.y = 6.0;
                    ui.horizontal(|ui| {
                        ui.label(
                            egui::RichText::new("Responsiveness")
                                .font(fastframe_fonts::Weight::Medium.font_id(14.0)),
                        );
                        Self::info_icon(
                            ui,
                            "100% disables QoS rate capping. Values 1 to 99% cap outgoing QoS throughput.",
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
                    if ui
                        .add(Slider::new(&mut resp, 1.0..=100.0).step(1.0).length(col_w))
                        .changed()
                    {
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
                                "Selects TCP window sizing and retransmission profile for your line.",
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
                    Self::info_icon(ui, "Enables ECN, RSC, and 2000ms Initial RTO for stable lines.");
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
                        "Preserves default Windows IP TTL instead of overriding DefaultTTL.",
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
                            if ui.add(Button::new("Import").small()).clicked() {
                                if let Some(path) = rfd::FileDialog::new()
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

                // MTU Size with full-size Auto / Manual segmented selector
                ui.vertical(|ui| {
                    ui.spacing_mut().item_spacing.y = 8.0;
                    ui.horizontal(|ui| {
                        ui.label(
                            egui::RichText::new("MTU Size")
                                .font(fastframe_fonts::Weight::Medium.font_id(14.0)),
                        );
                        Self::info_icon(
                            ui,
                            "Maximum Transmission Unit. Auto probes the largest non-fragmented Path MTU.",
                        );
                        ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                            if ui
                                .add_enabled(!self.busy, Button::new("Detect").small())
                                .clicked()
                            {
                                self.spawn_mtu_detect();
                            }
                            ui.add_space(8.0);
                            let mut is_auto = self.cfg.settings.mtu == 0;
                            let r = ui.add(
                                Picker::new("mtu_mode_pick", &mut is_auto)
                                    .style(&picker_styles::Segmented)
                                    .items([(true, "Auto"), (false, "Manual")]),
                            );
                            if r.changed() {
                                self.cfg.settings.mtu = if is_auto {
                                    0
                                } else {
                                    self.cfg.manual_mtu_value.clamp(576, 1500)
                                };
                                changed = true;
                            }
                        });
                    });

                    if self.cfg.settings.mtu != 0 {
                        ui.horizontal(|ui| {
                            let mut mtu_f = self.cfg.settings.mtu as f32;
                            if ui
                                .add(
                                    Slider::new(&mut mtu_f, 576.0..=1500.0)
                                        .step(2.0)
                                        .length(col_w - 60.0),
                                )
                                .changed()
                            {
                                let v = (mtu_f.round() as u32).clamp(576, 1500);
                                self.cfg.settings.mtu = v;
                                self.cfg.manual_mtu_value = v;
                                changed = true;
                            }
                            ui.label(
                                egui::RichText::new(format!("{}", self.cfg.settings.mtu))
                                    .size(13.5)
                                    .color(t.muted_foreground),
                            );
                        });
                    } else if let Some(d) = self.detected_mtu {
                        ui.label(
                            egui::RichText::new(format!("Detected Path MTU: {d}"))
                                .size(13.5)
                                .color(t.muted_foreground),
                        );
                    }
                });

                // Packets Delay
                ui.vertical(|ui| {
                    ui.spacing_mut().item_spacing.y = 6.0;
                    ui.horizontal(|ui| {
                        ui.label(
                            egui::RichText::new("Packets Delay")
                                .font(fastframe_fonts::Weight::Medium.font_id(14.0)),
                        );
                        Self::info_icon(
                            ui,
                            "TcpDelAckTicks timer value (0 for immediate ACK, up to 6).",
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
                    if ui
                        .add(Slider::new(&mut pd, 0.0..=6.0).step(1.0).length(col_w))
                        .changed()
                    {
                        self.cfg.settings.packets_delay = (pd.round() as u32).clamp(0, 6);
                        changed = true;
                    }
                });

                // Network Priority
                ui.vertical(|ui| {
                    ui.spacing_mut().item_spacing.y = 6.0;
                    ui.horizontal(|ui| {
                        ui.label(
                            egui::RichText::new("Network Priority")
                                .font(fastframe_fonts::Weight::Medium.font_id(14.0)),
                        );
                        Self::info_icon(
                            ui,
                            "Adjusts Windows Multimedia SystemResponsiveness share (0 to 100).",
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
                    if ui
                        .add(Slider::new(&mut np, 0.0..=100.0).step(1.0).length(col_w))
                        .changed()
                    {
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

                // Adapter Power Saving
                ui.horizontal(|ui| {
                    ui.label(
                        egui::RichText::new("Adapter Power Saving")
                            .font(fastframe_fonts::Weight::Medium.font_id(14.0)),
                    );
                    Self::info_icon(
                        ui,
                        "Disable to turn off EEE and Green Ethernet on the primary NIC.",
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
            });

        if changed {
            self.cfg.settings.normalize();
            self.save_cfg();
        }
    }

    /// Clean, spacious 2-column App Settings view opened by the top-right Gear icon.
    fn draw_preferences_page(&mut self, ui: &mut egui::Ui) {
        let t = tokens(ui.ctx());
        let max_w = 740.0_f32.min(ui.available_width() - 32.0);
        let side_pad = ((ui.available_width() - max_w) * 0.5).max(12.0);
        let gap = 16.0;
        let col_w = (max_w - gap) * 0.5;

        ui.add_space(14.0);
        let pad_i8 = side_pad.round().clamp(12.0, 127.0) as i8;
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
                            ui.horizontal(|ui| {
                                ui.label("Launch at Startup");
                                ui.with_layout(
                                    egui::Layout::right_to_left(egui::Align::Center),
                                    |ui| {
                                        if ui
                                            .add(Toggle::without_label(&mut self.startup_enabled))
                                            .changed()
                                        {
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
                                ui.label("Apply on Startup");
                                ui.with_layout(
                                    egui::Layout::right_to_left(egui::Align::Center),
                                    |ui| {
                                        if ui
                                            .add(Toggle::without_label(
                                                &mut self.cfg.apply_on_startup,
                                            ))
                                            .changed()
                                        {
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
                                ui.label("Minimize to Tray on Close");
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
                                ui.label("Import Local Config");
                                ui.with_layout(
                                    egui::Layout::right_to_left(egui::Align::Center),
                                    |ui| {
                                        if ui.add(Button::new("Import").small()).clicked() {
                                            match import_ghast_dpapi_config() {
                                                Ok(imported) => {
                                                    self.cfg.settings = imported;
                                                    if self.cfg.settings.mtu >= 576 {
                                                        self.cfg.manual_mtu_value =
                                                            self.cfg.settings.mtu;
                                                    }
                                                    self.save_cfg();
                                                    self.status_notice = Some((
                                                        false,
                                                        "Imported existing config.".to_owned(),
                                                    ));
                                                }
                                                Err(err) => self.status_notice = Some((true, err)),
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
                                                self.confirm_uninstall = true;
                                            }
                                        } else {
                                            if ui.add(Button::primary("Install").small()).clicked()
                                            {
                                                match install::install_to_pc() {
                                                    Ok(dst) => {
                                                        self.installed_on_pc = true;
                                                        self.cfg.install_prompt_seen = true;
                                                        self.save_cfg();
                                                        self.status_notice = Some((
                                                            false,
                                                            format!(
                                                                "Installed to {}",
                                                                dst.display()
                                                            ),
                                                        ));
                                                    }
                                                    Err(err) => {
                                                        self.status_notice = Some((true, err));
                                                    }
                                                }
                                            }
                                            if !self.is_portable
                                                && ui.add(Button::new("Portable").small()).clicked()
                                            {
                                                match install::enable_portable_here() {
                                                    Ok(_) => {
                                                        self.is_portable = true;
                                                        self.cfg.install_prompt_seen = true;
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
                                        if let Some(info) = &self.update_info {
                                            if info.update_available
                                                && ui
                                                    .add(Button::primary("Open Release").small())
                                                    .clicked()
                                            {
                                                ui.ctx().open_url(egui::OpenUrl::new_tab(
                                                    &info.release_url,
                                                ));
                                            }
                                        }
                                    },
                                );
                            });
                        });
                    });
                });
            });
    }

    fn draw_dialogs(&mut self, ctx: &egui::Context) {
        // First-time Install popup
        let mut choice: Option<&str> = None;
        Dialog::new("first_run_install_dlg")
            .title("Install OpenGhast?")
            .description(
                "Install OpenGhast to your PC with Start Menu shortcuts and an uninstaller, or keep running in portable mode.",
            )
            .footer(|ui| {
                if ui.add(Button::primary("Install")).clicked() {
                    choice = Some("install");
                    ui.close();
                }
                if ui.add(Button::new("Portable")).clicked() {
                    choice = Some("portable");
                    ui.close();
                }
                if ui.add(Button::ghost("Skip")).clicked() {
                    choice = Some("skip");
                    ui.close();
                }
            })
            .show(ctx, &mut self.show_first_run_install, |_| {});
        if let Some(act) = choice {
            self.cfg.install_prompt_seen = true;
            match act {
                "install" => match install::install_to_pc() {
                    Ok(dst) => {
                        self.installed_on_pc = true;
                        self.status_notice =
                            Some((false, format!("Installed to {}", dst.display())));
                    }
                    Err(err) => self.status_notice = Some((true, err)),
                },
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
        } else if !self.show_first_run_install && !self.cfg.install_prompt_seen && !self.installed_on_pc && !self.is_portable && self.screenshot_out.is_none() {
            // Closed via Escape or overlay click
            self.cfg.install_prompt_seen = true;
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
            let name = self.new_preset_name.trim();
            if !name.is_empty() {
                self.presets.push(Preset {
                    id: presets::new_preset_id(),
                    name: name.to_owned(),
                    config: self.cfg.settings.clone(),
                });
                self.save_presets();
                self.status_notice = Some((false, format!("Saved preset '{name}'.")));
            }
        }

        // Network adapter restart confirmation modal
        if let Some(_pending) = self.confirm_adapter_restart {
            let mut open = true;
            let mut confirm = false;
            Dialog::new("nic_restart_dlg")
                .title("Adapter Restart Required")
                .description(
                    "Your network adapter will briefly disconnect (~2s) to apply MTU or power-saving changes.",
                )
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

        // Restore Windows defaults modal
        let mut restore_confirmed = false;
        Dialog::new("restore_defaults_dlg")
            .title("Restore Windows Settings")
            .description(
                "Reverts TCP/IP, QoS, and adapter changes back to your captured Windows baseline.",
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

        // Uninstall modal
        let mut uninstall_confirmed = false;
        Dialog::new("uninstall_dlg")
            .title("Uninstall OpenGhast")
            .description(
                "Restores Windows network settings, removes shortcuts and startup task, and exits.",
            )
            .footer(|ui| {
                if ui.add(Button::destructive("Uninstall")).clicked() {
                    uninstall_confirmed = true;
                    ui.close();
                }
                if ui.add(Button::new("Cancel")).clicked() {
                    ui.close();
                }
            })
            .show(ctx, &mut self.confirm_uninstall, |_| {});
        if uninstall_confirmed {
            let _ = install::uninstall_from_pc(&self.state_dir);
            self.installed_on_pc = false;
            self.quit_requested = true;
            ctx.send_viewport_cmd(egui::ViewportCommand::Close);
        }
    }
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
                self.0.spawn_stop(false, true);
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
