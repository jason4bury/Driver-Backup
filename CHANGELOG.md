# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), with versions numbered
`<major>.<minor>` and a two-digit minor (v1.00, v1.01 ... v1.10) to match the release folder names.

## [Unreleased]

## [1.07] - 2026-12-27

### Changed
- **Help** has a new look, like Download Queue Board's: buttons along the top for each topic (Getting started, Backing up, Restoring and More), a big title for the page, headings in the app's colour, and lists with bullets and numbers so the steps are easier to follow. The wording is the same, just grouped into pages.

## [1.06] - 2026-12-26
### Changed
- Easier-to-see scrollbars in the light look: the scrollbar handle is now a darker shade, so it stands out from the window behind it. The dark look is unchanged.

## [1.05] - 2026-12-26
### Changed
- When something goes wrong quietly behind the scenes (for example a backup whose list of drivers can't be read), it's now written to the log, so it's easier to find out why. Nothing else changes in how the app works.

## [1.04] - 2026-12-25

### Added
- **Clear** button beside the find box on the This PC tab (Esc does the same).

## [1.03] - 2026-12-13

### Changed
- Choosing a folder now opens Windows' own Explorer-style folder window (Quick access, search, New folder and a Select Folder button) instead of the old "Browse For Folder" tree. It still opens on the folder already set, or the nearest one above it that still exists.

## [1.02] - 2026-12-07

### Fixed
- The taskbar and title bar icon is sharp and full size: Windows now gets every size of the icon, not just the small one.

## [1.01] - 2026-12-04

### Changed
- Help uses the tab's real name (Backups and restoring) and names Look again, Tick all and Tick none.

## [1.00] - 2026-11-30
First release.

### Added
- The drivers on this PC that aren't part of Windows, named after their devices, with maker, kind, version and date; search.
- Back up the ticked drivers (one permission prompt), each in its own folder, with drivers.csv, drivers.json and How to restore.txt.
- Backups tab: compare a backup with this PC (not on this PC, older, same, newer) and restore the ticked drivers (one permission prompt); open backups from anywhere; delete to the Recycle Bin.
- Light and dark looks, Help and an About box.
