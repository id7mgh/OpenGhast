use crate::config::{NetworkSettings, normalize_congestion, normalize_conn_type, tuning_to_netsh};
use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;
use std::fs;
use std::os::windows::process::CommandExt;
use std::path::Path;
use std::process::Command;
use winreg::RegKey;
use winreg::enums::*;

const CREATE_NO_WINDOW: u32 = 0x0800_0000;
const NIC_CLASS_SUBKEY: &str =
    r"SYSTEM\CurrentControlSet\Control\Class\{4d36e972-e325-11ce-bfc1-08002be10318}";
const TCPIP_PARAMS_SUBKEY: &str = r"SYSTEM\CurrentControlSet\Services\Tcpip\Parameters";
const TCPIP_IFACES_SUBKEY: &str =
    r"SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces";
const MM_PROFILE_SUBKEY: &str =
    r"SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile";
const PSCHED_SUBKEY: &str = r"SOFTWARE\Policies\Microsoft\Windows\Psched";
const TCPIP_QOS_SUBKEY: &str = r"SYSTEM\CurrentControlSet\Services\Tcpip\QoS";
const QOS_POLICY_ROOT: &str = r"SOFTWARE\Policies\Microsoft\Windows\QoS";
const LANMAN_SERVER_SUBKEY: &str = r"SYSTEM\CurrentControlSet\Services\LanmanServer\Parameters";
const SERVICE_PROVIDER_SUBKEY: &str = r"SYSTEM\CurrentControlSet\Services\Tcpip\ServiceProvider";
const MEMORY_MGMT_SUBKEY: &str =
    r"SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management";
