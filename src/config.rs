use serde::{Deserialize, Serialize};
use std::fs;
use std::path::{Path, PathBuf};

pub const APP_VERSION: &str = env!("CARGO_PKG_VERSION");

/// Core network optimization settings (1:1 compatible with Ghast's config & preset JSON schema).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct NetworkSettings {
    #[serde(default = "default_true")]
    pub smart_packets: bool,
    #[serde(default = "default_latency")]
    pub latency: u32,
    #[serde(default = "default_responsiveness")]
    pub responsiveness: u32,
    #[serde(default = "default_tuning")]
    pub tuning: String,
    #[serde(default = "default_true")]
    pub is_connection_stable: bool,
    #[serde(default = "default_conn_type")]
    pub connection_type: String,
    #[serde(default = "default_true")]
    pub competitive_mode: bool,
    /// `0` means Automatic Path MTU Discovery; `576..=1500` means Manual MTU.
    #[serde(default)]
    pub mtu: u32,
    #[serde(default)]
    pub packets_delay: u32,
    #[serde(default)]
    pub network_priority: u32,
    #[serde(default = "default_congestion")]
    pub congestion_provider: String,
    #[serde(default = "default_true")]
    pub ghast_priority_mode: bool,
    #[serde(default = "default_true")]
    pub network_power_saving: bool,
}

fn default_true() -> bool {
    true
}
fn default_latency() -> u32 {
    1
}
fn default_responsiveness() -> u32 {
    100
}
fn default_tuning() -> String {
    "normal".to_owned()
}
fn default_conn_type() -> String {
    "fiber".to_owned()
}
fn default_congestion() -> String {
    "default".to_owned()
}

impl Default for NetworkSettings {
    fn default() -> Self {
        Self {
            smart_packets: true,
            latency: 1,
            responsiveness: 100,
            tuning: "disabled".to_owned(),
            is_connection_stable: true,
            connection_type: "fiber".to_owned(),
            competitive_mode: true,
            mtu: 0,
            packets_delay: 0,
            network_priority: 0,
            congestion_provider: "newreno".to_owned(),
            ghast_priority_mode: true,
            network_power_saving: true,
        }
    }
}

impl NetworkSettings {
    pub fn normalize(&mut self) {
        self.latency = self.latency.clamp(1, 255);
        self.responsiveness = self.responsiveness.clamp(1, 100);
        self.packets_delay = self.packets_delay.clamp(0, 6);
        self.network_priority = self.network_priority.clamp(0, 100);
        if self.mtu != 0 {
            self.mtu = self.mtu.clamp(576, 1500);
        }
        self.tuning = normalize_tuning(&self.tuning).to_owned();
        self.connection_type = normalize_conn_type(&self.connection_type).to_owned();
        self.congestion_provider = normalize_congestion(&self.congestion_provider).to_owned();
    }
}

pub fn normalize_tuning(v: &str) -> &'static str {
    match v.trim().to_ascii_lowercase().replace(' ', "").as_str() {
        "disabled" | "off" => "disabled",
        "highlyrestricted" | "highly_restricted" => "highly restricted",
        "restricted" => "restricted",
        "experimental" => "experimental",
        _ => "normal",
    }
}

pub fn tuning_to_netsh(v: &str) -> &'static str {
    match normalize_tuning(v) {
        "disabled" => "disabled",
        "highly restricted" => "highlyrestricted",
        "restricted" => "restricted",
        "experimental" => "experimental",
        _ => "normal",
    }
}

pub fn normalize_conn_type(v: &str) -> &'static str {
    match v.trim().to_ascii_lowercase().as_str() {
        "adsl" => "adsl",
        "vdsl" => "vdsl",
        _ => "fiber",
    }
}

pub fn normalize_congestion(v: &str) -> &'static str {
    match v.trim().to_ascii_lowercase().as_str() {
        "cubic" => "cubic",
        "newreno" => "newreno",
        "ledbat" => "ledbat",
        "bbr2" => "bbr2",
        "ctcp" => "ctcp",
        _ => "default",
    }
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AppConfig {
    #[serde(default = "default_schema_version")]
    pub schema_version: u32,
    #[serde(default)]
    pub settings: NetworkSettings,
    #[serde(default)]
    pub running: bool,
    #[serde(default)]
    pub last_run_settings: Option<NetworkSettings>,
    #[serde(default = "default_true")]
    pub dark_mode: bool,
    #[serde(default = "default_look")]
    pub look: String,
    #[serde(default)]
    pub theme: Option<String>,
    #[serde(default = "default_true")]
    pub show_tray_icon: bool,
    #[serde(default = "default_true")]
    pub close_to_tray: bool,
    #[serde(default)]
    pub launch_at_startup: bool,
    #[serde(default = "default_true")]
    pub apply_on_startup: bool,
    #[serde(default = "default_manual_mtu")]
    pub manual_mtu_value: u32,
    #[serde(default)]
    pub install_prompt_seen: bool,
    #[serde(default)]
    pub dismissed_install_fingerprint: Option<String>,
    #[serde(default)]
    pub disclaimer_accepted: bool,
}

