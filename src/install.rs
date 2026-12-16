use crate::config::APP_VERSION;
use crate::engine;
use serde::Deserialize;
use sha2::{Digest, Sha256};
use std::ffi::c_void;
use std::fs;
use std::io::{Read, Write};
use std::os::windows::process::CommandExt;
use std::path::{Path, PathBuf};
use std::process::Command;
use winreg::RegKey;
use winreg::enums::*;

const CREATE_NO_WINDOW: u32 = 0x0800_0000;
const STARTUP_TASK_NAME: &str = "OpenGhastStartup";
const UNINSTALL_KEY: &str = r"Software\Microsoft\Windows\CurrentVersion\Uninstall\OpenGhast";
const PORTABLE_MARKER: &str = "openghast-portable.txt";
const GITHUB_RELEASES_API: &str =
    "https://api.github.com/repos/id7mgh/OpenGhast/releases/latest";
const ALLOWED_DOWNLOAD_PREFIX: &str =
    "https://github.com/id7mgh/OpenGhast/releases/download/";

fn run_hidden(program: &str, args: &[&str]) -> i32 {
    Command::new(program)
        .args(args)
        .creation_flags(CREATE_NO_WINDOW)
        .output()
        .ok()
        .and_then(|o| o.status.code())
        .unwrap_or(-1)
}

fn wide_null(s: &str) -> Vec<u16> {
    s.encode_utf16().chain(std::iter::once(0)).collect()
}

pub fn real_desktop_dir() -> Option<PathBuf> {
    let hkcu = RegKey::predef(HKEY_CURRENT_USER);
    if let Ok(key) =
        hkcu.open_subkey(r"Software\Microsoft\Windows\CurrentVersion\Explorer\Shell Folders")
        && let Ok(path) = key.get_value::<String, _>("Desktop") {
            let trimmed = path.trim();
            if !trimmed.is_empty() {
                let p = PathBuf::from(trimmed);
                if p.is_dir() {
                    return Some(p);
                }
            }
        }
    if let Ok(key) =
        hkcu.open_subkey(r"Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders")
        && let Ok(raw) = key.get_value::<String, _>("Desktop") {
            let expanded = if let Some(prof) = std::env::var_os("USERPROFILE") {
                raw.replace("%USERPROFILE%", &prof.to_string_lossy())
            } else {
                raw
            };
            let trimmed = expanded.trim();
            if !trimmed.is_empty() {
                let p = PathBuf::from(trimmed);
                if p.is_dir() {
                    return Some(p);
                }
            }
        }
    std::env::var_os("USERPROFILE").map(|p| PathBuf::from(p).join("Desktop"))
}

/// Validates that `url` uses http(s) and opens it via Win32 `ShellExecuteW`.
pub fn open_url_in_browser(url: &str) {
    let trimmed = url.trim();
    if !(trimmed.starts_with("https://") || trimmed.starts_with("http://")) {
        return;
    }
    use windows_sys::Win32::UI::Shell::ShellExecuteW;
    let op = wide_null("open");
    let target = wide_null(trimmed);
    unsafe {
        ShellExecuteW(
            std::ptr::null_mut(),
            op.as_ptr(),
            target.as_ptr(),
            std::ptr::null(),
            std::ptr::null(),
            1, // SW_SHOWNORMAL
        );
    }
}

pub fn default_install_dir() -> Option<PathBuf> {
    let pf = std::env::var_os("ProgramFiles")
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from(r"C:\Program Files"));
    Some(pf.join("OpenGhast"))
}

pub fn fallback_program_data_dir() -> Option<PathBuf> {
    let pd = std::env::var_os("ProgramData")
        .map(PathBuf::from)
        .or_else(|| std::env::var_os("LOCALAPPDATA").map(PathBuf::from))?;
    Some(pd.join("OpenGhast"))
}

pub fn registered_install_dir() -> Option<PathBuf> {
    for root in [HKEY_LOCAL_MACHINE, HKEY_CURRENT_USER] {
        let hive = RegKey::predef(root);
        if let Ok(key) = hive.open_subkey(UNINSTALL_KEY)
            && let Ok(loc) = key.get_value::<String, _>("InstallLocation") {
                let trimmed = loc.trim();
                if !trimmed.is_empty() {
                    let path = PathBuf::from(trimmed);
                    if path.join("OpenGhast.exe").is_file() {
                        return Some(path);
                    }
                }
            }
    }
    None
}

