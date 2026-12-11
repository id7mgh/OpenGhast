<p align="center">
  <img src="assets/readme-logo.png" alt="OpenGhast" width="320" />
</p>

<h1 align="center">OpenGhast</h1>

<p align="center">
  Fast, open-source Windows low-latency network optimizer written in <strong>100% Rust</strong> with <a href="https://fastframe.dev">fastframe</a>.
</p>

<p align="center">
  <img src="assets/ui-preview.png" alt="OpenGhast UI" width="760" />
</p>

---

## Highlights

- **100% Rust Native App:** Single lightweight `.exe`, instant startup, zero PowerShell or WebView2 overhead.
- **Clean Click-First UI:** Built with [`fastframe`](https://fastframe.dev) (`Fastframe`, `Studio`, `Shadcn`, `Signal` looks + 21 themes + Dark/Light mode).
- **Safe Baseline Rollback:** Captures your original Windows TCP/IP, QoS, and NIC settings before applying changes and restores them cleanly on Stop or Uninstall.
- **Native Path MTU Discovery:** Pure Win32 ICMP binary search (`576` to `1500`) plus manual MTU override.
- **Presets & Ghast Config Support:** Includes `Responsive (Fastest)`, `Balanced`, and `Delayed (Slowest)` presets, JSON/INI import and export, and one-click Ghast config import.
- **Installed or Portable:** One-click **Install** (Start Menu, Desktop shortcut, Windows Apps uninstaller), **Portable Mode** (`openghast-portable.txt`), **System Tray**, **Single Instance**, and **Launch at Startup**.

## Build from Source

Requires Rust `1.98+` (`x86_64-pc-windows-msvc`) and Windows 10/11:

```powershell
cargo build --release
```

Output binary: `target\release\OpenGhast.exe`

## CLI Flags

| Flag | Action |
| :--- | :--- |
| `--start-hidden` / `--startup` | Launch silently in the system tray (and apply tweaks if enabled) |
| `--install` | Install to `%LOCALAPPDATA%\Programs\OpenGhast` with shortcuts & uninstaller |
| `--uninstall` | Roll back network tweaks and remove installation |
| `--portable` | Create `openghast-portable.txt` next to the executable |
| `--self-test` | Run read-only NIC, MTU, netsh, config, and preset diagnostics |

## Legacy Batch Version

The previous pure-Batch edition (offline, no update checks) is preserved on the [`old`](../../tree/old) branch.

## License

MIT. See [LICENSE](LICENSE).