fn default_schema_version() -> u32 {
    3
}
fn default_look() -> String {
    "default".to_owned()
}
fn default_manual_mtu() -> u32 {
    1500
}

impl Default for AppConfig {
    fn default() -> Self {
        Self {
            schema_version: 3,
            settings: NetworkSettings::default(),
            running: false,
            last_run_settings: None,
            dark_mode: true,
            look: "default".to_owned(),
            theme: None,
            show_tray_icon: true,
            close_to_tray: true,
            launch_at_startup: false,
            apply_on_startup: true,
            manual_mtu_value: 1500,
            install_prompt_seen: false,
            dismissed_install_fingerprint: None,
            disclaimer_accepted: false,
        }
    }
}

impl AppConfig {
    pub fn load_or_create(config_dir: &Path) -> Self {
        let path = config_dir.join("config.json");
        if let Ok(raw) = fs::read_to_string(&path) {
            if let Ok(mut cfg) = serde_json::from_str::<AppConfig>(&raw) {
                cfg.settings.normalize();
                if cfg.settings.mtu >= 576 {
                    cfg.manual_mtu_value = cfg.settings.mtu;
                }
                if cfg.look.eq_ignore_ascii_case("fastframe") {
                    cfg.look = "default".to_owned();
                }
                if cfg.schema_version < 3 {
                    cfg.show_tray_icon = true;
                    cfg.close_to_tray = true;
                    cfg.schema_version = 3;
                    let _ = cfg.save(config_dir);
                }
                return cfg;
            }
        }
        // First run: try migrating legacy OpenGhast config.ini or Ghast DPAPI config seamlessly.
        let mut cfg = Self::default();
        if let Some(legacy_ini) = legacy_openghast_ini_path() {
            if let Ok(imported) = parse_openghast_ini(&legacy_ini) {
                cfg.settings = imported;
            }
        } else if let Ok(imported) = import_ghast_dpapi_config() {
            cfg.settings = imported;
        }
        cfg.settings.normalize();
        if cfg.settings.mtu >= 576 {
            cfg.manual_mtu_value = cfg.settings.mtu;
        }
        let _ = cfg.save(config_dir);
        cfg
    }

    pub fn save(&self, config_dir: &Path) -> std::io::Result<()> {
        fs::create_dir_all(config_dir)?;
        let path = config_dir.join("config.json");
        let tmp = config_dir.join("config.json.tmp");
        let json = serde_json::to_string_pretty(self)
            .map_err(|e| std::io::Error::new(std::io::ErrorKind::InvalidData, e))?;
        fs::write(&tmp, &json)?;
        if fs::rename(&tmp, &path).is_err() {
            let _ = fs::remove_file(&path);
            if fs::rename(&tmp, &path).is_err() {
                fs::write(&path, &json)?;
                let _ = fs::remove_file(&tmp);
            }
        }
        Ok(())
    }

    pub fn is_dirty(&self) -> bool {
        if !self.running {
            return false;
        }
        match &self.last_run_settings {
            Some(last) => last != &self.settings,
            None => false,
        }
    }
}

/// Ghast's on-disk DPAPI config envelope (`%LOCALAPPDATA%\Ghast\config.local.dpapi`).
#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct GhastLocalEnvelope {
    settings: NetworkSettings,
}

/// Reads `%LOCALAPPDATA%\Ghast\config.local.dpapi` natively via Win32 `CryptUnprotectData`.
pub fn import_ghast_dpapi_config() -> Result<NetworkSettings, String> {
    let local_app = std::env::var_os("LOCALAPPDATA")
        .ok_or_else(|| "LOCALAPPDATA not set".to_owned())?;
    let path = PathBuf::from(local_app).join("Ghast").join("config.local.dpapi");
    if !path.is_file() {
        return Err("No Ghast config found on this PC.".to_owned());
    }
    let encrypted = fs::read(&path).map_err(|e| format!("Cannot read Ghast config: {e}"))?;
    let decrypted = dpapi_unprotect_ghast(&encrypted)?;
    let text = String::from_utf8(decrypted)
        .map_err(|e| format!("Invalid UTF-8 in Ghast config: {e}"))?;
    let mut env: GhastLocalEnvelope = serde_json::from_str(&text)
        .map_err(|e| format!("Invalid JSON in Ghast config: {e}"))?;
    env.settings.normalize();
    Ok(env.settings)
}

