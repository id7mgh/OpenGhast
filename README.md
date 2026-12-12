> [!CAUTION]
> **Deprecated:** This legacy Windows Batch edition (`OpenGhast.bat` v1.2.1) is no longer maintained and automatic update checking is disabled. For the current 100% Rust desktop app, use the [`main`](../../tree/main) branch or download the [latest release](https://github.com/id7mgh/OpenGhast/releases/latest).

> [!WARNING]
> **Use at your own risk.** OpenGhast modifies Windows networking, service, and process settings. It is provided as-is, without warranty.

> [!NOTE]  
> **OpenGhast creates automated restore backups before applying changes.**
> **You can revert to Windows stock defaults anytime with `[S] Stop Services` or Advanced Settings `[8] -> [N] -> [3]`.**

<p align="center">
  <a href="https://github.com/id7mgh/OpenGhast/releases/latest">
    <img src="https://img.shields.io/github/v/release/id7mgh/OpenGhast?style=for-the-badge&color=red" alt="GitHub release" />
  </a>
  <img src="https://img.shields.io/badge/License-CPAL--1.0-blue?style=for-the-badge" alt="License CPAL-1.0" />
  <img src="https://img.shields.io/badge/Windows-10%20%7C%2011-0078D6?style=for-the-badge&logo=windows&logoColor=white" alt="Windows" />
  <img src="https://img.shields.io/badge/Language-Pure%20Batch-4EAA25?style=for-the-badge&logo=gnubash&logoColor=white" alt="Batch" />
  <img src="https://img.shields.io/badge/Status-Deprecated-orange?style=for-the-badge" alt="Deprecated" />
</p>

---

## 👻 About OpenGhast (Legacy Batch Edition)

**OpenGhast** is an open-source, low-latency network optimizer for Windows written in 100% native Batch script.

Built as a lightweight, transparent, and completely free alternative to Ghast.io, OpenGhast tunes Windows TCP/IP networking, MMCSS system responsiveness and process priority without requiring external runtimes, PowerShell dependencies, or background resource overhead.

Archived legacy releases (`1.0`, `1.1`, `1.2`, `1.2.1`) are preserved under `releases/`.

---

## 🔨 Installation (Legacy)

1. Download **`OpenGhast.bat`** from this `old` branch (update checking is disabled).
2. Right-click **`OpenGhast.bat`** and select **Run as administrator**.
3. Customize your network profiles or press **`[S]`** to immediately start optimizing services.

---

## 🖥️ Interface Preview

<p align="center">
  <img alt="OpenGhast Interface" src="files/menu.png" />
</p>

---

## 📄 License

This project is licensed under the **Common Public Attribution License 1.0 (CPAL-1.0)**.
See the [LICENSE](LICENSE) file for details.
