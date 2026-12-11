<p align="center">
  <img src="assets/readme-logo.png" alt="OpenGhast" width="280" />
</p>

<h1 align="center">OpenGhast</h1>

<p align="center">
  Free, open-source Windows network optimizer built in <strong>100% Rust</strong> with <a href="https://fastframe.dev">fastframe</a>. A lightweight alternative to Ghast.io.
</p>

<p align="center">
  <img src="assets/ui-preview.png" alt="OpenGhast UI" width="760" />
</p>

## Why OpenGhast?

I built OpenGhast after my experience as a paying user before the relaunch. The older program was discontinued, and existing users had to pay again for the new release. Tools for basic Windows network settings should remain open source, free to use, and always available.

## Features

- **100% Rust native binary:** Single lightweight `.exe` with zero WebView2 or PowerShell overhead.
- **Full baseline rollback:** Saves your original Windows TCP/IP, QoS, and adapter values before changing anything, and restores them on Stop or Uninstall.
- **Native Win32 engine:** Direct Registry, ICMP Path MTU discovery, TCP congestion control, and process priority controls.
- **Presets & config import:** Supports JSON and INI preset import/export plus local config migration.
- **Installed or portable:** Built-in PC installer/uninstaller, portable mode (`openghast-portable.txt`), system tray, and startup task support.

## Build

```powershell
cargo build --release
```

Legacy offline Batch edition is preserved on the [`old`](../../tree/old) branch.

## Notice

OpenGhast is an independent open-source project and is not affiliated with Ghast.io.

MIT License. See [LICENSE](LICENSE).