#[cfg(target_os = "windows")]
fn dpapi_unprotect_ghast(data: &[u8]) -> Result<Vec<u8>, String> {
    use windows_sys::Win32::Foundation::LocalFree;
    use windows_sys::Win32::Security::Cryptography::{
        CRYPT_INTEGER_BLOB, CRYPTPROTECT_UI_FORBIDDEN, CryptUnprotectData,
    };

    // Entropy observed in Ghast.Core.dll's DataProtectionService.
    const ENTROPY: [u8; 8] = [0x12, 0x34, 0x56, 0x78, 0x90, 0xAB, 0xCD, 0xEF];

    let in_blob = CRYPT_INTEGER_BLOB {
        cbData: data.len() as u32,
        pbData: data.as_ptr() as *mut u8,
    };
    let mut entropy_blob = CRYPT_INTEGER_BLOB {
        cbData: ENTROPY.len() as u32,
        pbData: ENTROPY.as_ptr() as *mut u8,
    };
    let mut out_blob = CRYPT_INTEGER_BLOB {
        cbData: 0,
        pbData: std::ptr::null_mut(),
    };

    let ok = unsafe {
        CryptUnprotectData(
            &in_blob,
            std::ptr::null_mut(),
            &mut entropy_blob,
            std::ptr::null_mut(),
            std::ptr::null_mut(),
            CRYPTPROTECT_UI_FORBIDDEN,
            &mut out_blob,
        )
    };
    if ok == 0 || out_blob.pbData.is_null() {
        return Err("Could not decrypt Ghast config (different Windows user or corrupt file).".to_owned());
    }
    let slice = unsafe { std::slice::from_raw_parts(out_blob.pbData, out_blob.cbData as usize) };
    let result = slice.to_vec();
    unsafe {
        LocalFree(out_blob.pbData as _);
    }
    Ok(result)
}

#[cfg(not(target_os = "windows"))]
fn dpapi_unprotect_ghast(_data: &[u8]) -> Result<Vec<u8>, String> {
    Err("DPAPI is Windows-only.".to_owned())
}

pub fn legacy_openghast_ini_path() -> Option<PathBuf> {
    let appdata = std::env::var_os("APPDATA")?;
    let p = PathBuf::from(appdata).join("OpenGhast").join("config.ini");
    p.is_file().then_some(p)
}

/// Parses OpenGhast 1.x `config.ini` or preset `.ini` into `NetworkSettings`.
pub fn parse_openghast_ini(path: &Path) -> Result<NetworkSettings, String> {
    let text = fs::read_to_string(path).map_err(|e| format!("Cannot read INI: {e}"))?;
    let mut s = NetworkSettings::default();
    let mut mtu_auto = true;
    let mut mtu_val = 1500u32;

    for raw_line in text.lines() {
        let line = raw_line.trim();
        if line.is_empty() || line.starts_with('#') || line.starts_with(';') || line.starts_with('[') {
            continue;
        }
        let Some((k, v)) = line.split_once('=') else {
            continue;
        };
        let key = k.trim().to_ascii_uppercase();
        let val = v.trim();
        match key.as_str() {
            "SMART_PACKETS" => s.smart_packets = val == "1" || val.eq_ignore_ascii_case("true"),
            "LATENCY" => {
                if let Ok(n) = val.parse::<u32>() {
                    s.latency = n;
                }
            }
            "RESPONSIVENESS" => {
                if let Ok(n) = val.parse::<u32>() {
                    s.responsiveness = n;
                }
            }
            "TUNING" => s.tuning = val.to_owned(),
            "CONN_TYPE" => s.connection_type = val.to_owned(),
            "STABLE" => s.is_connection_stable = val == "1" || val.eq_ignore_ascii_case("true"),
            "COMPETITIVE" => s.competitive_mode = val == "1" || val.eq_ignore_ascii_case("true"),
            "MTU_AUTO" => mtu_auto = val == "1" || val.eq_ignore_ascii_case("true"),
            "MTU_VAL" => {
                if let Ok(n) = val.parse::<u32>() {
                    mtu_val = n;
                }
            }
            "PACKET_DELAY" => {
                if let Ok(n) = val.parse::<u32>() {
                    s.packets_delay = n;
                }
            }
            "NET_PRIORITY" => {
                if let Ok(n) = val.parse::<u32>() {
                    s.network_priority = n;
                }
            }
            "CONGESTION" => s.congestion_provider = val.to_owned(),
            "GHAST_PRIORITY" => s.ghast_priority_mode = val == "1" || val.eq_ignore_ascii_case("true"),
            "POWER_SAVING" => s.network_power_saving = val == "1" || val.eq_ignore_ascii_case("true"),
            _ => {}
        }
    }
    s.mtu = if mtu_auto { 0 } else { mtu_val.clamp(576, 1500) };
    s.normalize();
    Ok(s)
}