pub fn installed_dir() -> Option<PathBuf> {
    registered_install_dir().or_else(default_install_dir)
}

pub fn legacy_local_install_dir() -> Option<PathBuf> {
    let local = std::env::var_os("LOCALAPPDATA")?;
    Some(PathBuf::from(local).join("Programs").join("OpenGhast"))
}

pub fn legacy_appdata_config_dir() -> Option<PathBuf> {
    let appdata = std::env::var_os("APPDATA")?;
    Some(
        PathBuf::from(appdata)
            .join("org")
            .join("openghast")
            .join("OpenGhast"),
    )
}

pub fn installed_exe_path() -> Option<PathBuf> {
    Some(installed_dir()?.join("OpenGhast.exe"))
}

pub fn is_portable_here() -> bool {
    std::env::current_exe()
        .ok()
        .and_then(|p| p.parent().map(|d| d.join(PORTABLE_MARKER).is_file()))
        .unwrap_or(false)
}

pub fn is_running_installed() -> bool {
    let Ok(cur) = std::env::current_exe() else {
        return false;
    };
    let Some(inst) = installed_exe_path() else {
        return false;
    };
    cur.to_string_lossy()
        .eq_ignore_ascii_case(&inst.to_string_lossy())
}

pub fn is_installed_on_pc() -> bool {
    installed_exe_path().is_some_and(|p| p.is_file())
}

/// Refreshes `DisplayVersion` in the Windows Uninstall registry key whenever the installed
/// executable starts (keeps Add/Remove Programs in sync after in-app updates).
pub fn refresh_installed_display_version() {
    if !is_running_installed() {
        return;
    }
    for root in [HKEY_LOCAL_MACHINE, HKEY_CURRENT_USER] {
        let hive = RegKey::predef(root);
        if let Ok(key) = hive.open_subkey_with_flags(UNINSTALL_KEY, KEY_READ | KEY_SET_VALUE) {
            let cur: String = key.get_value("DisplayVersion").unwrap_or_default();
            if cur != APP_VERSION {
                let _ = key.set_value("DisplayVersion", &APP_VERSION);
            }
        }
    }
}

/// Stable fingerprint for the current executable path + file size + modified timestamp.
pub fn current_exe_fingerprint() -> String {
    let Ok(cur) = std::env::current_exe() else {
        return format!("unknown:{APP_VERSION}");
    };
    let meta = fs::metadata(&cur).ok();
    let len = meta.as_ref().map(|m| m.len()).unwrap_or(0);
    let mtime = meta
        .and_then(|m| m.modified().ok())
        .and_then(|t| t.duration_since(std::time::UNIX_EPOCH).ok())
        .map(|d| d.as_secs())
        .unwrap_or(0);
    format!(
        "{}|{}|{}|{}",
        APP_VERSION,
        cur.to_string_lossy().to_ascii_lowercase(),
        len,
        mtime
    )
}

/// Writes `openghast-portable.txt` next to the current executable.
pub fn enable_portable_here() -> Result<PathBuf, String> {
    let exe = std::env::current_exe().map_err(|e| format!("Cannot resolve executable path: {e}"))?;
    let dir = exe
        .parent()
        .ok_or_else(|| "Executable has no parent directory".to_owned())?;
    let marker = dir.join(PORTABLE_MARKER);
    fs::write(
        &marker,
        "OpenGhast portable mode marker. Delete this file to switch back to installed mode.\r\n",
    )
    .map_err(|e| format!("Cannot write portable marker: {e}"))?;
    Ok(marker)
}

