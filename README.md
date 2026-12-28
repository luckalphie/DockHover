# DockHover

[简体中文](README.zh-CN.md)

## Overview

![DockHover overview](docs/images/overview.jpg)

DockHover is a macOS menu bar utility that turns the Dock into a window overview and adds a fast Window Switcher (Cmd+Tab). Hover a Dock icon to preview and focus windows across desktops and displays; the optional Launcher, Desktop Indicator, System Monitor, and Clipboard History are all reachable from the same menu bar. Window titles and images stay in memory and are never uploaded.

- [Window Preview](#window-preview) — Preview and focus windows from every desktop and display.
- [Window Switcher](#window-switcher) — Cycle recent windows in a list or thumbnail grid.
- [Launcher](#launcher) — Open a searchable full-screen app grid from the Dock.
- [Desktop Indicator](#desktop-indicator) — See and switch desktops from the menu bar or bottom-right badges.
- [System Monitor](#system-monitor) — Read CPU, memory, temperature, and network speed in the menu bar.
- [Clipboard History](#clipboard-history) — Search, favorite, and restore copied plain text.

## Features

### Window Preview

![Window Preview](docs/images/preview-hero-en.jpg)

Hover a running app in the Dock to see every window as a titled, aspect-fit thumbnail. Click a card to focus that exact window, or use the hover controls to minimize, restore, or close it without quitting the app.

- **Every desktop and display**: Windows on other desktops and displays are included and labeled (`Desktop N` / `Display N`); large window sets load page by page.
- **Card layout and ordering**: Windows 11 style horizontal cards, up to six per page; drag to reorder and the order is saved per app.
- **Readable browser titles**: Chrome / Chrome Canary / Beta / Dev titles appear as “Profile - Page”, dropping the product suffix for a single profile. Display only — window matching still uses the original title.
- **Safe close and low permissions**: Closing waits for the window to disappear before removing its card (spinner while closing, message if a prompt keeps it open). The preview UI opens without permissions; with Accessibility access alone, window titles still switch windows.

### Window Switcher

![Window Switcher](docs/images/switcher-en.jpg)

Hold Command and press Tab to cycle eligible windows in recent-use order; add Shift to reverse, release Command to switch, or press Escape to cancel. Enable it independently in Settings.

- **List and thumbnail modes**: Thumbnail mode by default; only the visible page loads screenshots, with a compact text list available in Settings.
- **Stable session**: The first Tab fixes the display under the pointer and the ordering for that session; closed windows drop out and new windows join the next session.
- **Opt-in scope**: Defaults to the current desktop on that display; other displays and other desktops can be enabled separately.
- **Consistent titles**: Chrome window titles use the same profile-first format as the preview.

### Launcher

![Launcher](docs/images/launcher-en.jpg)

A bundled helper app, DockHover Launcher, adds a Dock icon that opens a full-screen app grid with search, folders, and drag-and-drop arrangement.

- **Keepable Dock icon**: Can be kept in the Dock and dragged to any position.
- **Full-screen app grid**: Search apps, organize them into folders, and arrange by dragging.
- **Configurable**: Grid scope, shortcut, refresh, default arrangement, and hidden apps are set in the Launcher Settings tab.

### Desktop Indicator

![Desktop Indicator](docs/images/indicator-en.jpg)

The optional Desktop Indicator numbers each display's desktops independently in the menu bar and optional bottom-right badges; click a desktop to switch with the native animation when possible.

- **Two locations**: The menu bar item follows the display under the pointer; bottom-right badges appear on every display's normal desktops. Both can be enabled at once.
- **Full-screen aware**: The menu bar keeps the last desktop number during full screen; bottom-right badges hide in full screen or when the Dock auto-hides.
- **Animated switching**: Selecting a desktop requests a native animated switch through a window on it, falling back to direct switching for empty or unconfirmed desktops.

### System Monitor

![System Monitor](docs/images/metrics-en.jpg)

A separate menu bar item refreshes every second with CPU usage, memory, temperature, and network speed in a two-line layout; clicking it opens Memory and Network ranking panels.

- **Configurable metrics**: Choose which metrics to show and switch memory between a percentage and used/total.
- **Ranking panels**: Memory groups helper processes under their responsible app; Network sums all processes of the same app and sorts by total rate.
- **Private and quiet**: Off by default, needs no extra permissions, counts physical network interfaces only (excluding VPN tunnels), and pauses sampling on sleep.

### Clipboard History

![Clipboard History](docs/images/clipboard-en.jpg)

A separate menu bar icon records recently copied plain text (up to 100 items, stored locally) and copied images (10 by default, configurable), with search, Recent, Favorites and Images tabs, and click-to-copy.

- **Quick actions**: Right-click to favorite or delete (five-second undo); ⌘F favorites the selection and ⌘⌫ deletes it. Images live in their own list with click-to-copy, right-click delete and clear, and no favorites.
- **Privacy filters**: DockHover skips recognized sensitive pasteboard types. Plain text passwords may still be recorded. Ignored apps are inferred from foreground activity and cannot cover every background copy; maximum item length and ignored apps are configurable.
- **Easy browsing**: The panel grows up to half the screen height, hovering a long item shows its full text, and every reopen returns to Recent.

## Documentation

- [Architecture and code structure](docs/ARCHITECTURE.md)
- [Window thumbnails and Stage Manager](docs/THUMBNAILS.md)
- [App adaptation and providers](docs/APP_ADAPTATION.md)
- [Build, test, and release](docs/BUILD.md)
- [Permissions, privacy, and limitations](docs/PRIVACY_AND_LIMITATIONS.md)
- [Acceptance checklist](docs/CHECKLIST.md)

## Current scope

Window tiling, modifier-key drag resizing, music and calendar panels, drag-and-drop activation, automatic background update checks, and browser-tab-level previews are not implemented.

## License

DockHover is licensed under the [GNU General Public License v3.0](LICENSE). Copyright (C) 2026 luckalphie.
