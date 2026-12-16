<p align="center">
  <img src="assets/readme-logo.png" alt="OpenGhast" width="260" />
</p>

<p align="center">
  <strong>Free, open-source Windows network optimizer built in 100% Rust. A lightweight alternative to Ghast.io.</strong>
</p>

<p align="center">
  <a href="https://openghast.pages.dev">Website</a> &middot;
  <a href="https://github.com/id7mgh/OpenGhast/releases/latest/download/OpenGhast.exe">Download</a> &middot;
  <a href="https://github.com/id7mgh/OpenGhast/releases">Releases</a> &middot;
  <a href="https://github.com/id7mgh/OpenGhast/tree/old">Legacy Batch</a>
</p>

<p align="center">
  <a href="https://github.com/id7mgh/OpenGhast/releases"><img src="https://img.shields.io/github/downloads/id7mgh/OpenGhast/total?style=flat&color=brightgreen" alt="Downloads" /></a>
  <a href="https://github.com/id7mgh/OpenGhast/releases/latest"><img src="https://img.shields.io/github/v/release/id7mgh/OpenGhast?style=flat&label=release&color=blue" alt="Latest Release" /></a>
  <a href="https://github.com/id7mgh/OpenGhast"><img src="https://img.shields.io/github/languages/top/id7mgh/OpenGhast?style=flat&color=dea584&logo=rust&logoColor=white" alt="Top Language" /></a>
  <img src="https://img.shields.io/badge/platform-Windows-0078D6?style=flat&logo=windows&logoColor=white" alt="Platform Windows" />
  <a href="LICENSE"><img src="https://img.shields.io/github/license/id7mgh/OpenGhast?style=flat&color=brightgreen" alt="License" /></a>
</p>

<p align="center">
  <img src="assets/ui-preview.png" alt="OpenGhast UI" width="760" />
</p>

## Why OpenGhast?

I built OpenGhast after my experience as a paying user before the relaunch. The older program was discontinued, and existing users had to pay again for the new release.

## Features

- **100% Rust native binary:** Single lightweight `.exe` with zero WebView2, PowerShell, or WScript dependencies.
- **Baseline rollback & live logs:** Captures original Windows TCP/IP, QoS, service, and NIC values before applying changes, logs every step in App Settings, and restores them on Stop or Uninstall.
- **Native Win32 engine:** Direct Registry, Windows Path MTU Discovery, TCP congestion control, DSCP 46 QoS policies, BITS host priority, and process priority controls.
- **Verified auto-updater:** Checks GitHub Releases and verifies `SHA256SUMS.txt` before updating.
- **Presets & config import:** Supports JSON and legacy OpenGhast INI preset/config import and export.
- **Installed or portable:** Installs cleanly into `C:\Program Files\OpenGhast` (or a custom folder) with native COM shortcuts, startup, and an uninstaller, or runs in portable mode (`openghast-portable.txt`).

## Build

```powershell
cargo build --release
```

Legacy offline Batch edition is preserved on the [`old`](../../tree/old) branch.

## Notice

OpenGhast is an independent open-source project and is not affiliated with Ghast.io.

MIT License. See [LICENSE](LICENSE) and [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