/// Syncs Windows startup cleanly using an elevated Scheduled Task plus cleans legacy Run key.
pub fn set_launch_at_startup(enabled: bool) -> Result<(), String> {
    let exe = installed_exe_path()
        .filter(|p| p.is_file())
        .or_else(|| std::env::current_exe().ok())
        .ok_or_else(|| "Cannot locate exe".to_owned())?;
    let exe_str = exe.to_string_lossy();

    let hkcu = RegKey::predef(HKEY_CURRENT_USER);
    if let Ok(run_key) = hkcu.open_subkey_with_flags(
        r"Software\Microsoft\Windows\CurrentVersion\Run",
        KEY_SET_VALUE,
    ) {
        let _ = run_key.delete_value("OpenGhast");
    }

    if enabled {
        let tr = format!("\"{exe_str}\" --start-hidden");
        let rc = run_hidden(
            "schtasks",
            &[
                "/create",
                "/tn",
                STARTUP_TASK_NAME,
                "/tr",
                &tr,
                "/sc",
                "onlogon",
                "/rl",
                "highest",
                "/f",
            ],
        );
        if rc != 0 {
            let auto = fastframe_autostart::Autostart::new("org.openghast.OpenGhast", "OpenGhast");
            auto.set(Some(fastframe_autostart::Start::Hidden))
                .map_err(|e| format!("Could not enable startup: {e}"))?;
        }
    } else {
        let _ = run_hidden("schtasks", &["/delete", "/tn", STARTUP_TASK_NAME, "/f"]);
        let auto = fastframe_autostart::Autostart::new("org.openghast.OpenGhast", "OpenGhast");
        let _ = auto.set(None);
    }
    Ok(())
}

pub fn query_launch_at_startup() -> bool {
    let rc = run_hidden("schtasks", &["/query", "/tn", STARTUP_TASK_NAME]);
    if rc == 0 {
        return true;
    }
    let auto = fastframe_autostart::Autostart::new("org.openghast.OpenGhast", "OpenGhast");
    !matches!(
        auto.state(),
        fastframe_autostart::State::Off | fastframe_autostart::State::Unsupported
    )
}

fn other_instance_pids() -> Vec<u32> {
    use windows_sys::Win32::Foundation::CloseHandle;
    use windows_sys::Win32::System::Diagnostics::ToolHelp::{
        CreateToolhelp32Snapshot, PROCESSENTRY32W, Process32FirstW, Process32NextW,
        TH32CS_SNAPPROCESS,
    };

    let self_pid = std::process::id();
    let mut pids = Vec::new();
    let snap = unsafe { CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0) };
    if snap.is_null() || snap == windows_sys::Win32::Foundation::INVALID_HANDLE_VALUE {
        return pids;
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
        if name == "openghast.exe" && entry.th32ProcessID != self_pid {
            pids.push(entry.th32ProcessID);
        }
        ok = unsafe { Process32NextW(snap, &mut entry) } != 0;
    }
    unsafe { CloseHandle(snap) };
    pids
}

/// Polls up to `timeout_ms` for any other `OpenGhast.exe` instance to finish shutting down cleanly.
pub fn wait_for_other_instances_exit(timeout_ms: u64) -> bool {
    let start = std::time::Instant::now();
    let limit = std::time::Duration::from_millis(timeout_ms);
    while start.elapsed() < limit {
        if other_instance_pids().is_empty() {
            return true;
        }
        std::thread::sleep(std::time::Duration::from_millis(150));
    }
    other_instance_pids().is_empty()
}

/// Terminates any OTHER running `OpenGhast.exe` process (never self) as a fallback when needed.
pub fn stop_other_instances() {
    use windows_sys::Win32::Foundation::CloseHandle;
    use windows_sys::Win32::System::Threading::{
        OpenProcess, PROCESS_SYNCHRONIZE, PROCESS_TERMINATE, TerminateProcess, WaitForSingleObject,
    };

    for pid in other_instance_pids() {
        let h = unsafe { OpenProcess(PROCESS_TERMINATE | PROCESS_SYNCHRONIZE, 0, pid) };
        if !h.is_null() {
            unsafe {
                TerminateProcess(h, 0);
                WaitForSingleObject(h, 2000);
                CloseHandle(h);
            }
        }
    }
}

