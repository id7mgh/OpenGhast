use crate::config::{NetworkSettings, parse_openghast_ini};
use serde::{Deserialize, Serialize};
use std::fs;
use std::path::Path;
use std::time::{SystemTime, UNIX_EPOCH};

/// JSON preset entry (`{ id, name, config }`).
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Preset {
    pub id: u64,
    pub name: String,
    pub config: NetworkSettings,
}

pub fn default_presets() -> Vec<Preset> {
    vec![
        Preset {
            id: 1,
            name: "Low Latency".to_owned(),
            config: NetworkSettings {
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
                system_optimizations: false,
            },
        },
        Preset {
            id: 2,
            name: "Balanced".to_owned(),
            config: NetworkSettings {
                smart_packets: true,
                latency: 128,
                responsiveness: 50,
                tuning: "restricted".to_owned(),
                is_connection_stable: true,
                connection_type: "fiber".to_owned(),
                competitive_mode: true,
                mtu: 0,
                packets_delay: 3,
                network_priority: 50,
                congestion_provider: "default".to_owned(),
                ghast_priority_mode: true,
                network_power_saving: true,
                system_optimizations: false,
            },
        },
        Preset {
            id: 3,
            name: "Conservative".to_owned(),
            config: NetworkSettings {
                smart_packets: true,
                latency: 255,
                responsiveness: 1,
                tuning: "highly restricted".to_owned(),
                is_connection_stable: true,
                connection_type: "fiber".to_owned(),
                competitive_mode: true,
                mtu: 0,
                packets_delay: 6,
                network_priority: 10,
                congestion_provider: "cubic".to_owned(),
                ghast_priority_mode: true,
                network_power_saving: true,
                system_optimizations: false,
            },
        },
    ]
}

pub fn load_presets(config_dir: &Path) -> Vec<Preset> {
    let path = config_dir.join("presets.json");
    if let Ok(raw) = fs::read_to_string(&path)
        && let Ok(mut list) = serde_json::from_str::<Vec<Preset>>(&raw)
            && !list.is_empty() {
                for p in &mut list {
                    p.config.normalize();
                }
                return list;
            }
    let defs = default_presets();
    let _ = save_presets(config_dir, &defs);
    defs
}

pub fn save_presets(config_dir: &Path, presets: &[Preset]) -> std::io::Result<()> {
    fs::create_dir_all(config_dir)?;
    let path = config_dir.join("presets.json");
    let tmp = config_dir.join("presets.json.tmp");
    let json = serde_json::to_string_pretty(presets)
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

pub fn new_preset_id() -> u64 {
    use std::sync::atomic::{AtomicU64, Ordering};
    static LAST_ID: AtomicU64 = AtomicU64::new(1000);
    let now = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis() as u64)
        .unwrap_or(1000);
    let mut cur = LAST_ID.load(Ordering::Relaxed);
    loop {
        let next = now.max(cur + 1);
        match LAST_ID.compare_exchange_weak(cur, next, Ordering::SeqCst, Ordering::Relaxed) {
            Ok(_) => return next,
            Err(actual) => cur = actual,
        }
    }
}

/// Imports a JSON array (`[Preset]`), single JSON object (`Preset`),
/// raw `NetworkSettings` JSON, or a legacy OpenGhast `.ini` preset file.
pub fn import_presets_from_file(path: &Path) -> Result<Vec<Preset>, String> {
    let ext = path
        .extension()
        .and_then(|s| s.to_str())
        .unwrap_or("")
        .to_ascii_lowercase();
    if ext == "ini" {
        let mut cfg = parse_openghast_ini(path)?;
        cfg.normalize();
        let name = path
            .file_stem()
            .and_then(|s| s.to_str())
            .unwrap_or("Imported Preset")
            .to_owned();
        return Ok(vec![Preset {
            id: new_preset_id(),
            name,
            config: cfg,
        }]);
    }

    let raw = fs::read_to_string(path).map_err(|e| format!("Cannot read file: {e}"))?;
    let trimmed = raw.trim();

    if let Ok(mut arr) = serde_json::from_str::<Vec<Preset>>(trimmed) {
        if arr.is_empty() {
            return Err("JSON file contains an empty preset list.".to_owned());
        }
        for (i, p) in arr.iter_mut().enumerate() {
            if p.name.trim().is_empty() {
                p.name = format!("Imported {}", i + 1);
            }
            p.id = new_preset_id();
            p.config.normalize();
        }
        return Ok(arr);
    }

    if let Ok(mut single) = serde_json::from_str::<Preset>(trimmed) {
        single.id = new_preset_id();
        if single.name.trim().is_empty() {
            single.name = path
                .file_stem()
                .and_then(|s| s.to_str())
                .unwrap_or("Imported Preset")
                .to_owned();
        }
        single.config.normalize();
        return Ok(vec![single]);
    }

    if let Ok(mut raw_cfg) = serde_json::from_str::<NetworkSettings>(trimmed) {
        raw_cfg.normalize();
        let name = path
            .file_stem()
            .and_then(|s| s.to_str())
            .unwrap_or("Imported Config")
            .to_owned();
        return Ok(vec![Preset {
            id: new_preset_id(),
            name,
            config: raw_cfg,
        }]);
    }

    Err("Unsupported preset format. Select a JSON or OpenGhast INI file.".to_owned())
}

pub fn export_presets_to_file(path: &Path, presets: &[Preset]) -> Result<(), String> {
    let json = serde_json::to_string_pretty(presets)
        .map_err(|e| format!("Failed to serialize presets: {e}"))?;
    fs::write(path, json).map_err(|e| format!("Failed to write file: {e}"))
}
