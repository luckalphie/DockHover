# DockHover

[简体中文](README.zh-CN.md)

![DockHover window preview](docs/images/preview-hero-en.jpg)

Hover over a running app in the macOS Dock to preview its windows, then click a thumbnail to switch to that exact window. DockHover is a native Swift, AppKit, and SwiftUI menu bar utility built for macOS 27 and Apple Silicon. The source deployment target is macOS 14, but compatibility across all 14+ releases has not yet been verified.

## Features

- Hover a running Dock icon to see window titles and thumbnails. Click a thumbnail to focus that window.
- Close, minimize, and restore windows without terminating the owning process.
- Windows 11 style horizontal cards, with up to six windows per page based on the available screen width.
- Each card shows the app icon, window title, and an aspect-fit thumbnail. Hovering reveals minimize, restore, and close controls.
- Includes windows from the current desktop, other desktops, and other displays. Displays are numbered from left to right. Windows on another display use a muted card labeled "Display N"; windows on another desktop of the same display are labeled "Desktop N".
- Windows of the same app default to creation order and stay in place when focus changes; drag cards to reorder them, and the order is saved per app.
- Chrome / Chrome Canary / Beta / Dev window titles are shown as “Profile - Page”. Display only: window matching still uses the original title.
- After a close request, DockHover waits for the window to disappear before removing its card. The closing card shows a spinner; if the window remains (for example, an unsaved-changes prompt), the card stays and a short message appears.
- Independent window capture preserves the aspect ratio of landscape, portrait, and ultra-wide windows.
- Configure hover delay, thumbnail width, excluded apps, and launch at login.
- Choose English, Simplified Chinese or the system language in **Settings → General**.
- Enable Command+Tab independently in Settings. Hold Command and press Tab to cycle through eligible windows in recent-use order. Add Shift to reverse, release Command to switch or press Escape to cancel.
- The switcher defaults to a text list. Thumbnail mode loads only the visible page. The first Tab fixes the display under the pointer and the order for that session. Closed windows drop out. New windows appear in the next session.
- By default the switcher uses the current desktop on that display. Other displays and other desktops can be enabled separately. Hover previews include both. Full-screen apps do not consume desktop numbers.
- Optional launcher: a separate helper app (DockHover Launcher) is bundled with DockHover; when enabled it shows a Dock icon that can be kept and dragged to any position, and clicking it opens a full-screen app grid. It uses a non-activating panel with all-stage compatibility for Stage Manager with search, folders and drag-and-drop arrangement. Grid display area, shortcut, refresh, default arrangement and hidden apps are configured in the Launcher settings tab.
- The optional desktop indicator numbers each display independently; its menu bar item keeps the last desktop number during full screen. It shows in the menu bar by default, with the menu bar item following the pointer’s display; Settings controls the menu bar and bottom-right locations separately. The bottom-right location puts an optional rounded badge on each display's normal desktops, each showing its own number and level with the bottom Dock. The badge uses a black background at 70% transparency with a very subtle rounded border; its number is opaque white with a black outline. It sits at the desktop background level, behind windows and desktop icons, and hides during a full-screen app and when the Dock is set to hide automatically. Both locations can be shown at once. Select a desktop to request a native animated switch through a window on it. Empty desktops and unconfirmed switches use direct switching.
- Optional system monitor: a separate menu bar item shows CPU usage, memory usage, CPU temperature and network upload/download speed in a two-line layout; clicking it opens Memory and Network ranking panels. Settings choose which metrics are shown and whether memory is displayed as a percentage or as used/total. Off by default.
- Optional clipboard history: a separate menu bar icon records recently copied plain text (up to 100 items, stored locally), with search and tabs for Recent and Favorites (the Favorites tab shows a count). Right-click an item to favorite or delete (undo within 5 seconds); ⌘F favorites or unfavorites the selected item and ⌘⌫ deletes it; favorites stay in the clipboard list and dedupe separately. Hover a long item to see its full text; settings let you configure the maximum length per item (longer text is not recorded) and ignored apps; click-to-copy; passwords and concealed pasteboard content are skipped automatically. The panel can grow to half the screen height, and every reopen returns to the Recent history tab.
- Pause, resume, open settings, and quit from the menu bar.
- Check for updates from the menu bar. Sparkle downloads, verifies, and installs signed releases.
- The preview UI can be opened without permissions. With Accessibility access alone, window titles can still be used to switch windows.