/// Installs OpenGhast to the chosen directory (defaults to `C:\Program Files\OpenGhast`),
/// migrates existing config/presets there, creates Start Menu (and optional Desktop) shortcuts
/// via native Win32 COM, registers Add/Remove Programs (HKLM), and enables startup.
pub fn install_to_pc(
    target_dir: Option<&Path>,
    create_desktop_shortcut: bool,
    current_config_dir: Option<&Path>,
) -> Result<PathBuf, String> {
    let src = std::env::current_exe().map_err(|e| format!("Cannot resolve exe: {e}"))?;
    let dir = target_dir
        .filter(|p| !p.as_os_str().is_empty())
        .map(PathBuf::from)
        .or_else(default_install_dir)
        .ok_or_else(|| "ProgramFiles unavailable".to_owned())?;
    fs::create_dir_all(&dir)
        .map_err(|e| format!("Cannot create install dir (run as Admin): {e}"))?;
    let dst = dir.join("OpenGhast.exe");

    if !src
        .to_string_lossy()
        .eq_ignore_ascii_case(&dst.to_string_lossy())
    {
        stop_other_instances();
        let mut last_err = None;
        for _ in 0..8 {
            match fs::copy(&src, &dst) {
                Ok(_) => {
                    last_err = None;
                    break;
                }
                Err(e) => {
                    last_err = Some(e);
                    std::thread::sleep(std::time::Duration::from_millis(150));
                }
            }
        }
        if let Some(e) = last_err {
            return Err(format!("Failed copying OpenGhast.exe: {e}"));
        }
    }

    // Migrate config.json, presets.json, and rollback_snapshot.json into the install directory.
    let mut migrate_sources: Vec<PathBuf> = Vec::new();
    if let Some(cur) = current_config_dir
        && !cur
            .to_string_lossy()
            .eq_ignore_ascii_case(&dir.to_string_lossy())
        {
            migrate_sources.push(cur.to_path_buf());
        }
    if let Some(legacy_cfg) = legacy_appdata_config_dir() {
        migrate_sources.push(legacy_cfg);
    }
    for fname in ["config.json", "presets.json", "rollback_snapshot.json"] {
        let dst_file = dir.join(fname);
        if !dst_file.is_file() {
            for src_dir in &migrate_sources {
                let candidate = src_dir.join(fname);
                if candidate.is_file() {
                    let _ = fs::copy(&candidate, &dst_file);
                    break;
                }
            }
        }
    }

    // Clean up any legacy %LOCALAPPDATA%\Programs\OpenGhast installation.
    if let Some(old_dir) = legacy_local_install_dir()
        && old_dir.exists()
            && !src
                .to_string_lossy()
                .to_ascii_lowercase()
                .starts_with(&old_dir.to_string_lossy().to_ascii_lowercase())
        {
            let _ = fs::remove_dir_all(&old_dir);
        }

    // Create Start Menu (All Users preferred, fallback Current User) & optional Desktop shortcut via Win32 COM.
    let mut start_ok = false;
    if let Some(progdata) = std::env::var_os("ProgramData") {
        let all_start = PathBuf::from(progdata)
            .join(r"Microsoft\Windows\Start Menu\Programs\OpenGhast.lnk");
        if create_shortcut_com(&all_start, &dst, &dir).is_ok() && all_start.is_file() {
            start_ok = true;
        }
    }
    if !start_ok
        && let Some(appdata) = std::env::var_os("APPDATA") {
            let start_menu = PathBuf::from(appdata)
                .join(r"Microsoft\Windows\Start Menu\Programs\OpenGhast.lnk");
            let _ = create_shortcut_com(&start_menu, &dst, &dir);
        }
    if create_desktop_shortcut
        && let Some(desk_dir) = real_desktop_dir() {
            let desktop = desk_dir.join("OpenGhast.lnk");
            let _ = create_shortcut_com(&desktop, &dst, &dir);
        }

    // Register Windows Settings -> Apps / Add or Remove Programs entry (HKLM preferred).
    let hklm = RegKey::predef(HKEY_LOCAL_MACHINE);
    let hkcu = RegKey::predef(HKEY_CURRENT_USER);
    let key = match hklm.create_subkey(UNINSTALL_KEY) {
        Ok((k, _)) => {
            let _ = hkcu.delete_subkey_all(UNINSTALL_KEY);
            k
        }
        Err(_) => hkcu
            .create_subkey(UNINSTALL_KEY)
            .map_err(|e| format!("Cannot write uninstall entry: {e}"))?
            .0,
    };
    let dst_str = dst.to_string_lossy().into_owned();
    let dir_str = dir.to_string_lossy().into_owned();
    let uninst_cmd = format!("\"{dst_str}\" --uninstall");
    let _ = key.set_value("DisplayName", &"OpenGhast");
    let _ = key.set_value("DisplayVersion", &APP_VERSION);
    let _ = key.set_value("Publisher", &"OpenGhast");
    let _ = key.set_value("DisplayIcon", &format!("{dst_str},0"));
    let _ = key.set_value("InstallLocation", &dir_str);
    let _ = key.set_value("UninstallString", &uninst_cmd);
    let _ = key.set_value("NoModify", &1u32);
    let _ = key.set_value("NoRepair", &1u32);

    let _ = set_launch_at_startup(true);

    Ok(dst)
}

