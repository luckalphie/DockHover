# Permissions, privacy, and limitations

## Permissions

**Accessibility** lets DockHover identify Dock items, observe windows and perform actions. **Screen Recording** provides window images without audio. Keyboard events are not saved. Full-screen screen-sharing and remote-desktop sessions pass Cmd+Tab through to macOS, including while their full-screen status is unknown. Other full-screen apps remain eligible. See [secure input limitations](#secure-input-and-switcher-limitations).

## Privacy and data handling

| Data / capability | Handling |
|---|---|
| Window titles and thumbnails | Kept in memory for preview and switcher; never uploaded or saved to disk. Excluded apps are skipped. |
| Keyboard input | Not saved. |
| Thumbnail cache | Shared in-memory history of up to 60 images, including corrected previews, or 80 MiB, whichever comes first; cleared on lock, sleep, pause, disabling caching, changing exclusions, or losing permission. Images do not expire on a timer. |
| Clipboard History | Recently copied plain text (up to 100 items) stored in `clipboard.json` and copied images (10 by default, configurable) saved as PNG files under `Application Support/DockHover/ClipboardImages/`, all local. DockHover skips recognized sensitive pasteboard types. Plain text passwords may still be recorded. Ignored apps are inferred from foreground activity and cannot cover every background copy. |
| System Monitor | Reads CPU, memory, process list, and network statistics locally; needs no extra permission, sends no data, and writes nothing to disk. Sampling stops when the monitor is off. |
| Updates | Manual checks contact GitHub Releases through Sparkle. |

Hover previews and the switcher reuse both normal and perspective-corrected images without a badge. When a window returns to the foreground, DockHover tries to replace a corrected image with a normal capture. Both panels reuse images until the window changes size or a newer capture is available. Minimized windows only show existing images. With **Settings → Window Preview → Cache foreground window images** enabled, clicks and app or focus changes refresh the focused window after activity settles. Window creation and resize events can also trigger background capture of visible windows with missing or mismatched images. Turning caching off clears history. The switcher can still capture on demand. A key event can mark a cached window for refresh without storing typed text or starting a capture. Blank captures can retry after a confirmed foreground click, activation, restore or a size change. Blank captures also allow an on-demand retry after 120 seconds with Stage Manager on or 10 seconds with it off. Temporary errors allow another attempt on demand after 30 seconds. Turning Stage Manager off clears these failures and schedules missing or corrected previews for recovery when background caching is enabled. Protected windows drop their cached image. Cache metrics aggregate duration, direct hits, fallback, blocked lookups and misses. Foreground diagnostics may include process and window IDs, triggers and results. See [thumbnail policy](THUMBNAILS.md).

Hover detection first uses the system hit-test result, then falls back to Dock accessibility elements and icon geometry. A mouse transit area between the Dock and preview panel keeps the panel open while the pointer moves slowly toward it.

Closing a window may trigger the owning app's unsaved-changes dialog. DockHover leaves that dialog to the app.

## Secure input and switcher limitations

When a secure text field (for example a login page password box) is focused, macOS enables Secure Event Input and filters `keyDown` events from global event taps. DockHover does not disable the system Cmd+Tab symbolic hotkey through a private API or register a Carbon takeover hotkey. As a result, during secure input:

- Cmd+Tab may open the system switcher instead of DockHover.
- If a DockHover switcher session is already open, arrow keys and Escape fall back to best-effort polling of `CGEventSource.keyState`, which may still not work in some secure-input apps (such as some login windows).

A complete takeover requires calling the private SkyLight API `CGSSetSymbolicHotKeyEnabled` to temporarily disable the system Cmd+Tab symbolic hotkey, then registering a global hotkey with Carbon `RegisterEventHotKey`. DockHover deliberately avoids that private API, so the limitation is documented here rather than worked around.

## Stage Manager and window state

DockHover captures windows independently with ScreenCaptureKit. It uses the first successful normal capture, then a stored thumbnail, then a perspective-corrected Stage Manager proxy, and finally shows an unavailable message. Perspective correction estimates the window edges from transparency and uses Vision as a fallback for known proxies. If an inactive app does not expose windows through Accessibility, DockHover uses the presented window surfaces from ScreenCaptureKit and Stage Manager to populate the preview. Corrected images can have less detail than normal captures. Blank and corrected frames cannot replace normal images in history.

Accessibility supplies the window list. Capture and desktop information supply thumbnails and locations for those windows. Previously confirmed windows on other desktops are retained while their accessibility elements remain valid. Window numbers take priority when matching previews.

Windows merged into a macOS tab group appear as one preview. The selected tab represents the group, while separate windows remain available individually.

Minimized windows remain in the list so they can be restored. A cached frame is labeled "Last Preview"; a window that was never captured shows "Window Minimized". The panel releases its session images on dismissal, so reopening the panel does not guarantee a minimized-window frame. Capture failures are likewise distinguished from a cached preview.

Stage Manager switching, cross-desktop moves, full-screen windows, special apps, Dock magnification, and autohide still require hands-on verification. Passing aspect-ratio tests does not replace those checks. See [the acceptance checklist](CHECKLIST.md).
