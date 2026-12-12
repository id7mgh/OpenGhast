use crate::config::APP_VERSION;
use crate::engine;
use serde::Deserialize;
use std::fs;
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

fn run_hidden(program: &str, args: &[&str]) -> i32 {
    Command::new(program)
        .args(args)
        .creation_flags(CREATE_NO_WINDOW)
        .output()
        .ok()
        .and_then(|o| o.status.code())
        .unwrap_or(-1)
}

fn ps_single_quote(s: &str) -> String {
    s.replace('\'', "''")
}

fn spawn_hidden_powershell(script: &str) -> std::io::Result<std::process::Child> {
    Command::new("powershell.exe")
        .args([
            "-NoProfile",
            "-NonInteractive",
            "-WindowStyle",
            "Hidden",
            "-Command",
            script,
        ])
        .creation_flags(CREATE_NO_WINDOW)
        .spawn()
}

pub fn real_desktop_dir() -> Option<PathBuf> {
    let hkcu = RegKey::predef(HKEY_CURRENT_USER);
    if let Ok(key) =
        hkcu.open_subkey(r"Software\Microsoft\Windows\CurrentVersion\Explorer\Shell Folders")
    {
        if let Ok(path) = key.get_value::<String, _>("Desktop") {
            let trimmed = path.trim();
            if !trimmed.is_empty() {
                let p = PathBuf::from(trimmed);
                if p.is_dir() {
                    return Some(p);
                }
            }
        }
    }
    if let Ok(key) =
        hkcu.open_subkey(r"Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders")
    {
        if let Ok(raw) = key.get_value::<String, _>("Desktop") {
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
    }
    std::env::var_os("USERPROFILE").map(|p| PathBuf::from(p).join("Desktop"))
}

pub fn open_url_in_browser(url: &str) {
    let _ = Command::new("explorer.exe").arg(url).spawn();
}

pub fn default_install_dir() -> Option<PathBuf> {
    let pf = std::env::var_os("ProgramFiles")
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from(r"C:\Program Files"));
    Some(pf.join("OpenGhast"))
}