/// Launches the installed `OpenGhast.exe` and passes `--cleanup-path <src>` so the installed
/// binary natively deletes the standalone copy after this process exits (zero PowerShell/CMD).
pub fn handoff_to_installed(installed_exe: &Path) {
    let cur = std::env::current_exe().ok();
    let installed_str = installed_exe.to_string_lossy().into_owned();
    let should_delete_src = cur.as_ref().is_some_and(|src| {
        let low = src.to_string_lossy().to_ascii_lowercase();
        !low.eq_ignore_ascii_case(&installed_str)
            && !low.contains(r"\target\")
            && !low.contains(r"\dist\")
    });

    if let (true, Some(src)) = (should_delete_src, cur) {
        let _ = Command::new(installed_exe)
            .arg("--cleanup-path")
            .arg(&src)
            .spawn();
    } else {
        let _ = Command::new(installed_exe).spawn();
    }
}

/// Native retry helper for `--cleanup-path <file>` (runs silently in background on launch).
pub fn spawn_cleanup_path_thread(path: PathBuf) {
    std::thread::spawn(move || {
        for _ in 0..24 {
            if !path.exists() {
                break;
            }
            if fs::remove_file(&path).is_ok() {
                break;
            }
            std::thread::sleep(std::time::Duration::from_millis(250));
        }
    });
}

/// Native helper for `--cleanup-dir <dir>` used during self-uninstall (zero PowerShell/CMD).
pub fn run_cleanup_dir_helper(dir: &Path) {
    for _ in 0..30 {
        if !dir.exists() {
            break;
        }
        if fs::remove_dir_all(dir).is_ok() {
            break;
        }
        std::thread::sleep(std::time::Duration::from_millis(250));
    }
    if let Ok(self_exe) = std::env::current_exe() {
        schedule_delete_on_reboot(&self_exe);
    }
}

/// Native helper for `--finish-update <target_exe>` launched from `OpenGhast.exe.new`.
/// Copies itself over `target_exe` once the old process releases its lock, then relaunches.
pub fn run_finish_update_helper(target_exe: &Path) {
    let Ok(self_exe) = std::env::current_exe() else {
        return;
    };
    let mut copied = false;
    for _ in 0..30 {
        if fs::copy(&self_exe, target_exe).is_ok() {
            copied = true;
            break;
        }
        std::thread::sleep(std::time::Duration::from_millis(250));
    }
    if copied {
        let _ = Command::new(target_exe)
            .arg("--cleanup-path")
            .arg(&self_exe)
            .spawn();
    }
}

fn schedule_delete_on_reboot(path: &Path) {
    use windows_sys::Win32::Storage::FileSystem::{MOVEFILE_DELAY_UNTIL_REBOOT, MoveFileExW};
    let w = wide_null(&path.to_string_lossy());
    unsafe {
        MoveFileExW(w.as_ptr(), std::ptr::null(), MOVEFILE_DELAY_UNTIL_REBOOT);
    }
}

/// Rolls back network changes, removes startup task, shortcuts, uninstall entries, and installed exe.
pub fn uninstall_from_pc(state_dir: &Path) -> Result<(), String> {
    stop_other_instances();
    let _ = engine::stop_and_restore(state_dir, false);
    let _ = set_launch_at_startup(false);

    if let Some(progdata) = std::env::var_os("ProgramData") {
        let _ = fs::remove_file(
            PathBuf::from(progdata).join(r"Microsoft\Windows\Start Menu\Programs\OpenGhast.lnk"),
        );
    }
    if let Some(appdata) = std::env::var_os("APPDATA") {
        let _ = fs::remove_file(
            PathBuf::from(appdata).join(r"Microsoft\Windows\Start Menu\Programs\OpenGhast.lnk"),
        );
    }
    if let Some(desk_dir) = real_desktop_dir() {
        let _ = fs::remove_file(desk_dir.join("OpenGhast.lnk"));
    }
    if let Some(profile) = std::env::var_os("USERPROFILE") {
        let _ = fs::remove_file(PathBuf::from(profile).join(r"Desktop\OpenGhast.lnk"));
    }

    let reg_dir = registered_install_dir();
    let hklm = RegKey::predef(HKEY_LOCAL_MACHINE);
    let _ = hklm.delete_subkey_all(UNINSTALL_KEY);
    let hkcu = RegKey::predef(HKEY_CURRENT_USER);
    let _ = hkcu.delete_subkey_all(UNINSTALL_KEY);

    let mut dirs_to_clean: Vec<PathBuf> = Vec::new();
    for maybe_dir in [reg_dir, default_install_dir(), legacy_local_install_dir()] {
        if let Some(d) = maybe_dir
            && !dirs_to_clean
                .iter()
                .any(|x| x.to_string_lossy().eq_ignore_ascii_case(&d.to_string_lossy()))
            {
                dirs_to_clean.push(d);
            }
    }
    for dir in dirs_to_clean {
        if !dir.exists() {
            continue;
        }
        if fs::remove_dir_all(&dir).is_err() && dir.exists()
            && let Ok(cur_exe) = std::env::current_exe() {
                let helper = std::env::temp_dir()
                    .join(format!("OpenGhast-cleanup-{}.exe", std::process::id()));
                if fs::copy(&cur_exe, &helper).is_ok() {
                    let _ = Command::new(&helper)
                        .arg("--cleanup-dir")
                        .arg(&dir)
                        .spawn();
                }
            }
    }
    Ok(())
}

/// Creates a `.lnk` Windows shortcut natively via Win32 COM (`IShellLinkW` + `IPersistFile`)
/// with zero WScript or temporary `.vbs` files.
pub fn create_shortcut_com(lnk: &Path, target: &Path, workdir: &Path) -> Result<(), String> {
    use windows_sys::Win32::System::Com::{
        CLSCTX_INPROC_SERVER, COINIT_APARTMENTTHREADED, CoCreateInstance, CoInitializeEx,
        CoUninitialize,
    };
    use windows_sys::core::GUID;

    const CLSID_SHELL_LINK: GUID = GUID {
        data1: 0x0002_1401,
        data2: 0x0000,
        data3: 0x0000,
        data4: [0xC0, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x46],
    };
    const IID_ISHELL_LINK_W: GUID = GUID {
        data1: 0x0002_14F9,
        data2: 0x0000,
        data3: 0x0000,
        data4: [0xC0, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x46],
    };
    const IID_IPERSIST_FILE: GUID = GUID {
        data1: 0x0000_010B,
        data2: 0x0000,
        data3: 0x0000,
        data4: [0xC0, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x46],
    };

    #[repr(C)]
    struct IShellLinkWVtbl {
        query_interface: unsafe extern "system" fn(*mut c_void, *const GUID, *mut *mut c_void) -> i32,
        add_ref: unsafe extern "system" fn(*mut c_void) -> u32,
        release: unsafe extern "system" fn(*mut c_void) -> u32,
        _get_path: *const c_void,
        _get_id_list: *const c_void,
        _set_id_list: *const c_void,
        _get_description: *const c_void,
        _set_description: *const c_void,
        _get_working_directory: *const c_void,
        set_working_directory: unsafe extern "system" fn(*mut c_void, *const u16) -> i32,
        _get_arguments: *const c_void,
        _set_arguments: *const c_void,
        _get_hotkey: *const c_void,
        _set_hotkey: *const c_void,
        _get_show_cmd: *const c_void,
        _set_show_cmd: *const c_void,
        _get_icon_location: *const c_void,
        set_icon_location: unsafe extern "system" fn(*mut c_void, *const u16, i32) -> i32,
        _set_relative_path: *const c_void,
        _resolve: *const c_void,
        set_path: unsafe extern "system" fn(*mut c_void, *const u16) -> i32,
    }

    #[repr(C)]
    struct IPersistFileVtbl {
        _query_interface: *const c_void,
        _add_ref: *const c_void,
        release: unsafe extern "system" fn(*mut c_void) -> u32,
        _get_class_id: *const c_void,
        _is_dirty: *const c_void,
        _load: *const c_void,
        save: unsafe extern "system" fn(*mut c_void, *const u16, i32) -> i32,
    }

    if let Some(parent) = lnk.parent() {
        let _ = fs::create_dir_all(parent);
    }

    let target_w = wide_null(&target.to_string_lossy());
    let workdir_w = wide_null(&workdir.to_string_lossy());
    let lnk_w = wide_null(&lnk.to_string_lossy());

    unsafe {
        let hr_init = CoInitializeEx(std::ptr::null(), COINIT_APARTMENTTHREADED as u32);
        let should_uninit = hr_init >= 0;

        let mut link_ptr: *mut c_void = std::ptr::null_mut();
        let hr = CoCreateInstance(
            &CLSID_SHELL_LINK,
            std::ptr::null_mut(),
            CLSCTX_INPROC_SERVER,
            &IID_ISHELL_LINK_W,
            &mut link_ptr,
        );
        if hr < 0 || link_ptr.is_null() {
            if should_uninit {
                CoUninitialize();
            }
            return Err(format!("CoCreateInstance(ShellLink) failed: 0x{:08X}", hr as u32));
        }

        let vtbl = *(link_ptr as *const *const IShellLinkWVtbl);
        let hr_path = ((*vtbl).set_path)(link_ptr, target_w.as_ptr());
        let hr_dir = ((*vtbl).set_working_directory)(link_ptr, workdir_w.as_ptr());
        let hr_ico = ((*vtbl).set_icon_location)(link_ptr, target_w.as_ptr(), 0);

        let mut persist_ptr: *mut c_void = std::ptr::null_mut();
        let hr_qi = ((*vtbl).query_interface)(link_ptr, &IID_IPERSIST_FILE, &mut persist_ptr);

        let mut save_res = Err(format!("QueryInterface(IPersistFile) failed: 0x{:08X}", hr_qi as u32));
        if hr_path >= 0 && hr_dir >= 0 && hr_ico >= 0 && hr_qi >= 0 && !persist_ptr.is_null() {
            let p_vtbl = *(persist_ptr as *const *const IPersistFileVtbl);
            let hr_save = ((*p_vtbl).save)(persist_ptr, lnk_w.as_ptr(), 1);
            ((*p_vtbl).release)(persist_ptr);
            if hr_save >= 0 {
                save_res = Ok(());
            } else {
                save_res = Err(format!("IPersistFile::Save failed: 0x{:08X}", hr_save as u32));
            }
        } else if !persist_ptr.is_null() {
            let p_vtbl = *(persist_ptr as *const *const IPersistFileVtbl);
            ((*p_vtbl).release)(persist_ptr);
        }

        ((*vtbl).release)(link_ptr);
        if should_uninit {
            CoUninitialize();
        }
        save_res
    }
}

#[derive(Debug, Clone)]
pub struct UpdateCheckResult {
    pub latest_version: String,
    pub update_available: bool,
    pub release_url: String,
    pub download_url: Option<String>,
    pub sha256_url: Option<String>,
}

#[derive(Deserialize)]
struct GitHubAsset {
    name: String,
    browser_download_url: String,
}

#[derive(Deserialize)]
struct GitHubRelease {
    tag_name: String,
    html_url: String,
    #[serde(default)]
    assets: Vec<GitHubAsset>,
}

pub fn check_github_update() -> Result<UpdateCheckResult, String> {
    check_github_update_against(APP_VERSION)
}

pub fn check_github_update_against(current_ver: &str) -> Result<UpdateCheckResult, String> {
    let mut resp = ureq::get(GITHUB_RELEASES_API)
        .header("User-Agent", &format!("OpenGhast/{current_ver}"))
        .header("Accept", "application/vnd.github+json")
        .call()
        .map_err(|e| format!("Could not reach GitHub: {e}"))?;
    let rel: GitHubRelease = resp
        .body_mut()
        .read_json()
        .map_err(|e| format!("Invalid GitHub response: {e}"))?;
    let latest = rel.tag_name.trim_start_matches(['v', 'V']).to_owned();
    let avail = version_newer(&latest, current_ver);
    let download_url = rel
        .assets
        .iter()
        .find(|a| a.name.eq_ignore_ascii_case("OpenGhast.exe"))
        .map(|a| a.browser_download_url.clone());
    let sha256_url = rel
        .assets
        .iter()
        .find(|a| a.name.eq_ignore_ascii_case("SHA256SUMS.txt"))
        .map(|a| a.browser_download_url.clone());
    Ok(UpdateCheckResult {
        latest_version: latest,
        update_available: avail,
        release_url: rel.html_url,
        download_url,
        sha256_url,
    })
}

fn validate_release_download_url(url: &str) -> Result<(), String> {
    if !url.starts_with(ALLOWED_DOWNLOAD_PREFIX) {
        return Err("Refused update download from untrusted URL.".to_owned());
    }
    Ok(())
}

fn fetch_expected_sha256(sha256_url: &str) -> Result<String, String> {
    validate_release_download_url(sha256_url)?;
    let mut resp = ureq::get(sha256_url)
        .header("User-Agent", &format!("OpenGhast/{APP_VERSION}"))
        .call()
        .map_err(|e| format!("Failed downloading SHA256SUMS.txt: {e}"))?;
    let text = resp
        .body_mut()
        .read_to_string()
        .map_err(|e| format!("Failed reading SHA256SUMS.txt: {e}"))?;
    for line in text.lines() {
        let trimmed = line.trim();
        if trimmed.is_empty() {
            continue;
        }
        let mut parts = trimmed.split_whitespace();
        let Some(hash) = parts.next() else { continue };
        let file = parts.next().unwrap_or("").trim_start_matches('*');
        if (file.eq_ignore_ascii_case("OpenGhast.exe") || file.is_empty())
            && hash.len() == 64 && hash.chars().all(|c| c.is_ascii_hexdigit()) {
                return Ok(hash.to_ascii_lowercase());
            }
    }
    Err("SHA256SUMS.txt did not contain a valid checksum for OpenGhast.exe.".to_owned())
}

/// Downloads the new `OpenGhast.exe` release binary from GitHub, verifies its URL, PE header,
/// and SHA-256 hash against `SHA256SUMS.txt`, and launches the native `--finish-update` helper.
pub fn download_and_install_update(
    download_url: &str,
    sha256_url: Option<&str>,
) -> Result<PathBuf, String> {
    validate_release_download_url(download_url)?;
    let sum_url = sha256_url
        .ok_or_else(|| "Release is missing SHA256SUMS.txt checksum verification.".to_owned())?;
    let expected_sha = fetch_expected_sha256(sum_url)?;

    let target_exe = if is_running_installed() {
        installed_exe_path().unwrap_or_else(|| std::env::current_exe().unwrap_or_default())
    } else {
        std::env::current_exe().map_err(|e| format!("Cannot locate current exe: {e}"))?
    };
    let parent = target_exe
        .parent()
        .ok_or_else(|| "Invalid executable directory".to_owned())?;
    let staged = parent.join("OpenGhast.exe.new");

    let mut resp = ureq::get(download_url)
        .header("User-Agent", &format!("OpenGhast/{APP_VERSION}"))
        .call()
        .map_err(|e| format!("Download failed: {e}"))?;

    let mut reader = resp.body_mut().as_reader();
    let mut out =
        fs::File::create(&staged).map_err(|e| format!("Cannot write update file: {e}"))?;
    let mut hasher = Sha256::new();
    let mut buf = [0u8; 64 * 1024];
    let mut written: u64 = 0;
    loop {
        let n = reader
            .read(&mut buf)
            .map_err(|e| format!("Failed reading update stream: {e}"))?;
        if n == 0 {
            break;
        }
        hasher.update(&buf[..n]);
        out.write_all(&buf[..n])
            .map_err(|e| format!("Failed writing update file: {e}"))?;
        written += n as u64;
    }
    drop(out);

    // Stream only the first 2 bytes to verify the Windows PE ("MZ") header.
    let mut head = [0u8; 2];
    let mz_ok = fs::File::open(&staged)
        .and_then(|mut f| f.read_exact(&mut head))
        .is_ok()
        && head == *b"MZ";
    if written < 1_000_000 || !mz_ok {
        let _ = fs::remove_file(&staged);
        return Err("Downloaded file is not a valid Windows executable.".to_owned());
    }

    let actual_sha: String = hasher
        .finalize()
        .iter()
        .map(|b| format!("{b:02x}"))
        .collect();
    if actual_sha != expected_sha {
        let _ = fs::remove_file(&staged);
        return Err(format!(
            "SHA-256 verification failed (expected {expected_sha}, got {actual_sha})."
        ));
    }

    Command::new(&staged)
        .arg("--finish-update")
        .arg(&target_exe)
        .spawn()
        .map_err(|e| format!("Could not launch updater helper: {e}"))?;

    Ok(target_exe)
}

fn version_newer(remote: &str, local: &str) -> bool {
    let parse = |s: &str| -> (u32, u32, u32) {
        let mut it = s.split('.').map(|p| p.parse::<u32>().unwrap_or(0));
        (
            it.next().unwrap_or(0),
            it.next().unwrap_or(0),
            it.next().unwrap_or(0),
        )
    };
    parse(remote) > parse(local)
}
