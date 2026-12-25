<p align="center">
  <img src="assets/Driver-Backup.png" alt="Driver Backup icon" width="128">
</p>

# Driver Backup

Back up your PC's drivers and put them back after a fresh Windows.

![Version](https://img.shields.io/badge/version-v1.04-blue) ![Platform](https://img.shields.io/badge/platform-Windows-0078D6) ![PowerShell](https://img.shields.io/badge/PowerShell-5.1-5391FE) ![Licence](https://img.shields.io/badge/licence-MIT-green) ![Last commit](https://img.shields.io/github/last-commit/jason4bury/Driver-Backup)

## ✨ Features

Driver Backup is a PowerShell/WPF tool that keeps a copy of your PC's drivers (the ones from other companies: graphics card, Wi-Fi, network, sound, printer, chipset ...) and puts them back after a fresh Windows, so there's no hunting for them on makers' websites.

- **This PC**: every driver that isn't part of Windows, named after the device using it, with its maker, kind, version and date. Drivers with no device right now (a printer that isn't plugged in) are listed too. Search by any of those (with a Clear button).
- **Back up** the ticked drivers with one Windows permission prompt. Each goes in a folder of its own inside a backup named after the PC and the date, with `drivers.csv` (opens right in Excel), `drivers.json` and `How to restore.txt`.
- **Compare a backup with this PC**: each driver says what Restore will do with it: *Not on this PC: Restore installs it*, *Older here: Restore updates it*, *Same version here: nothing to do* or *Newer here: left as it is*. The ones worth restoring are ticked.
- **Restore** the ticked drivers with one permission prompt: added to Windows and installed on matching devices. It says which need a restart and which are kept ready for a device that isn't plugged in.
- **Backups anywhere**: keep them on a USB stick or NAS, and open a backup from anywhere (even one made on another PC).
- Works without Driver Backup too: `How to restore.txt` gives the one-line `pnputil` command and the Device Manager steps.
- Light and dark looks, Help and an About box.

## 🖼️ Screenshots

![Driver Backup: the drivers on this PC](docs/screenshots/main-window.png)

Comparing a backup with this PC, ready to restore:

![Restoring from a backup](docs/screenshots/restore.png)

## 📋 Requirements

- Windows 10 or 11.
- Windows PowerShell 5.1 (built into Windows) with .NET Framework 4.7.2 or later.
- Administrator rights for backing up and restoring (Windows asks once each time). Listing and comparing don't need them.
- On Windows 10 before version 22H2, only drivers that a device is using are listed.

## 📦 Installation

1. Download `Driver-Backup-v1.04.zip` from the [latest release](../../releases/latest) and unzip it wherever you like to keep it.
2. Double-click **Driver Backup.cmd** in the unzipped folder. It makes a **Driver Backup** shortcut there and in the Start menu, and starts the tool. From then on, use the shortcut, the Start menu or a pinned taskbar button.

Nothing is installed and no Windows settings are changed. The shortcut runs the script with PowerShell's execution policy bypassed for that run only.

**From the repo:** clone it and double-click **Start Driver Backup.cmd**.

### Why no exe

Home tools used to ship as PS2EXE exes, and antivirus programs (ESET among them) kept flagging those exes as generic trojans by mistake. A plain script and a shortcut give the same one-click start without the false alarms, and you can read exactly what runs.

### Build a release

Double-click **Build.cmd** in the repo folder. It reads `build.json`, checks every script for syntax errors and that `$script:AppVersion` matches the newest `CHANGELOG.md` entry, runs PSScriptAnalyzer if it's installed, copies the release files into `..\Builds\Driver Backup v<version>\`, zips that folder for the GitHub release, refreshes `..\Builds\Driver Backup.lnk` (what the Home Launcher starts) and scans the result with ESET's command-line scanner if it's installed.

## 🚀 Usage

1. Start Driver Backup (the shortcut, the Start menu, or **Driver Backup.cmd**).
2. On **This PC**, untick any drivers you don't want and press **Back up ticked drivers**. Say yes to Windows' prompt.
3. To restore, open **Backups and restoring**, pick a backup (or **Open another backup...**), check the ticks and press **Restore ticked drivers**.

**After a fresh Windows:** copy Driver Backup and the backup folder across (or run them from a USB stick) and restore. If Windows has no internet yet, restore the network (Wi-Fi) driver first.

**Without Driver Backup**, from an administrator command prompt:

```text
pnputil /add-driver "<backup folder>\drivers\*.inf" /subdirs /install
```
## ⚙️ Configuration

**Where settings live:** everything Driver Backup stores is in `%APPDATA%\Driver Backup\`. It stays on your PC and is never inside the repo or the `Builds\` folder, so rebuilding or updating can't touch it.

- `settings.json`: where backups are kept, and the look.
- `Driver Backup.log`: what it backed up and restored, and anything that went wrong.

The backups themselves go in `Documents\Driver Backup` unless you choose another folder (**Change...** on the Backups tab).

## 📝 Changelog

See [CHANGELOG.md](CHANGELOG.md).

## 📄 Licence

[MIT](LICENSE). Copyright (c) 2026 Jason Rhodes.

Created by Jason Rhodes, built with Claude (Anthropic).