pub fn registered_install_dir() -> Option<PathBuf> {
    for root in [HKEY_LOCAL_MACHINE, HKEY_CURRENT_USER] {
        let hive = RegKey::predef(root);
        if let Ok(key) = hive.open_subkey(UNINSTALL_KEY) {
            if let Ok(loc) = key.get_value::<String, _>("InstallLocation") {
                let trimmed = loc.trim();
                if !trimmed.is_empty() {
                    let path = PathBuf::from(trimmed);
                    if path.join("OpenGhast.exe").is_file() {
                        return Some(path);
                    }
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

/// Stable fingerprint for the current executable path + file size + modified timestamp.
/// Changes whenever the user downloads a fresh release or runs from a new location.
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

/// Writes `openghast-portable.txt` next to the current executable so `fastframe-dirs`
/// keeps all config, presets, and rollback snapshots beside `OpenGhast.exe`.
pub fn enable_portable_here() -> Result<PathBuf, String> {
    let exe = std::env::current_exe().map_err(|e| format!("Cannot resolve executable path: {e}"))?;
    let dir = exe
        .parent()
        .ok_or_else(|| "Executable has no parent directory".to_owned())?;
    let marker = dir.join(PORTABLE_MARKER);
    fs::write(
        &marker,
        "OpenGhast portable mode marker. Delete this file to switch back to per-user AppData.\r\n",
    )
    .map_err(|e| format!("Cannot write portable marker: {e}"))?;
    Ok(marker)
}

/// Syncs Windows startup cleanly using an elevated Scheduled Task (so Admin tweaks apply
/// silently at login without a UAC prompt) plus cleans up any legacy Run key entry.
pub fn set_launch_at_startup(enabled: bool) -> Result<(), String> {
    let exe = installed_exe_path()
        .filter(|p| p.is_file())
        .or_else(|| std::env::current_exe().ok())
        .ok_or_else(|| "Cannot locate exe".to_owned())?;
    let exe_str = exe.to_string_lossy();

    // Clean any HKCU Run key first to avoid duplicate launches.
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
            // Fallback to fastframe-autostart HKCU Run key if Task Scheduler is restricted.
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

/// Terminates any OTHER running `OpenGhast.exe` process (never self) so a newly downloaded
/// version can take over cleanly and Install / Uninstall never hits a file-in-use error.
pub fn stop_other_instances() {
    use windows_sys::Win32::Foundation::CloseHandle;
    use windows_sys::Win32::System::Diagnostics::ToolHelp::{
        CreateToolhelp32Snapshot, PROCESSENTRY32W, Process32FirstW, Process32NextW,
        TH32CS_SNAPPROCESS,
    };
    use windows_sys::Win32::System::Threading::{
        OpenProcess, PROCESS_SYNCHRONIZE, PROCESS_TERMINATE, TerminateProcess, WaitForSingleObject,
    };

    let self_pid = std::process::id();
    let snap = unsafe { CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0) };
    if snap.is_null() || snap == windows_sys::Win32::Foundation::INVALID_HANDLE_VALUE {
        return;
    }

    let mut entry: PROCESSENTRY32W = unsafe { std::mem::zeroed() };
    entry.dwSize = std::mem::size_of::<PROCESSENTRY32W>() as u32;

    if unsafe { Process32FirstW(snap, &mut entry) } != 0 {
        loop {
            let pid = entry.th32ProcessID;
            if pid != self_pid && pid != 0 {
                let len = entry
                    .szExeFile
                    .iter()
                    .position(|&c| c == 0)
                    .unwrap_or(entry.szExeFile.len());
                let name = String::from_utf16_lossy(&entry.szExeFile[..len]);
                if name.eq_ignore_ascii_case("OpenGhast.exe") {
                    let h = unsafe { OpenProcess(PROCESS_TERMINATE | PROCESS_SYNCHRONIZE, 0, pid) };
                    if !h.is_null() {
                        unsafe {
                            TerminateProcess(h, 0);
                            WaitForSingleObject(h, 1500);
                            CloseHandle(h);
                        }
                    }
                }
            }
            if unsafe { Process32NextW(snap, &mut entry) } == 0 {
                break;
            }
        }
    }
    unsafe { CloseHandle(snap) };
}

/// Installs OpenGhast to the chosen directory (defaults to `C:\Program Files\OpenGhast`),
/// migrates existing config/presets there, creates Start Menu (and optional Desktop) shortcuts,
/// registers Add/Remove Programs (HKLM), and enables startup registration.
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
    fs::create_dir_all(&dir).map_err(|e| format!("Cannot create install dir (run as Admin): {e}"))?;
    let dst = dir.join("OpenGhast.exe");

    if !src
        .to_string_lossy()
        .eq_ignore_ascii_case(&dst.to_string_lossy())
    {
        // Close any older installed instance sitting in the tray so copying cannot fail with OS error 32.
        stop_other_instances();
        let mut last_err = None;
        for _ in 0..5 {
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

    // Migrate config.json and presets.json into C:\Program Files\OpenGhast so everything lives there.
    let mut migrate_sources: Vec<PathBuf> = Vec::new();
    if let Some(cur) = current_config_dir {
        if !cur
            .to_string_lossy()
            .eq_ignore_ascii_case(&dir.to_string_lossy())
        {
            migrate_sources.push(cur.to_path_buf());
        }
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
    if let Some(old_dir) = legacy_local_install_dir() {
        if old_dir.exists()
            && !src
                .to_string_lossy()
                .to_ascii_lowercase()
                .starts_with(&old_dir.to_string_lossy().to_ascii_lowercase())
        {
            let _ = fs::remove_dir_all(&old_dir);
        }
    }

    // Create Start Menu (All Users preferred, fallback Current User) & Desktop shortcuts via WSH.
    let mut start_ok = false;
    if let Some(progdata) = std::env::var_os("ProgramData") {
        let all_start = PathBuf::from(progdata)
            .join(r"Microsoft\Windows\Start Menu\Programs\OpenGhast.lnk");
        if create_shortcut_vbs(&all_start, &dst, &dir).is_ok() && all_start.is_file() {
            start_ok = true;
        }
    }
    if !start_ok {
        if let Some(appdata) = std::env::var_os("APPDATA") {
            let start_menu = PathBuf::from(appdata)
                .join(r"Microsoft\Windows\Start Menu\Programs\OpenGhast.lnk");
            let _ = create_shortcut_vbs(&start_menu, &dst, &dir);
        }
    }
    if create_desktop_shortcut {
        if let Some(desk_dir) = real_desktop_dir() {
            let desktop = desk_dir.join("OpenGhast.lnk");
            let _ = create_shortcut_vbs(&desktop, &dst, &dir);
        } else {
            let _ = create_special_folder_shortcut_vbs("Desktop", "OpenGhast.lnk", &dst, &dir);
        }
    }

    // Register Windows Settings -> Apps / Add or Remove Programs entry (HKLM preferred like normal apps).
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

    // Register startup so installed OpenGhast appears in Windows Startup like a standard app.
    let _ = set_launch_at_startup(true);

    Ok(dst)
}

/// Launches the installed `C:\Program Files\OpenGhast\OpenGhast.exe` and, when launched from a
/// downloaded standalone `.exe` (outside build directories), deletes the old standalone copy after exit
/// so the `.exe` cleanly moves into `Program Files\OpenGhast`.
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
        let src_ps = ps_single_quote(&src.to_string_lossy());
        let inst_ps = ps_single_quote(&installed_str);
        let script = format!(
            "Start-Sleep -Milliseconds 600; \
             for ($i = 0; $i -lt 15; $i++) {{ \
               try {{ if (Test-Path -LiteralPath '{src_ps}') {{ Remove-Item -LiteralPath '{src_ps}' -Force -ErrorAction Stop }}; break }} \
               catch {{ Start-Sleep -Milliseconds 300 }} \
             }}; \
             Start-Process -FilePath '{inst_ps}'"
        );
        let _ = spawn_hidden_powershell(&script);
    } else {
        let _ = Command::new(installed_exe).spawn();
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
        if let Some(d) = maybe_dir {
            if !dirs_to_clean
                .iter()
                .any(|x| x.to_string_lossy().eq_ignore_ascii_case(&d.to_string_lossy()))
            {
                dirs_to_clean.push(d);
            }
        }
    }
    for dir in dirs_to_clean {
        if !dir.exists() {
            continue;
        }
        if fs::remove_dir_all(&dir).is_err() && dir.exists() {
            let dir_ps = ps_single_quote(&dir.to_string_lossy());
            let script = format!(
                "Start-Sleep -Milliseconds 600; \
                 for ($i = 0; $i -lt 15; $i++) {{ \
                   try {{ if (Test-Path -LiteralPath '{dir_ps}') {{ Remove-Item -LiteralPath '{dir_ps}' -Recurse -Force -ErrorAction Stop }}; break }} \
                   catch {{ Start-Sleep -Milliseconds 350 }} \
                 }}"
            );
            let _ = spawn_hidden_powershell(&script);
        }
    }
    Ok(())
}

fn create_special_folder_shortcut_vbs(
    folder: &str,
    filename: &str,
    target: &Path,
    workdir: &Path,
) -> std::io::Result<()> {
    let tmp = std::env::temp_dir().join(format!("og_sflnk_{}.vbs", std::process::id()));
    let esc = |p: &Path| p.to_string_lossy().replace('"', "\"\"");
    let script = format!(
        "Set sh = CreateObject(\"WScript.Shell\")\r\n\
         desk = sh.SpecialFolders(\"{}\")\r\n\
         Set sc = sh.CreateShortcut(desk & \"\\{}\")\r\n\
         sc.TargetPath = \"{}\"\r\n\
         sc.WorkingDirectory = \"{}\"\r\n\
         sc.IconLocation = \"{},0\"\r\n\
         sc.Save\r\n",
        folder,
        filename,
        esc(target),
        esc(workdir),
        esc(target)
    );
    fs::write(&tmp, script)?;
    let _ = run_hidden("wscript.exe", &["//B", "//Nologo", &tmp.to_string_lossy()]);
    let _ = fs::remove_file(&tmp);
    Ok(())
}

fn create_shortcut_vbs(lnk: &Path, target: &Path, workdir: &Path) -> std::io::Result<()> {
    let tmp = std::env::temp_dir().join(format!("og_lnk_{}.vbs", std::process::id()));
    let esc = |p: &Path| p.to_string_lossy().replace('"', "\"\"");
    let script = format!(
        "Set sh = CreateObject(\"WScript.Shell\")\r\n\
         Set sc = sh.CreateShortcut(\"{}\")\r\n\
         sc.TargetPath = \"{}\"\r\n\
         sc.WorkingDirectory = \"{}\"\r\n\
         sc.IconLocation = \"{},0\"\r\n\
         sc.Save\r\n",
        esc(lnk),
        esc(target),
        esc(workdir),
        esc(target)
    );
    fs::write(&tmp, script)?;
    let _ = run_hidden("wscript.exe", &["//B", "//Nologo", &tmp.to_string_lossy()]);
    let _ = fs::remove_file(&tmp);
    Ok(())
}

#[derive(Debug, Clone)]
pub struct UpdateCheckResult {
    pub latest_version: String,
    pub update_available: bool,
    pub release_url: String,
    pub download_url: Option<String>,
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
        .into_iter()
        .find(|a| a.name.eq_ignore_ascii_case("OpenGhast.exe"))
        .map(|a| a.browser_download_url);
    Ok(UpdateCheckResult {
        latest_version: latest,
        update_available: avail,
        release_url: rel.html_url,
        download_url,
    })
}

/// Downloads the new `OpenGhast.exe` release binary, verifies its PE header, and schedules
/// a headless swap + relaunch right after the current process exits.
pub fn download_and_install_update(download_url: &str) -> Result<PathBuf, String> {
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
    let mut out = fs::File::create(&staged)
        .map_err(|e| format!("Cannot write update file: {e}"))?;
    let written = std::io::copy(&mut reader, &mut out)
        .map_err(|e| format!("Failed saving update: {e}"))?;
    drop(out);

    // Sanity check: must be > 1 MB and start with valid Windows PE ("MZ") header.
    let head = fs::read(&staged)
        .map(|b| b.get(0..2).unwrap_or(&[]).to_vec())
        .unwrap_or_default();
    if written < 1_000_000 || head != b"MZ" {
        let _ = fs::remove_file(&staged);
        return Err("Downloaded file is not a valid Windows executable.".to_owned());
    }

    let staged_ps = ps_single_quote(&staged.to_string_lossy());
    let target_ps = ps_single_quote(&target_exe.to_string_lossy());
    let script = format!(
        "Start-Sleep -Milliseconds 600; \
         for ($i = 0; $i -lt 20; $i++) {{ \
           try {{ Move-Item -LiteralPath '{staged_ps}' -Destination '{target_ps}' -Force -ErrorAction Stop; break }} \
           catch {{ Start-Sleep -Milliseconds 350 }} \
         }}; \
         if (Test-Path -LiteralPath '{target_ps}') {{ Start-Process -FilePath '{target_ps}' }}"
    );
    spawn_hidden_powershell(&script)
        .map_err(|e| format!("Could not launch updater helper: {e}"))?;

    // If installed on PC, also refresh DisplayVersion in Uninstall registry key on next launch.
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
