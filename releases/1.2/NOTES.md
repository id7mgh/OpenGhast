# OpenGhast 1.2 (1.2)

Published: 2026-11-14T14:19:29Z

## Changes

- Backs up your original settings for easy rollback.
- More control over Latency, Responsiveness, Packets Delay, Network Priority, and TCP Auto-Tuning.
- Added Path MTU, congestion provider, and NIC power-saving options.
- Presets can be imported/exported (JSON or INI), with new Responsive, Balanced, and Delayed defaults.
- Can now start with Windows.

## Fixes

- Fixed a menu crash and a border misalignment.
- Fixed rollback and preset selection bugs.
- Improved update checking.
- Old 1.1 configs upgrade without losing settings.
- Sped up startup, menu navigation, setting changes, and offline update checks.
- Removed PowerShell from startup, settings, and built-in presets, and isolated background runs so the console font stays unchanged.
