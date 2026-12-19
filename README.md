# DockHover

[简体中文](README.zh-CN.md)

Hover over a running app in the macOS Dock to preview its windows, then click a thumbnail to switch to that exact window. DockHover is a native Swift, AppKit, and SwiftUI menu bar utility built for macOS 27 and Apple Silicon. The source deployment target is macOS 14, but compatibility across all 14+ releases has not yet been verified.

## Features

- Hover a running Dock icon to see window titles and thumbnails. Click a thumbnail to focus that window.
- Close, minimize, and restore windows without terminating the owning process.
- Windows 11 style horizontal cards, with up to six windows per page based on the available screen width.
- Each card shows the app icon, window title, and an aspect-fit thumbnail. Hovering reveals minimize, restore, and close controls.
- Includes windows from the current desktop, other desktops, and other displays. Displays are numbered from left to right. Windows on another display use a muted card labeled "Display N"; windows on another desktop of the same display are labeled "Desktop N".
- Windows of the same app stay in creation order; focusing a window does not reshuffle the cards.
- Independent window capture preserves the aspect ratio of landscape, portrait, and ultra-wide windows.
- Configure hover delay, thumbnail width, excluded apps, and launch at login.
- Switch between English and Simplified Chinese from the menu bar; the default follows the system language.
- Optional Command+Tab window switcher: hold Command and press Tab to cycle through every window in most-recently-used order, add Shift to go backward, release Command to switch, or press Escape to cancel. It can be enabled independently of hover preview from the settings sidebar.
- The switcher defaults to a compact text list (app name and window title) and can be switched to a thumbnail grid in Settings; two opt-in switches let it include windows from other displays or other desktops (both off by default); it only yields to the system switcher during full-screen Screen Sharing sessions. During secure input (e.g. a login password field), macOS filters global keyboard events, so some switcher shortcuts and arrow-key navigation may not respond (see [Secure input and switcher limitations](#secure-input-and-switcher-limitations)).
- Window admission uses the same rules as hover preview, but the switcher lists only windows on the current desktop; hover preview still includes other displays and desktops. Focus changes are confirmed through per-app Accessibility observers before the MRU order is updated.
- Optional desktop indicator: shows the current desktop number in the menu bar. Each display numbers its own desktops independently and the indicator follows the display under the pointer; when a full-screen app is active it keeps the last desktop number; clicking the number lists desktops with the running app icons on each, and clicking a desktop switches to it. Switching activates a window on the target desktop to trigger the native sliding animation; empty desktops switch instantly (also noted in Settings and About).
- Pause, resume, open settings, and quit from the menu bar.
- Check for updates from the menu bar. Sparkle downloads, verifies, and installs signed releases.
- The preview UI can be opened without permissions. With Accessibility access alone, window titles can still be used to switch windows.

## Build

Run `sh scripts/build-app.sh` in the project directory to create `dist/DockHover.app`. The script builds an arm64 binary with the currently selected Xcode toolchain and does not change the SDK.

The default version is `2.2.0`. Override it with `DOCKHOVER_VERSION=2.2.1`. DockHover uses semantic three-part versions: increment the second number for a new feature, for example `1.0.0 → 1.1.0`, and the third number for a bug fix, for example `1.0.0 → 1.0.1`.

To publish a Sparkle update, build the target version and run `sh scripts/prepare-update.sh`. The script creates a ZIP and `appcast.xml` in `dist/update-<version>/`. Upload both files to the GitHub Release `v<version>`. The app reads `appcast.xml` from the latest release. Automatic checks are disabled; choose **Check for Updates…** from the menu bar to start one. Update signing reuses the local `cn.webhub.updates` Sparkle key. Back up that key: losing it prevents signing updates for existing installations.

Double-click the app to launch it, or move it to Applications. DockHover does not occupy a Dock icon; its entry point is in the menu bar. The first launch opens the permissions pane. After granting access, hover a running app in the Dock to preview its windows. The preview also works while the settings window stays open. If screen recording does not take effect immediately, quit and reopen DockHover.

Bundles use a fixed ad hoc designated requirement so app updates keep the same macOS identity, and they are not Developer ID signed or notarized. They are intended for local development and testing.

Run `sh scripts/test.sh` for Swift Testing. The tests do not request permissions, control other apps, or capture the screen.

Diagnostics are available with `dist/DockHover.app/Contents/MacOS/DockHover --diagnose`. The command reports the system version and permission status, and never prints window titles, screenshots, or user data.

## Permissions and privacy

**Accessibility** is used to identify Dock items, enumerate or operate windows, and — when the window switcher is enabled — to intercept Command+Tab and focus the selected window. **Screen recording** is used to generate window thumbnails; audio is not captured. Global event monitors dismiss the preview on Escape or an outside click and do not store keystrokes. The switcher event tap only watches Command+Tab, Command+Shift+Tab, Escape, and arrow keys; other keystrokes pass through untouched. Only full-screen Screen Sharing sessions release the event back to the system. During secure input (e.g. a login password field), macOS filters key-down events from the tap; see the limitations below.

DockHover loads a thumbnail once per visible window in each hover session. If ScreenCaptureKit reports an internal capture error, DockHover uses a cached frame or tries a fallback capture once for a verified window. Turning pages reuses existing thumbnails and loads windows that appear for the first time. With **Cache foreground windows** enabled, DockHover also captures the focused window after it settles and refreshes it at most once every 15 seconds between previews. This cache stays in memory, up to 30 windows or 40 MB, and is cleared on lock, sleep, pause, permission revocation, or when the setting is disabled. Excluded apps are skipped. Images and titles are never uploaded or saved to disk. Apart from GitHub Releases access when the user manually checks for updates, DockHover has no networking, telemetry, or account system. Settings are stored in the macOS user preferences system.

Hover detection first uses the system hit-test result, then falls back to Dock accessibility elements and icon geometry. A mouse transit area between the Dock and preview panel keeps the panel open while the pointer moves slowly toward it.

Closing a window may trigger the owning app's unsaved-changes dialog. DockHover leaves that dialog to the app.

## Secure input and switcher limitations

When a secure text field (for example a login page password box) is focused, macOS enables Secure Event Input and filters `keyDown` events from global event taps. DockHover uses public APIs only, so it does not disable the system Command+Tab symbolic hotkey through a private API or register a Carbon takeover hotkey. As a result, during secure input:

- Command+Tab may open the system switcher instead of DockHover.
- If a DockHover switcher session is already open, arrow keys and Escape fall back to best-effort polling of `CGEventSource.keyState`, which may still not work in some secure-input apps (such as some login windows).

A complete takeover requires calling the private SkyLight API `CGSSetSymbolicHotKeyEnabled` to temporarily disable the system ⌘Tab symbolic hotkey, then registering a global hotkey with Carbon `RegisterEventHotKey` (the approach used by AltTab). DockHover deliberately avoids that private API, so the limitation is documented here rather than worked around.

## Stage Manager and window state

DockHover captures windows independently with ScreenCaptureKit. It uses the first successful normal capture, then a stored thumbnail, then a perspective-corrected Stage Manager proxy, and finally shows an unavailable message. Perspective correction estimates the window edges from transparency and uses Vision as a fallback for known proxies. If an inactive app does not expose windows through Accessibility, DockHover uses the presented window surfaces from ScreenCaptureKit and Stage Manager to populate the preview. Corrected images can have less detail than normal captures. The foreground cache can be disabled in General settings.

Accessibility supplies the window list. Capture and desktop information supply thumbnails and locations for those windows. Previously confirmed windows on other desktops are retained while their accessibility elements remain valid. Window numbers take priority when matching previews.

Windows merged into a macOS tab group appear as one preview. The selected tab represents the group, while separate windows remain available individually.

Minimized windows remain in the list so they can be restored. A cached frame is labeled "Last Preview"; a window that was never captured shows "Window Minimized". The cache does not survive a panel session, so reopening the panel does not guarantee a minimized-window frame. Capture failures are likewise distinguished from a cached preview.

Stage Manager switching, cross-desktop moves, full-screen windows, special apps, Dock magnification, and autohide still require hands-on verification. Passing aspect-ratio tests does not replace those checks. See [the acceptance checklist](docs/CHECKLIST.md).

## Current scope

Window tiling, modifier-key drag resizing, music and calendar panels, drag-and-drop activation, automatic background update checks, and browser-tab-level previews are not implemented.

DockHover is an independent project and is not affiliated with or endorsed by HyperDock or Apple.