const DATA_COLLECTION_SUBKEY: &str = r"SOFTWARE\Policies\Microsoft\Windows\DataCollection";
const DNSCACHE_PARAMS_SUBKEY: &str = r"SYSTEM\CurrentControlSet\Services\Dnscache\Parameters";
const SERVICES_ROOT_SUBKEY: &str = r"SYSTEM\CurrentControlSet\Services";

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct NicInfo {
    pub guid: String,
    pub friendly_name: String,
    pub description: String,
    pub if_index: u32,
    pub mtu: u32,
    pub link_speed_bps: u64,
    pub is_virtual: bool,
    pub class_subkey: Option<String>,
    pub eee_supported: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub enum RegSnapKind {
    Dword(u32),
    String(String),
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct RegSnapEntry {
    pub subkey: String,
    pub name: String,
    pub existed: bool,
    pub value: Option<RegSnapKind>,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
pub struct NetshSnapshot {
    pub autotuning: Option<String>,
    pub rss: Option<String>,
    pub timestamps: Option<String>,
    pub rsc: Option<String>,
    pub ecn: Option<String>,
    pub nonsack: Option<String>,
    pub dca: Option<String>,
    pub initialrto: Option<String>,
    pub heuristics: Option<String>,
    pub taskoffload: Option<String>,
    pub congestion: BTreeMap<String, String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ProcessPrioritySnap {
    pub pid: u32,
    pub creation_time: u64,
    pub original_class: u32,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ServiceSnapEntry {
    pub name: String,
    pub start_type: u32,
    pub delayed_auto: Option<u32>,
    pub was_running: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct RollbackSnapshot {
    pub schema_version: u32,
    pub nic_guid: Option<String>,
    pub nic_name: Option<String>,
    #[serde(default)]
    pub modified_nic_guids: Vec<String>,
    pub original_mtu: Option<u32>,
    #[serde(default)]
    pub mtu_changed: bool,
    pub registry: Vec<RegSnapEntry>,
    pub netsh: NetshSnapshot,
    pub qos_policies_created: Vec<String>,
    pub adapter_restart_needed: bool,
    #[serde(default)]
    pub bits_host_priority: Option<ProcessPrioritySnap>,
    #[serde(default)]
    pub services: Vec<ServiceSnapEntry>,
}

#[derive(Debug, Clone)]
pub struct ApplyOutcome {
    pub discovered_mtu: Option<u32>,
    #[allow(dead_code)]
    pub adapter_restarted: bool,
    pub notes: Vec<String>,
    pub logs: Vec<String>,
}

#[derive(Debug, Clone)]
pub struct StopOutcome {
    pub restored: usize,
    pub logs: Vec<String>,
}

/// Runs a Windows CLI binary (`netsh.exe`) silently with zero console window or PowerShell spawn.
fn run_hidden(program: &str, args: &[&str]) -> (i32, String) {
    let mut cmd = Command::new(program);
    cmd.args(args).creation_flags(CREATE_NO_WINDOW);
    match cmd.output() {
        Ok(out) => {
            let code = out.status.code().unwrap_or(-1);
            let text = String::from_utf8_lossy(&out.stdout).into_owned();
            (code, text)
        }
        Err(_) => (-1, String::new()),
    }
}

/// Checks if the current process has Administrator elevation (attempting write-access test on HKLM).
pub fn is_elevated() -> bool {
    let hklm = RegKey::predef(HKEY_LOCAL_MACHINE);
    hklm.open_subkey_with_flags(TCPIP_PARAMS_SUBKEY, KEY_READ | KEY_SET_VALUE)
        .is_ok()
}

/// Detects the primary active IPv4 network adapter using native Win32 IP Helper APIs.
pub fn discover_primary_nic() -> Option<NicInfo> {
    use windows_sys::Win32::Foundation::{ERROR_BUFFER_OVERFLOW, ERROR_SUCCESS};
    use windows_sys::Win32::NetworkManagement::IpHelper::{
        GAA_FLAG_INCLUDE_GATEWAYS, GetAdaptersAddresses, GetBestInterface,
        IF_TYPE_SOFTWARE_LOOPBACK, IP_ADAPTER_ADDRESSES_LH,
    };
    use windows_sys::Win32::Networking::WinSock::AF_INET;

    // Ask Windows which interface routes to 1.1.1.1 (0x01010101 in network byte order).
    let mut best_if: u32 = 0;
    let best_ok = unsafe { GetBestInterface(0x0101_0101u32, &mut best_if) } == ERROR_SUCCESS;

    let flags = GAA_FLAG_INCLUDE_GATEWAYS;
    let mut buf_len: u32 = 32 * 1024;
    let mut buf = vec![0u8; buf_len as usize];

    for _ in 0..3 {
        let rc = unsafe {
            GetAdaptersAddresses(
                AF_INET as u32,
                flags,
                std::ptr::null_mut(),
                buf.as_mut_ptr() as *mut IP_ADAPTER_ADDRESSES_LH,
                &mut buf_len,
            )
        };
        if rc == ERROR_BUFFER_OVERFLOW {
            buf.resize(buf_len as usize, 0);
            continue;
        }
        if rc != ERROR_SUCCESS {
            return None;
        }
        break;
    }

    let mut candidates: Vec<(i32, NicInfo)> = Vec::new();
    let mut ptr = buf.as_ptr() as *const IP_ADAPTER_ADDRESSES_LH;

    while !ptr.is_null() {
        let adapter = unsafe { &*ptr };
        ptr = adapter.Next;

        // IfOperStatusUp == 1
        if adapter.OperStatus != 1 || adapter.IfType == IF_TYPE_SOFTWARE_LOOPBACK {
            continue;
        }
        let if_index = unsafe { adapter.Anonymous1.Anonymous.IfIndex };
        let guid = cstr_to_string(adapter.AdapterName);
        let friendly = pwstr_to_string(adapter.FriendlyName);
        let desc = pwstr_to_string(adapter.Description);
        let desc_low = desc.to_ascii_lowercase();
        let friendly_low = friendly.to_ascii_lowercase();

        let is_virtual = [
            "virtual",
            "vmware",
            "vbox",
            "hyper-v",
            "tap-",
            "tun",
            "wintun",
            "wireguard",
            "tailscale",
            "zerotier",
            "loopback",
            "vpn",
            "bluetooth",
            "pseudo",
        ]
        .iter()
        .any(|k| desc_low.contains(k) || friendly_low.contains(k));

        let has_gw = !adapter.FirstGatewayAddress.is_null();
        let mut score = 0i32;
        if best_ok && if_index == best_if {
            score += 100;
        }
        if has_gw {
            score += 40;
        }
        if !is_virtual {
            score += 30;
        }
        if adapter.TransmitLinkSpeed > 0 && adapter.TransmitLinkSpeed < u64::MAX {
            score += 10;
        }

        let (class_subkey, eee_supported) = find_nic_class_subkey(&guid);
        let speed = if adapter.TransmitLinkSpeed > 0 && adapter.TransmitLinkSpeed < u64::MAX {
            adapter.TransmitLinkSpeed
        } else {
            1_000_000_000
        };

        candidates.push((
            score,
            NicInfo {
                guid,
                friendly_name: friendly,
                description: desc,
                if_index,
                mtu: adapter.Mtu,
                link_speed_bps: speed,
                is_virtual,
                class_subkey,
                eee_supported,
            },
        ));
    }

    candidates.sort_by_key(|a| std::cmp::Reverse(a.0));
    candidates.into_iter().next().map(|(_, nic)| nic)
}

fn cstr_to_string(ptr: *const u8) -> String {
    if ptr.is_null() {
        return String::new();
    }
    unsafe { std::ffi::CStr::from_ptr(ptr as *const i8) }
        .to_string_lossy()
        .into_owned()
}

fn pwstr_to_string(ptr: *const u16) -> String {
    if ptr.is_null() {
        return String::new();
    }
    let mut len = 0usize;
    unsafe {
        while *ptr.add(len) != 0 {
            len += 1;
        }
        String::from_utf16_lossy(std::slice::from_raw_parts(ptr, len))
    }
}

fn find_nic_class_subkey(guid: &str) -> (Option<String>, bool) {
    let hklm = RegKey::predef(HKEY_LOCAL_MACHINE);
    let Ok(root) = hklm.open_subkey(NIC_CLASS_SUBKEY) else {
        return (None, false);
    };
    for sub in root.enum_keys().flatten() {
        if sub.len() != 4 || !sub.chars().all(|c| c.is_ascii_digit()) {
            continue;
        }
        let full = format!(r"{NIC_CLASS_SUBKEY}\{sub}");
        let Ok(k) = hklm.open_subkey(&full) else {
            continue;
        };
        let Ok(net_cfg): Result<String, _> = k.get_value("NetCfgInstanceId") else {
            continue;
        };
        if net_cfg.eq_ignore_ascii_case(guid) {
            let eee_ok = k.open_subkey(r"Ndi\Params\*EEE").is_ok();
            return (Some(full), eee_ok);
        }
    }
    (None, false)
}

#[derive(Debug, Clone)]
pub struct MtuProbeOutcome {
    pub mtu: u32,
    pub host: String,
    pub rtt_ms: u32,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum IcmpProbe {
    Ok(u32),
    TooBig,
    Lost,
}

/// Pure Win32 ICMP Path MTU Discovery (`IcmpCreateFile` + `IcmpSendEcho` with DF bit set).
/// Rotates across multiple anycast targets to avoid ICMP rate-limiting, distinguishes
/// `IP_PACKET_TOO_BIG` from transient timeouts, and tests common MTU tiers first.
pub fn discover_max_path_mtu_detailed() -> Option<MtuProbeOutcome> {
    use windows_sys::Win32::Foundation::INVALID_HANDLE_VALUE;
    use windows_sys::Win32::NetworkManagement::IpHelper::{
        ICMP_ECHO_REPLY, IP_OPTION_INFORMATION, IcmpCloseHandle, IcmpCreateFile, IcmpSendEcho,
    };

    const IP_FLAG_DF: u8 = 0x02;
    const IP_SUCCESS: u32 = 0;
    const IP_PACKET_TOO_BIG: u32 = 11009;
    const IP_BUF_TOO_SMALL: u32 = 11001;

    let handle = unsafe { IcmpCreateFile() };
    if handle.is_null() || handle == INVALID_HANDLE_VALUE {
        return None;
    }

    let all_targets: [([u8; 4], &str); 4] = [
        ([1, 1, 1, 1], "1.1.1.1"),
        ([8, 8, 8, 8], "8.8.8.8"),
        ([9, 9, 9, 9], "9.9.9.9"),
        ([208, 67, 222, 222], "208.67.222.222"),
    ];

    let ping_once = |dest: u32, payload_len: usize, df: bool, timeout_ms: u32| -> IcmpProbe {
        let payload = vec![0x61u8; payload_len];
        let mut reply_buf =
            vec![0u8; std::mem::size_of::<ICMP_ECHO_REPLY>() + payload_len + 128];
        let opts = IP_OPTION_INFORMATION {
            Ttl: 64,
            Tos: 0,
            Flags: if df { IP_FLAG_DF } else { 0 },
            OptionsSize: 0,
            OptionsData: std::ptr::null_mut(),
        };
        let n = unsafe {
            IcmpSendEcho(
                handle,
                dest,
                payload.as_ptr() as *const _,
                payload.len() as u16,
                &opts,
                reply_buf.as_mut_ptr() as *mut _,
                reply_buf.len() as u32,
                timeout_ms,
            )
        };
        if n == 0 {
            let err = unsafe { windows_sys::Win32::Foundation::GetLastError() };
            if err == IP_PACKET_TOO_BIG || err == IP_BUF_TOO_SMALL {
                return IcmpProbe::TooBig;
            }
            return IcmpProbe::Lost;
        }
        let reply = unsafe { &*(reply_buf.as_ptr() as *const ICMP_ECHO_REPLY) };
        if reply.Status == IP_SUCCESS {
            IcmpProbe::Ok(reply.RoundTripTime)
        } else if reply.Status == IP_PACKET_TOO_BIG || reply.Status == IP_BUF_TOO_SMALL {
            IcmpProbe::TooBig
        } else {
            IcmpProbe::Lost
        }
    };

    // Collect all reachable targets so probes rotate across hosts without triggering rate limits.
    let mut reachable: Vec<(u32, &str, u32)> = Vec::new();
    for (octets, label) in all_targets {
        let ip = u32::from_ne_bytes(octets);
        if let IcmpProbe::Ok(rtt) = ping_once(ip, 32, false, 650) {
            reachable.push((ip, label, rtt));
        }
    }
    if reachable.is_empty() {
        unsafe { IcmpCloseHandle(handle) };
        return None;
    }
    // Prefer lowest-RTT host first.
    reachable.sort_by_key(|t| t.2);

    let mut rr_idx = 0usize;
    let mut last_host = reachable[0].1;
    let mut last_rtt = reachable[0].2;

    let mut probe_df = |payload_len: usize| -> bool {
        let attempts = reachable.len().clamp(2, 3);
        for attempt in 0..attempts {
            let (ip, label, _) = reachable[rr_idx % reachable.len()];
            rr_idx = rr_idx.wrapping_add(1);
            match ping_once(ip, payload_len, true, 750) {
                IcmpProbe::Ok(rtt) => {
                    last_host = label;
                    last_rtt = rtt;
                    return true;
                }
                IcmpProbe::TooBig => {
                    return false;
                }
                IcmpProbe::Lost => {
                    if attempt + 1 < attempts {
                        std::thread::sleep(std::time::Duration::from_millis(25));
                    }
                }
            }
        }
        false
    };

    // Respect current NIC ceiling if lower than 1500, otherwise probe full 1500 Ethernet MTU.
    let nic_ceiling = discover_primary_nic()
        .map(|n| n.mtu.clamp(576, 1500))
        .unwrap_or(1500);
    let max_payload = (nic_ceiling.saturating_sub(28)) as usize;

    // Fast path 1: Full Ethernet/Fiber MTU (typically 1500 -> 1472 payload).
    if probe_df(max_payload) {
        unsafe { IcmpCloseHandle(handle) };
        return Some(MtuProbeOutcome {
            mtu: nic_ceiling,
            host: last_host.to_owned(),
            rtt_ms: last_rtt,
        });
    }

    // Fast path 2: Narrow binary search bounds via common real-world MTU tiers
    // (1492 PPPoE, 1480 DSL/LTE, 1452, 1420 VPN/WireGuard).
    let tiers: [usize; 4] = [1464, 1452, 1424, 1392];
    let mut low = 548usize;
    let mut high = max_payload.saturating_sub(1);
    let mut best = 548usize;

    for &tier in &tiers {
        if tier >= max_payload {
            continue;
        }
        if probe_df(tier) {
            best = tier;
            low = tier + 1;
            break;
        } else {
            high = tier.saturating_sub(1);
        }
    }

    while low <= high {
        let mid = low + (high - low) / 2;
        if probe_df(mid) {
            best = mid;
            low = mid + 1;
        } else {
            if mid == 0 {
                break;
            }
            high = mid - 1;
        }
    }

    // Confirm final candidate once to rule out transient drops.
    if best > 548 && !probe_df(best) {
        best = best.saturating_sub(8).max(548);
    }

    unsafe { IcmpCloseHandle(handle) };
    Some(MtuProbeOutcome {
        mtu: ((best + 28) as u32).clamp(576, 1500),
        host: last_host.to_owned(),
        rtt_ms: last_rtt,
    })
}

/// Pure Win32 ICMP Path MTU Discovery returning optimal full IPv4 MTU in `576..=1500`.
pub fn discover_max_path_mtu() -> Option<u32> {
    discover_max_path_mtu_detailed().map(|o| o.mtu)
}

/// Checks if applying `settings` will require restarting the primary network adapter.
pub fn will_require_adapter_restart(settings: &NetworkSettings) -> bool {
    let Some(nic) = discover_primary_nic() else {
        return false;
    };
    if nic.is_virtual {
        return false;
    }
    if settings.network_power_saving && nic.class_subkey.is_some() {
        return true;
    }
    if settings.mtu >= 576 && settings.mtu != nic.mtu {
        return true;
    }
    false
}

fn read_reg_snap(subkey: &str, name: &str) -> RegSnapEntry {
    let hklm = RegKey::predef(HKEY_LOCAL_MACHINE);
    let Ok(key) = hklm.open_subkey(subkey) else {
        return RegSnapEntry {
            subkey: subkey.to_owned(),
            name: name.to_owned(),
            existed: false,
            value: None,
        };
    };
    match key.get_raw_value(name) {
        Ok(raw) => {
            let val = match raw.vtype {
                REG_DWORD if raw.bytes.len() >= 4 => Some(RegSnapKind::Dword(u32::from_le_bytes([
                    raw.bytes[0],
                    raw.bytes[1],
                    raw.bytes[2],
                    raw.bytes[3],
                ]))),
                REG_SZ | REG_EXPAND_SZ => key.get_value::<String, _>(name).ok().map(RegSnapKind::String),
                _ => None,
            };
            RegSnapEntry {
                subkey: subkey.to_owned(),
                name: name.to_owned(),
                existed: true,
                value: val,
            }
        }
        Err(_) => RegSnapEntry {
            subkey: subkey.to_owned(),
            name: name.to_owned(),
            existed: false,
            value: None,
        },
    }
}

fn write_reg_dword(subkey: &str, name: &str, val: u32) -> Result<(), String> {
    let hklm = RegKey::predef(HKEY_LOCAL_MACHINE);
    let (key, _) = hklm
        .create_subkey(subkey)
        .map_err(|e| format!("Registry open failed ({subkey}): {e}"))?;
    key.set_value(name, &val)
        .map_err(|e| format!("Registry write failed ({subkey}\\{name}): {e}"))
}

fn write_reg_sz(subkey: &str, name: &str, val: &str) -> Result<(), String> {
    let hklm = RegKey::predef(HKEY_LOCAL_MACHINE);
    let (key, _) = hklm
        .create_subkey(subkey)
        .map_err(|e| format!("Registry open failed ({subkey}): {e}"))?;
    key.set_value(name, &val)
        .map_err(|e| format!("Registry write failed ({subkey}\\{name}): {e}"))
}

fn restore_reg_snap(entry: &RegSnapEntry) {
    let hklm = RegKey::predef(HKEY_LOCAL_MACHINE);
    if !entry.existed {
        if let Ok(key) = hklm.open_subkey_with_flags(&entry.subkey, KEY_SET_VALUE) {
            let _ = key.delete_value(&entry.name);
        }
        return;
    }
    if let Some(val) = &entry.value
        && let Ok((key, _)) = hklm.create_subkey(&entry.subkey) {
            match val {
                RegSnapKind::Dword(d) => {
                    let _ = key.set_value(&entry.name, d);
                }
                RegSnapKind::String(s) => {
                    let _ = key.set_value(&entry.name, s);
                }
            }
        }
}

/// Captures current TCP/IP global & supplemental netsh settings in a locale-tolerant way:
/// matches English labels first, falls back to fixed-position parsing & safe Windows defaults
/// on non-English Windows locales so `restore_netsh` always restores valid settings.
pub fn capture_netsh_snapshot() -> NetshSnapshot {
    let mut snap = NetshSnapshot::default();

    let (_, global_out) = run_hidden("netsh", &["int", "tcp", "show", "global"]);
    let mut kv_values: Vec<String> = Vec::new();
    for line in global_out.lines() {
        let Some((k, v)) = line.split_once(':') else {
            continue;
        };
        let key = k.trim().to_ascii_lowercase();
        let val = v.trim().to_ascii_lowercase();
        kv_values.push(val.clone());
        if key.contains("auto-tuning") || key.contains("autotuning") {
            snap.autotuning = Some(normalize_netsh_token(&val, "normal"));
        } else if key.contains("receive-side scaling") || key == "rss" {
            snap.rss = Some(normalize_enabled_disabled(&val, "enabled"));
        } else if key.contains("timestamps") {
            snap.timestamps = Some(normalize_enabled_disabled(&val, "disabled"));
        } else if key.contains("coalescing") || key == "rsc" {
            snap.rsc = Some(normalize_enabled_disabled(&val, "enabled"));
        } else if key.contains("ecn") {
            snap.ecn = Some(normalize_enabled_disabled(&val, "disabled"));
        } else if key.contains("non sack") {
            snap.nonsack = Some(normalize_enabled_disabled(&val, "disabled"));
        } else if key.contains("direct cache access") || key.contains("(dca)") {
            snap.dca = Some(normalize_enabled_disabled(&val, "disabled"));
        } else if key.contains("initial rto")
            && let Ok(n) = val.parse::<u32>() {
                snap.initialrto = Some(n.to_string());
            }
    }

    // Locale-independent fallback for numeric Initial RTO (typically 1000..=3000 ms) and defaults.
    if snap.initialrto.is_none() {
        if let Some(rto_val) = kv_values
            .iter()
            .filter_map(|v| v.split_whitespace().next()?.parse::<u32>().ok())
            .find(|&n| (300..=10_000).contains(&n))
        {
            snap.initialrto = Some(rto_val.to_string());
        } else {
            snap.initialrto = Some("3000".to_owned());
        }
    }
    if snap.autotuning.is_none() {
        snap.autotuning = Some("normal".to_owned());
    }
    if snap.rss.is_none() {
        snap.rss = Some("enabled".to_owned());
    }
    if snap.rsc.is_none() {
        snap.rsc = Some("enabled".to_owned());
    }
    if snap.timestamps.is_none() {
        snap.timestamps = Some("disabled".to_owned());
    }
    if snap.ecn.is_none() {
        snap.ecn = Some("disabled".to_owned());
    }
    if snap.nonsack.is_none() {
        snap.nonsack = Some("disabled".to_owned());
    }
    if snap.dca.is_none() {
        snap.dca = Some("disabled".to_owned());
    }

    let (_, heur_out) = run_hidden("netsh", &["int", "tcp", "show", "heuristics"]);
    for line in heur_out.lines() {
        if let Some((_, v)) = line.split_once(':') {
            let val = v.trim().to_ascii_lowercase();
            if val.contains("disabled") || val.contains("enabled") {
                snap.heuristics = Some(normalize_enabled_disabled(&val, "enabled"));
                break;
            }
        }
    }
    if snap.heuristics.is_none() {
        snap.heuristics = Some("enabled".to_owned());
    }

    let (_, ip_out) = run_hidden("netsh", &["int", "ip", "show", "global"]);
    for line in ip_out.lines() {
        if let Some((k, v)) = line.split_once(':')
            && k.to_ascii_lowercase().contains("task offload") {
                snap.taskoffload = Some(normalize_enabled_disabled(
                    &v.trim().to_ascii_lowercase(),
                    "enabled",
                ));
                break;
            }
    }
    if snap.taskoffload.is_none() {
        snap.taskoffload = Some("enabled".to_owned());
    }

    // Congestion provider names (cubic, ctcp, newreno, dctcp, ledbat, bbr2, default) are
    // algorithm identifiers that remain untranslated across Windows locales.
    for tpl in ["internet", "datacenter", "compat"] {
        let arg = format!("template={tpl}");
        let (_, supp_out) = run_hidden("netsh", &["int", "tcp", "show", "supplemental", &arg]);
        let mut found = None;
        for line in supp_out.lines() {
            if let Some((_, v)) = line.split_once(':') {
                let tok = v.trim().to_ascii_lowercase();
                if matches!(
                    tok.as_str(),
                    "cubic" | "ctcp" | "newreno" | "ledbat" | "bbr2" | "default" | "none"
                ) {
                    found = Some(normalize_congestion(&tok).to_owned());
                    break;
                }
            }
        }
        snap.congestion
            .insert(tpl.to_owned(), found.unwrap_or_else(|| "default".to_owned()));
    }

    snap
}

fn normalize_enabled_disabled(v: &str, fallback: &str) -> String {
    if v.contains("disabled") || v == "off" || v == "false" {
        "disabled".to_owned()
    } else if v.contains("enabled") || v == "on" || v == "true" {
        "enabled".to_owned()
    } else {
        fallback.to_owned()
    }
}

fn normalize_netsh_token(v: &str, fallback: &str) -> String {
    let clean = v.replace(' ', "");
    match clean.as_str() {
        "disabled" | "highlyrestricted" | "restricted" | "normal" | "experimental" => clean,
        _ => fallback.to_owned(),
    }
}

fn capture_baseline(nic: Option<&NicInfo>) -> RollbackSnapshot {
    let mut reg_entries = Vec::new();

    for name in [
        "Tcp1323Opts",
        "SackOpts",
        "MaxUserPort",
        "TcpTimedWaitDelay",
        "EnablePMTUDiscovery",
        "EnablePMTUBHDetect",
        "EnableICMPRedirect",
        "KeepAliveTime",
        "KeepAliveInterval",
        "DefaultTTL",
        "GlobalMaxTcpWindowSize",
        "TcpWindowSize",
        "TcpMaxConnectRetransmissions",
    ] {
        reg_entries.push(read_reg_snap(TCPIP_PARAMS_SUBKEY, name));
    }

    for name in ["NetworkThrottlingIndex", "SystemResponsiveness"] {
        reg_entries.push(read_reg_snap(MM_PROFILE_SUBKEY, name));
    }
    reg_entries.push(read_reg_snap(PSCHED_SUBKEY, "NonBestEffortLimit"));
    reg_entries.push(read_reg_snap(TCPIP_QOS_SUBKEY, "Do not use NLA"));
    reg_entries.push(read_reg_snap(LANMAN_SERVER_SUBKEY, "Size"));
    for name in ["LocalPriority", "HostsPriority", "DnsPriority", "NetbtPriority"] {
        reg_entries.push(read_reg_snap(SERVICE_PROVIDER_SUBKEY, name));
    }
    for name in ["NegativeCacheTime", "NegativeSOACacheTime", "NetFailureCacheTime"] {
        reg_entries.push(read_reg_snap(DNSCACHE_PARAMS_SUBKEY, name));
    }
    for name in ["DisablePagingExecutive", "LargeSystemCache"] {
        reg_entries.push(read_reg_snap(MEMORY_MGMT_SUBKEY, name));
    }
    for name in ["AllowTelemetry", "DoNotShowFeedbackNotifications"] {
        reg_entries.push(read_reg_snap(DATA_COLLECTION_SUBKEY, name));
    }

    let mut modified_nic_guids = Vec::new();
    if let Some(nic) = nic {
        modified_nic_guids.push(nic.guid.clone());
        let iface_key = format!(r"{TCPIP_IFACES_SUBKEY}\{}", nic.guid);
        for name in ["TcpAckFrequency", "TcpDelAckTicks", "TCPNoDelay", "MTU"] {
            reg_entries.push(read_reg_snap(&iface_key, name));
        }
        if let Some(class_key) = &nic.class_subkey {
            for name in [
                "*EEE",
                "*FlowControl",
                "*GreenEthernet",
                "*PowerSavingMode",
                "*GigabitLite",
                "EnableGreenEthernet",
                "MIMOPowerSaveMode",
                "PowerSavingMode",
            ] {
                reg_entries.push(read_reg_snap(class_key, name));
            }
        }
    }

    RollbackSnapshot {
        schema_version: 4,
        nic_guid: nic.map(|n| n.guid.clone()),
        nic_name: nic.map(|n| n.friendly_name.clone()),
        modified_nic_guids,
        original_mtu: nic.map(|n| n.mtu),
        mtu_changed: false,
        registry: reg_entries,
        netsh: capture_netsh_snapshot(),
        qos_policies_created: Vec::new(),
        adapter_restart_needed: false,
        bits_host_priority: None,
        services: Vec::new(),
    }
}

fn ensure_nic_in_snapshot(snapshot: &mut RollbackSnapshot, nic: &NicInfo) {
    if snapshot
        .modified_nic_guids
        .iter()
        .any(|g| g.eq_ignore_ascii_case(&nic.guid))
    {
        return;
    }
    snapshot.modified_nic_guids.push(nic.guid.clone());
    let iface_key = format!(r"{TCPIP_IFACES_SUBKEY}\{}", nic.guid);
    for name in ["TcpAckFrequency", "TcpDelAckTicks", "TCPNoDelay", "MTU"] {
        snapshot.registry.push(read_reg_snap(&iface_key, name));
    }
    if let Some(class_key) = &nic.class_subkey {
        for name in [
            "*EEE",
            "*FlowControl",
            "*GreenEthernet",
            "*PowerSavingMode",
            "*GigabitLite",
            "EnableGreenEthernet",
            "MIMOPowerSaveMode",
            "PowerSavingMode",
        ] {
            snapshot.registry.push(read_reg_snap(class_key, name));
        }
    }
}

fn snapshot_path(state_dir: &Path) -> std::path::PathBuf {
    state_dir.join("rollback_snapshot.json")
}

/// Applies Windows TCP/IP, NIC, DNS, QoS, and service optimizations in pure Rust.
pub fn apply_optimizations(
    state_dir: &Path,
    settings: &NetworkSettings,
    allow_adapter_restart: bool,
) -> Result<ApplyOutcome, String> {
    if !is_elevated() {
        return Err("Administrator privileges are required to apply network settings.".to_owned());
    }
    fs::create_dir_all(state_dir).map_err(|e| format!("Cannot create state dir: {e}"))?;

    let nic = discover_primary_nic();
    let snap_file = snapshot_path(state_dir);

    // Capture baseline only once before first run so repeated Restarts never overwrite the true Windows original!
    let mut snapshot = if snap_file.is_file() {
        fs::read_to_string(&snap_file)
            .ok()
            .and_then(|s| serde_json::from_str::<RollbackSnapshot>(&s).ok())
            .unwrap_or_else(|| capture_baseline(nic.as_ref()))
    } else {
        let base = capture_baseline(nic.as_ref());
        let json = serde_json::to_string_pretty(&base)
            .map_err(|e| format!("Snapshot serialize error: {e}"))?;
        fs::write(&snap_file, json).map_err(|e| format!("Snapshot write error: {e}"))?;
        base
    };

    let mut applied = 0usize;
    let mut notes = Vec::new();
    let mut logs = Vec::new();
    let mut needs_restart = false;

    logs.push("Starting network optimizations...".to_owned());

    // 1. Netsh TCP Global & Heuristics
    let tuning = tuning_to_netsh(&settings.tuning);
    let ecn = if settings.is_connection_stable { "enabled" } else { "disabled" };

    let tuning_arg = format!("autotuninglevel={tuning}");
    let ecn_arg = format!("ecncapability={ecn}");

    for args in [
        vec!["int", "tcp", "set", "global", &tuning_arg],
        vec!["int", "tcp", "set", "global", &ecn_arg],
        vec!["int", "tcp", "set", "global", "timestamps=disabled"],
        vec!["int", "tcp", "set", "global", "rss=enabled"],
        vec!["int", "tcp", "set", "global", "rsc=enabled"],
        vec!["int", "tcp", "set", "global", "nonsackrttresiliency=disabled"],
        vec!["int", "tcp", "set", "global", "dca=enabled"],
        vec!["int", "tcp", "set", "global", "initialrto=2000"],
        vec!["int", "tcp", "set", "heuristics", "disabled"],
        vec!["int", "ip", "set", "global", "taskoffload=enabled"],
    ] {
        let (rc, _) = run_hidden("netsh", &args);
        if rc == 0 {
            applied += 1;
        }
    }
    logs.push(format!(
        "[OK] TCP Global: autotuning={tuning}, ecn={ecn}, rss=enabled, rsc=enabled, rto=2000"
    ));

    // 2. Congestion Provider (with CUBIC fallback if build rejects CTCP/BBR2)
    let req_cong = normalize_congestion(&settings.congestion_provider);
    let mut internet_ok = true;
    for tpl in ["internet", "datacenter", "compat"] {
        let t_arg = format!("template={tpl}");
        let c_arg = format!("congestionprovider={req_cong}");
        let (rc, _) = run_hidden("netsh", &["int", "tcp", "set", "supplemental", &t_arg, &c_arg]);
        if rc == 0 {
            applied += 1;
        } else if tpl == "internet" && req_cong != "default" {
            internet_ok = false;
        }
    }
    if !internet_ok {
        notes.push(format!(
            "{} is not supported on this Windows build; fell back to CUBIC.",
            req_cong.to_uppercase()
        ));
        logs.push(format!(
            "[WARN] Congestion {req_cong} unsupported -> fell back to cubic"
        ));
        for tpl in ["internet", "datacenter", "compat"] {
            let t_arg = format!("template={tpl}");
            let _ = run_hidden(
                "netsh",
                &["int", "tcp", "set", "supplemental", &t_arg, "congestionprovider=cubic"],
            );
        }
    } else {
        logs.push(format!("[OK] Congestion provider: {req_cong}"));
    }

    // 3. Global TCP/IP Stack, Connection Profile & System Memory/Telemetry Registry
    let conn = normalize_conn_type(&settings.connection_type);
    let (win_size, max_retrans, default_ttl): (u32, u32, u32) = match conn {
        "adsl" => (65535, 3, 64),
        "vdsl" => (131072, 3, 128),
        _ => (262144, 2, 255),
    };
    for (k, v) in [
        ("Tcp1323Opts", 1u32),
        ("SackOpts", 1),
        ("MaxUserPort", 65534),
        ("TcpTimedWaitDelay", 30),
        ("EnablePMTUDiscovery", 1),
        ("EnablePMTUBHDetect", 0),
        ("EnableICMPRedirect", 1),
        ("KeepAliveTime", 300_000),
        ("KeepAliveInterval", 1000),
        ("GlobalMaxTcpWindowSize", win_size),
        ("TcpWindowSize", win_size),
        ("TcpMaxConnectRetransmissions", max_retrans),
        ("DefaultTTL", default_ttl),
    ] {
        write_reg_dword(TCPIP_PARAMS_SUBKEY, k, v)?;
        applied += 1;
    }

    // Network buffer size (LanmanServer) + optional opt-in system/memory/telemetry tweaks
    if write_reg_dword(LANMAN_SERVER_SUBKEY, "Size", 3).is_ok() {
        applied += 1;
    }
    if settings.system_optimizations {
        for (subkey, k, v) in [
            (MEMORY_MGMT_SUBKEY, "DisablePagingExecutive", 1u32),
            (MEMORY_MGMT_SUBKEY, "LargeSystemCache", 0),
            (DATA_COLLECTION_SUBKEY, "AllowTelemetry", 0),
            (DATA_COLLECTION_SUBKEY, "DoNotShowFeedbackNotifications", 1),
        ] {
            if write_reg_dword(subkey, k, v).is_ok() {
                applied += 1;
            }
        }
        logs.push(format!(
            "[OK] TCP/IP & System: profile={conn}, DefaultTTL={default_ttl}, LanmanSize=3, SystemOpt=on"
        ));
    } else {
        logs.push(format!(
            "[OK] TCP/IP: profile={conn}, DefaultTTL={default_ttl}, LanmanSize=3"
        ));
    }

    // 4. Multimedia Network Priority & QoS Policy (pure registry)
    // 0 -> SystemResponsiveness=0 & NetworkThrottlingIndex=0xFFFFFFFF;
    // 1..=100 -> SystemResponsiveness=network_priority & NetworkThrottlingIndex=10.
    let net_prio = settings.network_priority.min(100);
    let throttle_idx: u32 = if net_prio == 0 { 0xFFFF_FFFF } else { 10 };
    write_reg_dword(MM_PROFILE_SUBKEY, "NetworkThrottlingIndex", throttle_idx)?;
    write_reg_dword(MM_PROFILE_SUBKEY, "SystemResponsiveness", net_prio)?;
    write_reg_dword(PSCHED_SUBKEY, "NonBestEffortLimit", 0)?;
    write_reg_sz(TCPIP_QOS_SUBKEY, "Do not use NLA", "1")?;
    applied += 4;
    logs.push(format!(
        "[OK] Network Priority: SystemResponsiveness={net_prio}, ThrottlingIndex=0x{throttle_idx:X}"
    ));

    let created_qos = apply_minecraft_qos_policies(settings);
    snapshot.qos_policies_created = created_qos;
    applied += snapshot.qos_policies_created.len();
    let qos_cap = if settings.responsiveness >= 100 {
        "No Limit".to_owned()
    } else {
        format!("{} Mbps", (settings.responsiveness as u64) * 100)
    };
    logs.push(format!(
        "[OK] QoS DSCP 46 (port 25565): {} policies ({qos_cap})",
        snapshot.qos_policies_created.len()
    ));

    // 5. DNS Resolution Priority, DNS Cache & Flush (always applied) + Packet Optimization (BITS host priority)
    for (subkey, k, v) in [
        (SERVICE_PROVIDER_SUBKEY, "LocalPriority", 4u32),
        (SERVICE_PROVIDER_SUBKEY, "HostsPriority", 5),
        (SERVICE_PROVIDER_SUBKEY, "DnsPriority", 6),
        (SERVICE_PROVIDER_SUBKEY, "NetbtPriority", 7),
        (DNSCACHE_PARAMS_SUBKEY, "NegativeCacheTime", 0),
        (DNSCACHE_PARAMS_SUBKEY, "NegativeSOACacheTime", 0),
        (DNSCACHE_PARAMS_SUBKEY, "NetFailureCacheTime", 0),
    ] {
        if write_reg_dword(subkey, k, v).is_ok() {
            applied += 1;
        }
    }
    let _ = run_hidden("ipconfig", &["/flushdns"]);
    logs.push("[OK] DNS priority, negative cache=0, and DNS cache flushed".to_owned());

    if settings.smart_packets {
        // Capture BITS service startup state before starting/modifying it, even if Low-Latency Mode is off.
        if !snapshot
            .services
            .iter()
            .any(|s| s.name.eq_ignore_ascii_case("BITS"))
            && let Some(bits_svc) = capture_service_snap("BITS") {
                snapshot.services.push(bits_svc);
            }
        let (bits_snap, bits_msg) = boost_bits_service_host_priority();
        if let Some(snap) = bits_snap {
            if snapshot.bits_host_priority.is_none() {
                snapshot.bits_host_priority = Some(snap);
            }
            applied += 1;
        }
        logs.push(bits_msg);
    } else {
        logs.push("[SKIP] BITS priority (Packet Optimization off)".to_owned());
    }

    // 6. Low-Latency Mode compatibility services (captures any services not yet in snapshot)
    if settings.competitive_mode {
        let new_snaps = ensure_compatibility_services(&snapshot.services);
        snapshot.services.extend(new_snaps);
        logs.push("[OK] Low-Latency Mode compatibility services verified".to_owned());
        applied += 1;
    }

    // 7. Per-NIC Interface Tweaks (Latency, Packets Delay, TCPNoDelay, Manual MTU)
    let discovered_mtu = None;
    let manual_mtu = (settings.mtu >= 576).then(|| settings.mtu.clamp(576, 1500));

    if let Some(nic) = &nic {
        ensure_nic_in_snapshot(&mut snapshot, nic);
        let iface_key = format!(r"{TCPIP_IFACES_SUBKEY}\{}", nic.guid);
        let ack_freq = settings.latency.clamp(1, 255);
        write_reg_dword(&iface_key, "TcpAckFrequency", ack_freq)?;
        write_reg_dword(&iface_key, "TcpDelAckTicks", settings.packets_delay.min(6))?;
        write_reg_dword(&iface_key, "TCPNoDelay", 1)?;
        applied += 3;
        logs.push(format!(
            "[OK] NIC {}: TcpAckFrequency={ack_freq}, TcpDelAckTicks={}, TCPNoDelay=1",
            nic.friendly_name,
            settings.packets_delay.min(6)
        ));

        if let Some(mtu) = manual_mtu {
            if mtu != nic.mtu {
                write_reg_dword(&iface_key, "MTU", mtu)?;
                let mtu_arg = format!("mtu={mtu}");
                let _ = run_hidden(
                    "netsh",
                    &[
                        "int",
                        "ipv4",
                        "set",
                        "subinterface",
                        &nic.friendly_name,
                        &mtu_arg,
                        "store=persistent",
                    ],
                );
                snapshot.mtu_changed = true;
                needs_restart = true;
                applied += 1;
                logs.push(format!("[OK] Manual MTU set to {mtu}"));
            }
        } else {
            logs.push("[OK] MTU: Automatic".to_owned());
        }

        // 8. NIC Power Saving (*EEE / *FlowControl / GreenEthernet) disabled when enabled in UI
        if settings.network_power_saving {
            let mut pwr_keys = Vec::new();
            if let Some(class_key) = &nic.class_subkey {
                if nic.eee_supported && write_reg_sz(class_key, "*EEE", "0").is_ok() {
                    needs_restart = true;
                    applied += 1;
                    pwr_keys.push("*EEE");
                }
                for key_name in [
                    "*FlowControl",
                    "*GreenEthernet",
                    "*PowerSavingMode",
                    "*GigabitLite",
                    "EnableGreenEthernet",
                    "MIMOPowerSaveMode",
                    "PowerSavingMode",
                ] {
                    let cur = read_reg_snap(class_key, key_name);
                    if cur.existed {
                        let ok = match cur.value {
                            Some(RegSnapKind::Dword(_)) => {
                                write_reg_dword(class_key, key_name, 0).is_ok()
                            }
                            _ => write_reg_sz(class_key, key_name, "0").is_ok(),
                        };
                        if ok {
                            needs_restart = true;
                            applied += 1;
                            pwr_keys.push(key_name);
                        }
                    }
                }
            }
            if !pwr_keys.is_empty() {
                logs.push(format!(
                    "[OK] Network Power Saving disabled: {}",
                    pwr_keys.join(", ")
                ));
            }
        }
    }

    // 9. Priority Mode (native Win32 process priority for running Minecraft)
    if settings.ghast_priority_mode {
        set_minecraft_process_priority(true);
        logs.push("[OK] Game process priority boost applied".to_owned());
        applied += 1;
    }

    snapshot.adapter_restart_needed = needs_restart;
    if let Ok(json) = serde_json::to_string_pretty(&snapshot) {
        let _ = fs::write(&snap_file, json);
    }

    let mut adapter_restarted = false;
    if needs_restart && allow_adapter_restart
        && let Some(nic) = &nic
            && !nic.is_virtual && restart_adapter_native(&nic.friendly_name) {
                adapter_restarted = true;
                logs.push(format!("[OK] Reconnected {} to apply changes", nic.friendly_name));
            }

    logs.push(format!("[DONE] Applied {applied} network tweaks."));
    Ok(ApplyOutcome {
        discovered_mtu,
        adapter_restarted,
        notes,
        logs,
    })
}

/// Restores every captured baseline value cleanly and removes QoS policies & process boosts.
pub fn stop_and_restore(state_dir: &Path, allow_adapter_restart: bool) -> Result<StopOutcome, String> {
    if !is_elevated() {
        return Err("Administrator privileges are required to restore settings.".to_owned());
    }
    let snap_file = snapshot_path(state_dir);
    let mut restored = 0usize;
    let mut logs = Vec::new();
    logs.push("Restoring original Windows network settings...".to_owned());

    let mut nic_to_restart: Option<String> = None;

    let mut snapshot_restored = false;
    if snap_file.is_file() {
        match fs::read_to_string(&snap_file)
            .ok()
            .and_then(|raw| serde_json::from_str::<RollbackSnapshot>(&raw).ok())
        {
            Some(snap) => {
                for entry in &snap.registry {
                    restore_reg_snap(entry);
                    restored += 1;
                }
                logs.push(format!("[OK] Restored {} registry entries", snap.registry.len()));
                restore_netsh(&snap.netsh);
                logs.push("[OK] Restored netsh TCP/IP and congestion settings".to_owned());
                restored += 8;

                if let Some(bits_snap) = &snap.bits_host_priority {
                    restore_process_priority_snap(bits_snap);
                    logs.push(format!(
                        "[OK] Restored BITS host priority (PID {})",
                        bits_snap.pid
                    ));
                    restored += 1;
                }
                if !snap.services.is_empty() {
                    restore_captured_services(&snap.services);
                    logs.push(format!(
                        "[OK] Restored {} Windows service states",
                        snap.services.len()
                    ));
                    restored += snap.services.len();
                }

                if let (Some(name), Some(orig_mtu)) = (&snap.nic_name, snap.original_mtu) {
                    if snap.mtu_changed && orig_mtu >= 576 {
                        let mtu_arg = format!("mtu={orig_mtu}");
                        let _ = run_hidden(
                            "netsh",
                            &[
                                "int",
                                "ipv4",
                                "set",
                                "subinterface",
                                name,
                                &mtu_arg,
                                "store=persistent",
                            ],
                        );
                        logs.push(format!("[OK] Restored MTU to {orig_mtu}"));
                    }
                    if snap.adapter_restart_needed {
                        nic_to_restart = Some(name.clone());
                    }
                }
                snapshot_restored = true;
                // Only remove the snapshot file after parsing and restoring succeeded.
                let _ = fs::remove_file(&snap_file);
            }
            None => {
                logs.push(
                    "[WARN] Rollback snapshot unreadable; applying Windows default fallback."
                        .to_owned(),
                );
            }
        }
    }

    if !snapshot_restored {
        // Fallback: restore clean Windows TCP/IP, multimedia, DNS, and primary NIC defaults.
        restore_windows_defaults_netsh();
        let _ = write_reg_dword(MM_PROFILE_SUBKEY, "NetworkThrottlingIndex", 10);
        let _ = write_reg_dword(MM_PROFILE_SUBKEY, "SystemResponsiveness", 20);
        let hklm = RegKey::predef(HKEY_LOCAL_MACHINE);
        if let Ok(k) = hklm.open_subkey_with_flags(TCPIP_PARAMS_SUBKEY, KEY_SET_VALUE) {
            for name in [
                "Tcp1323Opts",
                "SackOpts",
                "MaxUserPort",
                "TcpTimedWaitDelay",
                "EnablePMTUBHDetect",
                "EnableICMPRedirect",
                "KeepAliveTime",
                "KeepAliveInterval",
                "DefaultTTL",
                "GlobalMaxTcpWindowSize",
                "TcpWindowSize",
                "TcpMaxConnectRetransmissions",
            ] {
                let _ = k.delete_value(name);
            }
        }
        if let Ok(k) = hklm.open_subkey_with_flags(PSCHED_SUBKEY, KEY_SET_VALUE) {
            let _ = k.delete_value("NonBestEffortLimit");
        }
        if let Ok(k) = hklm.open_subkey_with_flags(DNSCACHE_PARAMS_SUBKEY, KEY_SET_VALUE) {
            for name in ["NegativeCacheTime", "NegativeSOACacheTime", "NetFailureCacheTime"] {
                let _ = k.delete_value(name);
            }
        }
        if let Some(nic) = discover_primary_nic() {
            let iface_key = format!(r"{TCPIP_IFACES_SUBKEY}\{}", nic.guid);
            if let Ok(k) = hklm.open_subkey_with_flags(&iface_key, KEY_SET_VALUE) {
                for name in ["TcpAckFrequency", "TcpDelAckTicks", "TCPNoDelay"] {
                    let _ = k.delete_value(name);
                }
            }
        }
        logs.push("[OK] Restored default Windows TCP/IP, multimedia, and NIC settings".to_owned());
        restored += 14;
    }

    remove_minecraft_qos_policies();
    set_minecraft_process_priority(false);
    let _ = run_hidden("ipconfig", &["/flushdns"]);
    logs.push("[OK] Removed QoS policies, reset process priority, flushed DNS".to_owned());
    restored += 2;

    if allow_adapter_restart
        && let Some(name) = nic_to_restart
            && restart_adapter_native(&name) {
                logs.push(format!("[OK] Reconnected {name} to finalize restore"));
            }

    logs.push("[DONE] Network tweaks stopped and restored.".to_owned());
    Ok(StopOutcome { restored, logs })
}

fn restore_netsh(ns: &NetshSnapshot) {
    if let Some(v) = &ns.autotuning {
        let a = format!("autotuninglevel={v}");
        let _ = run_hidden("netsh", &["int", "tcp", "set", "global", &a]);
    }
    if let Some(v) = &ns.ecn {
        let a = format!("ecncapability={v}");
        let _ = run_hidden("netsh", &["int", "tcp", "set", "global", &a]);
    }
    if let Some(v) = &ns.timestamps {
        let a = format!("timestamps={v}");
        let _ = run_hidden("netsh", &["int", "tcp", "set", "global", &a]);
    }
    if let Some(v) = &ns.rss {
        let a = format!("rss={v}");
        let _ = run_hidden("netsh", &["int", "tcp", "set", "global", &a]);
    }
    if let Some(v) = &ns.rsc {
        let a = format!("rsc={v}");
        let _ = run_hidden("netsh", &["int", "tcp", "set", "global", &a]);
    }
    if let Some(v) = &ns.nonsack {
        let a = format!("nonsackrttresiliency={v}");
        let _ = run_hidden("netsh", &["int", "tcp", "set", "global", &a]);
    }
    if let Some(v) = &ns.dca {
        let a = format!("dca={v}");
        let _ = run_hidden("netsh", &["int", "tcp", "set", "global", &a]);
    }
    if let Some(v) = &ns.initialrto {
        let a = format!("initialrto={v}");
        let _ = run_hidden("netsh", &["int", "tcp", "set", "global", &a]);
    }
    if let Some(v) = &ns.heuristics {
        let _ = run_hidden("netsh", &["int", "tcp", "set", "heuristics", v]);
    }
    if let Some(v) = &ns.taskoffload {
        let a = format!("taskoffload={v}");
        let _ = run_hidden("netsh", &["int", "ip", "set", "global", &a]);
    }
    for (tpl, prov) in &ns.congestion {
        let t = format!("template={tpl}");
        let c = format!("congestionprovider={prov}");
        let _ = run_hidden("netsh", &["int", "tcp", "set", "supplemental", &t, &c]);
    }
}

fn restore_windows_defaults_netsh() {
    for args in [
        vec!["int", "tcp", "set", "global", "autotuninglevel=normal"],
        vec!["int", "tcp", "set", "global", "ecncapability=disabled"],
        vec!["int", "tcp", "set", "global", "timestamps=disabled"],
        vec!["int", "tcp", "set", "global", "rss=enabled"],
        vec!["int", "tcp", "set", "global", "rsc=enabled"],
        vec!["int", "tcp", "set", "global", "nonsackrttresiliency=disabled"],
        vec!["int", "tcp", "set", "global", "initialrto=3000"],
        vec!["int", "tcp", "set", "heuristics", "enabled"],
        vec!["int", "ip", "set", "global", "taskoffload=enabled"],
        vec!["int", "tcp", "set", "supplemental", "template=internet", "congestionprovider=default"],
        vec!["int", "tcp", "set", "supplemental", "template=datacenter", "congestionprovider=default"],
        vec!["int", "tcp", "set", "supplemental", "template=compat", "congestionprovider=default"],
    ] {
        let _ = run_hidden("netsh", &args);
    }
}

fn apply_minecraft_qos_policies(settings: &NetworkSettings) -> Vec<String> {
    remove_minecraft_qos_policies();
    // At 100 (No Limit): apply DSCP 63 priority with no throttle (-1).
    // Below 100: apply DSCP 63 + throttle (responsiveness * 100,000,000 bits/sec = responsiveness * 12,500,000 bytes/sec).
    let resp = settings.responsiveness.clamp(1, 100);
    let throttle_bytes_per_sec = if resp >= 100 {
        "-1".to_owned()
    } else {
        ((resp as u64) * 12_500_000).to_string()
    };

    let policies = [
        ("OpenGhast-Minecraft-Java", "javaw.exe"),
        ("OpenGhast-Minecraft", "minecraft.exe"),
        ("OpenGhast-Minecraft-Port", "*"),
    ];
    let mut created = Vec::new();
    let hklm = RegKey::predef(HKEY_LOCAL_MACHINE);
    for (name, app_exe) in policies {
        let sub = format!(r"{QOS_POLICY_ROOT}\{name}");
        if let Ok((key, _)) = hklm.create_subkey(&sub) {
            let _ = key.set_value("Version", &"1.0");
            let _ = key.set_value("Application Name", &app_exe);
            let _ = key.set_value("Protocol", &"*");
            let _ = key.set_value("Local Port", &"*");
            let _ = key.set_value("Local IP", &"*");
            let _ = key.set_value("Local IP Prefix Length", &"*");
            let _ = key.set_value("Remote Port", &"25565");
            let _ = key.set_value("Remote IP", &"*");
            let _ = key.set_value("Remote IP Prefix Length", &"*");
            let _ = key.set_value("DSCP Value", &"46");
            let _ = key.set_value("Throttle Rate", &throttle_bytes_per_sec);
            created.push(name.to_owned());
        }
    }
    created
}

fn remove_minecraft_qos_policies() {
    let hklm = RegKey::predef(HKEY_LOCAL_MACHINE);
    for name in [
        "OpenGhast-Minecraft-Java",
        "OpenGhast-Minecraft",
        "OpenGhast-Minecraft-Port",
        "MinecraftQoS-Java",
        "MinecraftQoS-Bedrock",
    ] {
        let sub = format!(r"{QOS_POLICY_ROOT}\{name}");
        let _ = hklm.delete_subkey_all(&sub);
    }
}

fn set_minecraft_process_priority(boost: bool) {
    use windows_sys::Win32::Foundation::{CloseHandle, INVALID_HANDLE_VALUE};
    use windows_sys::Win32::System::Diagnostics::ToolHelp::{
        CreateToolhelp32Snapshot, PROCESSENTRY32W, Process32FirstW, Process32NextW,
        TH32CS_SNAPPROCESS,
    };
    use windows_sys::Win32::System::Threading::{
        HIGH_PRIORITY_CLASS, NORMAL_PRIORITY_CLASS, OpenProcess, PROCESS_SET_INFORMATION,
        SetPriorityClass,
    };

    let targets = ["javaw.exe", "java.exe", "minecraft.exe", "minecraft.windows.exe"];
    let snap = unsafe { CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0) };
    if snap.is_null() || snap == INVALID_HANDLE_VALUE {
        return;
    }

    let mut entry: PROCESSENTRY32W = unsafe { std::mem::zeroed() };
    entry.dwSize = std::mem::size_of::<PROCESSENTRY32W>() as u32;
    let mut ok = unsafe { Process32FirstW(snap, &mut entry) } != 0;
    while ok {
        let len = entry
            .szExeFile
            .iter()
            .position(|&c| c == 0)
            .unwrap_or(entry.szExeFile.len());
        let name = String::from_utf16_lossy(&entry.szExeFile[..len]).to_ascii_lowercase();
        if targets.iter().any(|&t| t == name) {
            let hproc = unsafe { OpenProcess(PROCESS_SET_INFORMATION, 0, entry.th32ProcessID) };
            if !hproc.is_null() {
                let class = if boost {
                    HIGH_PRIORITY_CLASS
                } else {
                    NORMAL_PRIORITY_CLASS
                };
                unsafe {
                    SetPriorityClass(hproc, class);
                    CloseHandle(hproc);
                }
            }
        }
        ok = unsafe { Process32NextW(snap, &mut entry) } != 0;
    }
    unsafe { CloseHandle(snap) };
}

fn restart_adapter_native(friendly_name: &str) -> bool {
    let name_arg = format!("name={friendly_name}");
    let (rc1, _) = run_hidden(
        "netsh",
        &["interface", "set", "interface", &name_arg, "admin=disable"],
    );
    if rc1 != 0 {
        return false;
    }
    std::thread::sleep(std::time::Duration::from_millis(700));
    let (rc2, _) = run_hidden(
        "netsh",
        &["interface", "set", "interface", &name_arg, "admin=enable"],
    );
    std::thread::sleep(std::time::Duration::from_millis(900));
    rc2 == 0
}

fn wide_null(s: &str) -> Vec<u16> {
    s.encode_utf16().chain(std::iter::once(0)).collect()
}

fn query_service_pid_and_running(service_name: &str) -> Option<(u32, bool)> {
    use windows_sys::Win32::System::Services::{
        CloseServiceHandle, OpenSCManagerW, OpenServiceW, QueryServiceStatusEx, SC_MANAGER_CONNECT,
        SC_STATUS_PROCESS_INFO, SERVICE_QUERY_STATUS, SERVICE_RUNNING, SERVICE_STATUS_PROCESS,
    };

    let scm = unsafe { OpenSCManagerW(std::ptr::null(), std::ptr::null(), SC_MANAGER_CONNECT) };
    if scm.is_null() {
        return None;
    }
    let wide = wide_null(service_name);
    let svc = unsafe { OpenServiceW(scm, wide.as_ptr(), SERVICE_QUERY_STATUS) };
    if svc.is_null() {
        unsafe { CloseServiceHandle(scm) };
        return None;
    }
    let mut ssp: SERVICE_STATUS_PROCESS = unsafe { std::mem::zeroed() };
    let mut needed: u32 = 0;
    let ok = unsafe {
        QueryServiceStatusEx(
            svc,
            SC_STATUS_PROCESS_INFO,
            (&mut ssp as *mut SERVICE_STATUS_PROCESS) as *mut u8,
            std::mem::size_of::<SERVICE_STATUS_PROCESS>() as u32,
            &mut needed,
        )
    };
    unsafe {
        CloseServiceHandle(svc);
        CloseServiceHandle(scm);
    }
    if ok == 0 {
        return None;
    }
    Some((ssp.dwProcessId, ssp.dwCurrentState == SERVICE_RUNNING))
}

fn get_process_creation_time(hproc: windows_sys::Win32::Foundation::HANDLE) -> Option<u64> {
    use windows_sys::Win32::Foundation::FILETIME;
    use windows_sys::Win32::System::Threading::GetProcessTimes;

    let mut creation = FILETIME {
        dwLowDateTime: 0,
        dwHighDateTime: 0,
    };
    let mut exit_t = creation;
    let mut kernel_t = creation;
    let mut user_t = creation;
    let ok = unsafe { GetProcessTimes(hproc, &mut creation, &mut exit_t, &mut kernel_t, &mut user_t) };
    if ok == 0 {
        return None;
    }
    Some(((creation.dwHighDateTime as u64) << 32) | (creation.dwLowDateTime as u64))
}

fn priority_class_name(cls: u32) -> &'static str {
    match cls {
        0x0000_0040 => "Idle",
        0x0000_4000 => "BelowNormal",
        0x0000_0020 => "Normal",
        0x0000_8000 => "AboveNormal",
        0x0000_0080 => "High",
        0x0000_0100 => "Realtime",
        _ => "Unknown",
    }
}

/// Ensures `BITS` is running (polling up to 2.5s if stopped/disabled) and boosts its
/// service-host (`svchost.exe`) priority to `High`, returning the rollback snapshot and a log line.
fn boost_bits_service_host_priority() -> (Option<ProcessPrioritySnap>, String) {
    use windows_sys::Win32::Foundation::CloseHandle;
    use windows_sys::Win32::System::Threading::{
        GetPriorityClass, HIGH_PRIORITY_CLASS, OpenProcess, PROCESS_QUERY_LIMITED_INFORMATION,
        PROCESS_SET_INFORMATION, SetPriorityClass,
    };

    let Some((mut pid, running)) = query_service_pid_and_running("BITS") else {
        return (None, "[WARN] BITS service not found".to_owned());
    };
    if !running || pid == 0 {
        // If BITS is Disabled (Start=4), switch to demand so it can start cleanly.
        if let Some(snap) = capture_service_snap("BITS")
            && snap.start_type == 4 {
                let _ = run_hidden("sc.exe", &["config", "BITS", "start=", "demand"]);
            }
        let _ = run_hidden("sc.exe", &["start", "BITS"]);
        let mut started = false;
        for _ in 0..16 {
            std::thread::sleep(std::time::Duration::from_millis(150));
            if let Some((new_pid, now_running)) = query_service_pid_and_running("BITS")
                && now_running && new_pid != 0 {
                    pid = new_pid;
                    started = true;
                    break;
                }
        }
        if !started {
            return (
                None,
                "[WARN] BITS service did not start within timeout".to_owned(),
            );
        }
    }

    let hproc = unsafe {
        OpenProcess(
            PROCESS_QUERY_LIMITED_INFORMATION | PROCESS_SET_INFORMATION,
            0,
            pid,
        )
    };
    if hproc.is_null() {
        return (
            None,
            format!("[WARN] BITS host (PID {pid}): cannot open process"),
        );
    }
    let creation_time = get_process_creation_time(hproc).unwrap_or(0);
    let original_class = unsafe { GetPriorityClass(hproc) };
    let ok = unsafe { SetPriorityClass(hproc, HIGH_PRIORITY_CLASS) } != 0;
    let verified = unsafe { GetPriorityClass(hproc) };
    unsafe { CloseHandle(hproc) };

    if ok && original_class != 0 {
        let msg = format!(
            "[OK] BITS host priority (PID {pid}): {} -> {}",
            priority_class_name(original_class),
            priority_class_name(verified)
        );
        (
            Some(ProcessPrioritySnap {
                pid,
                creation_time,
                original_class,
            }),
            msg,
        )
    } else {
        (
            None,
            format!("[WARN] BITS host (PID {pid}): SetPriorityClass failed"),
        )
    }
}

fn restore_process_priority_snap(snap: &ProcessPrioritySnap) {
    use windows_sys::Win32::Foundation::CloseHandle;
    use windows_sys::Win32::System::Threading::{
        OpenProcess, PROCESS_QUERY_LIMITED_INFORMATION, PROCESS_SET_INFORMATION, SetPriorityClass,
    };

    if snap.pid == 0 || snap.original_class == 0 {
        return;
    }
    let hproc = unsafe {
        OpenProcess(
            PROCESS_QUERY_LIMITED_INFORMATION | PROCESS_SET_INFORMATION,
            0,
            snap.pid,
        )
    };
    if hproc.is_null() {
        return;
    }
    let same_proc = snap.creation_time == 0
        || get_process_creation_time(hproc).is_some_and(|ct| ct == snap.creation_time);
    if same_proc {
        unsafe {
            SetPriorityClass(hproc, snap.original_class);
        }
    }
    unsafe { CloseHandle(hproc) };
}

fn capture_service_snap(name: &str) -> Option<ServiceSnapEntry> {
    let hklm = RegKey::predef(HKEY_LOCAL_MACHINE);
    let sub = format!(r"{SERVICES_ROOT_SUBKEY}\{name}");
    let key = hklm.open_subkey(&sub).ok()?;
    let start_type: u32 = key.get_value("Start").ok()?;
    let delayed_auto: Option<u32> = key.get_value("DelayedAutostart").ok();
    let was_running = query_service_pid_and_running(name)
        .map(|(_, r)| r)
        .unwrap_or(false);
    Some(ServiceSnapEntry {
        name: name.to_owned(),
        start_type,
        delayed_auto,
        was_running,
    })
}

/// Ensures selected Windows compatibility services stay enabled while Low-Latency Mode is active,
/// capturing original StartType & State for exact Stop restore.
fn ensure_compatibility_services(existing: &[ServiceSnapEntry]) -> Vec<ServiceSnapEntry> {
    let targets: [(&str, &str, bool); 8] = [
        ("DiagTrack", "auto", true),
        ("SysMain", "auto", true),
        ("DPS", "auto", true),
        ("DusmSvc", "auto", true),
        ("WSearch", "delayed-auto", false),
        ("PcaSvc", "delayed-auto", true),
        ("Appinfo", "demand", false),
        ("BITS", "delayed-auto", true),
    ];

    let mut captured = Vec::new();
    for (svc, desired_start, should_start) in targets {
        let already_captured = existing
            .iter()
            .any(|e| e.name.eq_ignore_ascii_case(svc));
        if !already_captured
            && let Some(snap) = capture_service_snap(svc) {
                captured.push(snap);
            }
        let _ = run_hidden("sc.exe", &["config", svc, "start=", desired_start]);
        if should_start
            && !query_service_pid_and_running(svc).is_some_and(|(_, r)| r) {
                let _ = run_hidden("sc.exe", &["start", svc]);
            }
    }
    captured
}

fn restore_captured_services(services: &[ServiceSnapEntry]) {
    let hklm = RegKey::predef(HKEY_LOCAL_MACHINE);
    for svc in services {
        let mode = match (svc.start_type, svc.delayed_auto) {
            (2, Some(1)) => "delayed-auto",
            (2, _) => "auto",
            (3, _) => "demand",
            (4, _) => "disabled",
            (1, _) => "system",
            _ => continue,
        };
        let _ = run_hidden("sc.exe", &["config", &svc.name, "start=", mode]);

        // Restore DelayedAutostart exact presence if it was absent originally
        let sub = format!(r"{SERVICES_ROOT_SUBKEY}\{}", svc.name);
        if let Ok(key) = hklm.open_subkey_with_flags(&sub, KEY_SET_VALUE) {
            match svc.delayed_auto {
                Some(v) => {
                    let _ = key.set_value("DelayedAutostart", &v);
                }
                None => {
                    let _ = key.delete_value("DelayedAutostart");
                }
            }
        }

        let is_running = query_service_pid_and_running(&svc.name)
            .map(|(_, r)| r)
            .unwrap_or(false);
        if !svc.was_running && is_running {
            let _ = run_hidden("sc.exe", &["stop", &svc.name]);
        } else if svc.was_running && !is_running {
            let _ = run_hidden("sc.exe", &["start", &svc.name]);
        }
    }
}