## Feature guide

### Window preview

![Window preview](docs/images/preview-hero-en.jpg)

Hover a running Dock icon to see every window as a titled, aspect-fit thumbnail. Click a thumbnail to focus that exact window, or use the controls revealed on hover to close, minimize, or restore it without quitting the app. Cards follow a Windows 11 style horizontal layout with up to six windows per page. The preview includes windows from the current desktop, other desktops, and other displays, with non-current locations shown on muted, labeled cards. Drag cards to set a per-app window order that is restored on the next preview; new windows are appended. Chrome-family window titles show the profile name before the page title, dropping the trailing product name for a single profile; this is display only and window matching still uses the original title. After a close request, DockHover waits for the window to disappear before removing its card: closing cards show a spinner, and a card stays with a short message if the window remains (for example, an unsaved-changes prompt). The interface opens without permissions; with Accessibility access alone, window titles can still be used to switch.

### Command+Tab switcher

![Command+Tab switcher](docs/images/switcher-en.jpg)

Hold Command and press Tab to cycle eligible windows in recent-use order; add Shift to reverse, release Command to switch, or press Escape to cancel. The switcher defaults to a compact text list, while thumbnail mode loads only the visible page. The first Tab fixes the pointer's display and the ordering for that session; closed windows drop out and new windows join the next session. Other displays and other desktops are opt-in. The list scroll bar appears only while scrolling and sits close to the panel's right edge. Chrome window titles use the same profile-first format in the switcher. See [secure input limitations](#secure-input-and-switcher-limitations) for cases where the system switcher may take over.

### Launcher

![Launcher](docs/images/launcher-en.jpg)

The bundled DockHover Launcher helper app adds a Dock icon you can keep and drag anywhere. Clicking it opens a full-screen app grid built on a non-activating panel with all-stage compatibility for Stage Manager. Search, folders, and drag-and-drop arrangement are supported. Grid scope, shortcut, refresh, default arrangement, and hidden apps are configured in the Launcher settings tab.

### Desktop indicator

![Desktop indicator](docs/images/indicator-en.jpg)

The optional desktop indicator numbers each display's desktops independently, and its menu bar item keeps the last desktop number while an app is full screen. It shows the current desktop number in the menu bar by default; click that number to view and switch desktops. Because macOS mirrors menu bar items globally, there is one menu bar indicator, showing the number of the display under the pointer. **Settings → Desktop indicator → Display** controls the menu bar and bottom-right locations separately. With the bottom-right location enabled, every display shows its own fixed rounded number badge on normal desktops, 18pt from the right edge and vertically centered with a visible bottom Dock. The badge uses a black background at 70% transparency (30% opacity) with a very subtle rounded border; its number is opaque white with a black outline. The badge window sits at the desktop background level, behind normal windows and desktop icons, and ignores clicks so it never covers or blocks content. The badge appears only while that display is on a normal desktop and the Dock is set to stay visible; it hides during a full-screen app or when the Dock is set to hide automatically. Both locations can be enabled at the same time. Badge images are pre-rendered and cached for every desktop number, then reused when switching; the menu bar image regenerates when the app appearance changes. Selecting a desktop first activates a window on it to request a native animated switch; empty desktops or unconfirmed switches fall back to direct switching. Full-screen apps do not consume a desktop number.

### System monitor

![System monitor](docs/images/metrics-en.jpg)

A separate menu bar item refreshes every second and shows CPU usage, memory, temperature and network upload/download speed in a two-line layout, with vertical separators between blocks. The network block uses the same font size as the CPU / MEM / SEN labels on both lines and reserves a fixed width, so digit changes do not shift the menu bar. **Settings → System monitor** chooses which metrics are shown and switches memory between a percentage and used/total. Network speed covers physical network interfaces (en*) only and excludes VPN tunnels; temperature is the average of the Apple SMC CPU temperature sensors. The feature is off by default, requires no extra permissions, and sends no data anywhere.

Clicking the menu bar item opens a dropdown panel with two tabs, Memory and Network. Memory ranks apps by total physical footprint, grouping every helper process under its responsible app, with each row's background bar sized by that app's share of the list maximum (up to 70% of the row width). Network ranks apps by network speed: each second it runs `nettop -L 1 -x -n -P -t external` for a per-process cumulative byte CSV snapshot, subtracts the previous snapshot and divides by the interval (`bytes_in` is download, `bytes_out` is upload; external non-loopback interfaces only), then sums all processes of the same app and sorts by total rate. The system monitor list keeps up to 25 apps; apps with no speed this round stay in the list (zero rate) and move to the bottom instead of being removed. The footer has a gear settings button and a power button to turn the monitor off.

Resource use: sampling timers only exist while system monitor is enabled, and stop when it is off; disabling a metric skips its sampling (e.g. no SMC reads when temperature is hidden). The panel refreshes ranking only while open: the Memory tab samples every 2 seconds, and nettop is started only when the Network tab is active. Memory ranking sorts first and only caches icons for the top 25 apps. Sampling pauses on sleep and rebuilds baselines after wake.

### Clipboard history

![Clipboard history](docs/images/clipboard-en.jpg)

A separate menu bar icon records recently copied plain text (up to 100 items, stored locally). Search the list and switch between the Recent and Favorites tabs at the top (the Favorites tab shows a count); right-click to favorite or delete (with a five-second undo), and use ⌘F / ⌘⌫ on the selection. The panel height grows with the item count up to half the screen height, and every reopen returns to the Recent history tab. Hover a long item to read its full text. Settings control the maximum length per item and ignored apps; passwords and concealed pasteboard content are skipped automatically. Click any item to copy it back.

### Menu bar

![Menu bar](docs/images/menubar-en.jpg)

One menu toggles each feature, opens the launcher, shows settings, checks for signed updates via Sparkle, and offers About, pause/resume, and quit. DockHover itself has no Dock icon; the menu bar is the entry point.

## Build

Run `sh scripts/build-app.sh` in the project directory to create `dist/DockHover.app`. The script builds an arm64 binary with the currently selected Xcode toolchain and does not change the SDK. After packaging, if DockHover is running, the script quits the old instance and reopens the new app automatically.

The build reads `CFBundleShortVersionString` from `Resources/Info.plist`. Set `DOCKHOVER_VERSION` to override it for a build. Increment the minor version for features and the patch version for fixes. Packaging requires matching English and Chinese resources in the SwiftPM bundle.

To publish a Sparkle update, build the target version and run `sh scripts/prepare-update.sh`. The script creates a ZIP and `appcast.xml` in `dist/update-<version>/`. Upload both files to the GitHub Release `v<version>`. The app reads `appcast.xml` from the latest release. Automatic checks are disabled; choose **Check for Updates…** from the menu bar to start one. Update signing reuses the local `cn.webhub.updates` Sparkle key. Back up that key: losing it prevents signing updates for existing installations.

Double-click the app to launch it, or move it to Applications. DockHover does not occupy a Dock icon; its entry point is in the menu bar. The first launch opens the permissions pane. After granting access, hover a running app in the Dock to preview its windows. The preview also works while the settings window stays open. If screen recording does not take effect immediately, quit and reopen DockHover.

Bundles use a fixed ad hoc designated requirement so app updates keep the same macOS identity, and they are not Developer ID signed or notarized. They are intended for local development and testing.

Run `sh scripts/test.sh` for Swift Testing. The tests do not request permissions, control other apps, or capture the screen.

Diagnostics are available with `dist/DockHover.app/Contents/MacOS/DockHover --diagnose`. The command reports the system version and permission status, and never prints window titles, screenshots, or user data.

## Permissions and privacy

**Accessibility** lets DockHover identify Dock items, observe windows and perform actions. **Screen Recording** provides window images without audio. Keyboard events are not saved. Full-screen screen-sharing and remote-desktop sessions pass Command+Tab through to macOS, including while their full-screen status is unknown. Other full-screen apps remain eligible. See [secure input limitations](#secure-input-and-switcher-limitations). System monitor reads CPU, memory, the process list, and network statistics locally; it needs no extra permission, sends no data, and writes nothing to disk; sampling stops when the monitor is off.

Hover previews keep one result per window for the session, including when paging. **Settings → Window preview → Cache foreground window images** captures a settled foreground window between previews. A stable window is refreshed at most once every 15 seconds. Hover and switcher share an in-memory history of up to 30 normal images or 40 MiB, whichever comes first. Reuse does not reset the 60-second freshness timer. Locking, sleeping, pausing, disabling caching, changing exclusions or losing permission clears history. The switcher can still capture on demand when foreground caching is off. Excluded apps are skipped. Images and titles are never uploaded or saved to disk. GitHub Releases is contacted for manual updates.

Hover detection first uses the system hit-test result, then falls back to Dock accessibility elements and icon geometry. A mouse transit area between the Dock and preview panel keeps the panel open while the pointer moves slowly toward it.

Closing a window may trigger the owning app's unsaved-changes dialog. DockHover leaves that dialog to the app.

## Secure input and switcher limitations

When a secure text field (for example a login page password box) is focused, macOS enables Secure Event Input and filters `keyDown` events from global event taps. DockHover does not disable the system Command+Tab symbolic hotkey through a private API or register a Carbon takeover hotkey. As a result, during secure input:

- Command+Tab may open the system switcher instead of DockHover.
- If a DockHover switcher session is already open, arrow keys and Escape fall back to best-effort polling of `CGEventSource.keyState`, which may still not work in some secure-input apps (such as some login windows).

A complete takeover requires calling the private SkyLight API `CGSSetSymbolicHotKeyEnabled` to temporarily disable the system ⌘Tab symbolic hotkey, then registering a global hotkey with Carbon `RegisterEventHotKey`. DockHover deliberately avoids that private API, so the limitation is documented here rather than worked around.

## Stage Manager and window state

DockHover captures windows independently with ScreenCaptureKit. It uses the first successful normal capture, then a stored thumbnail, then a perspective-corrected Stage Manager proxy, and finally shows an unavailable message. Perspective correction estimates the window edges from transparency and uses Vision as a fallback for known proxies. If an inactive app does not expose windows through Accessibility, DockHover uses the presented window surfaces from ScreenCaptureKit and Stage Manager to populate the preview. Corrected images can have less detail than normal captures. Blank and corrected frames cannot replace normal images in history.

Accessibility supplies the window list. Capture and desktop information supply thumbnails and locations for those windows. Previously confirmed windows on other desktops are retained while their accessibility elements remain valid. Window numbers take priority when matching previews.

Windows merged into a macOS tab group appear as one preview. The selected tab represents the group, while separate windows remain available individually.

Minimized windows remain in the list so they can be restored. A cached frame is labeled "Last Preview"; a window that was never captured shows "Window Minimized". The panel releases its session images on dismissal, so reopening the panel does not guarantee a minimized-window frame. Capture failures are likewise distinguished from a cached preview.

Stage Manager switching, cross-desktop moves, full-screen windows, special apps, Dock magnification, and autohide still require hands-on verification. Passing aspect-ratio tests does not replace those checks. See [the acceptance checklist](docs/CHECKLIST.md).

## Current scope

Window tiling, modifier-key drag resizing, music and calendar panels, drag-and-drop activation, automatic background update checks, and browser-tab-level previews are not implemented.


