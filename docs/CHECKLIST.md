# DockHover Acceptance Checklist

[简体中文](CHECKLIST.zh-CN.md)

## Automated verification

- Aspect fit: landscape, portrait, ultra-wide, and invalid dimensions.
- Panel layout: bottom, left, and right Dock positions, negative-coordinate secondary displays, and small screens.
- Window matching: duplicate titles, identical geometry, unique-title fallback, empty titles, and empty collections.
- Hover timing: stable delay, fast icon changes, pointer transit, Escape suppression, and state reset.
- Window Switcher MRU history: activation ordering, transition protection, and rollback.
- Cmd+Tab session state: plain Command hold, forward/backward cycling, Escape cancellation, and post-session reset.

- Verify thumbnail quality, LRU and byte limits, overlapping sleep and lock, display scope and superseded actions.
- Check localization keys and format arguments. Packaging must fail when the bundle is missing.
- Verify the corner badge preference, black background at 70% transparency with an opaque white number, black outline and very subtle rounded border, pre-rendered image cache, desktop-background window level, 18pt right margin and Dock-level alignment, independent per-display badges, and positioning on secondary displays with negative coordinates.
- Verify the clipboard panel's maximum height is half the screen height and stays within the visible area.
- Verify System Monitor CPU percentage, memory percentage and rate math, value formatting, display toggle filtering, and the two-line menu bar rendering.
- Verify System Monitor ranking: app bundle path grouping (Chrome / WeChat helper processes join the main app), memory byte formatting, and network speed delta calculation.
- Verify Chrome title formatting (multiple profiles, single-profile suffix, last separator, non-Chrome unchanged) and per-app persistence of dragged window order.

Record the results of each run before delivery.

## Manual verification

- [ ] Restore one hidden app during the first Launcher scan. Check that custom folders and other hidden apps survive a relaunch.
- [ ] Resize two windows of one app and close one immediately. Check that the other thumbnail updates and the closed card disappears.
- [ ] While closing a window in the switcher, close a second window. Check the remaining selection and cancel a save prompt to verify that the open window stays listed.
- [ ] Start with temperature disabled. Enable it, then put the Mac to sleep and wake it. Check that temperature updates resume and disabling the monitor stops sampling.

These checks require permissions. An unchecked item does not mean it passed.

- [ ] Hover previews still appear while the settings window remains open.
- [ ] The first launch only explains permissions and does not automatically request screen recording.
- [ ] Window actions are blocked without Accessibility permission, and the settings status is accurate.
- [ ] With Accessibility only, title-based previews and window switching work.
- [ ] With both permissions granted, window thumbnails appear correctly.
- [ ] Multiple windows in Finder, Safari, Chrome, and Electron apps can be switched individually.
- [ ] Duplicate-title thumbnails map one-to-one to click targets; ambiguous matches show a placeholder.
- [ ] Closing an unsaved document shows the owning app's confirmation and does not lose content.
- [ ] Minimized, restored, and closed windows do not leave stale cards visible.
- [ ] After a close request the card shows a spinner and only that card is removed once the window disappears; if the window remains (for example an unsaved-changes prompt), the card stays with a short message.
- [ ] Dragging a window card reorders windows and the order is restored on the next preview; new windows append at the end and dragging does not accidentally activate a window.
- [ ] Chrome-family titles show “Profile - Page” in both preview and switcher, a single profile has no product suffix, and non-Chrome titles are unchanged.
- [ ] The switcher text list has no extra blank space below the last row when there are only a few windows.
- [ ] Clicking the System Monitor icon once opens its panel; clicking again closes it without immediately reopening.
- [ ] Moving from an icon into the panel does not dismiss it; leaving, Escape, and outside clicks do.
- [ ] Bottom, left, and right Dock positions work with magnification and autohide enabled.
- [ ] Paging works with more windows than fit on one page, without capturing every window at once.
- [ ] Stage Manager on and off: landscape, portrait, and ultra-wide windows remain upright; sidebar proxy previews are rectified and accept lower detail.
- [ ] Switching Stage Manager sets does not mismatch thumbnails, leave persistent black images, or steal focus.
- [ ] Windows on other desktops and in full screen can be enumerated, captured, and activated.
- [ ] Mixed Retina and non-Retina displays, Dock movement between displays, and display disconnects preserve layout.
- [ ] Pause, screen lock, and sleep hide the preview and clear cached frames; the app recovers afterward.
- [ ] Revoked permissions stop capture and actions; regranting restores them.
- [ ] Launch at login agrees with the macOS login item state.
- [ ] **Check for Updates…** reads `appcast.xml` and installs a new version after signature verification.
- [ ] The menu bar icon is distinct from WindowSwitcher.
- [ ] The settings sidebar shows panes in this order: Window Preview, Window Switcher, Launcher, Desktop Indicator, System Monitor, Clipboard History, General, Permissions, About; the feature panes toggle independently and persist after relaunch.
- [ ] With the Desktop Indicator enabled, the menu bar location is on by default and shows the current desktop, updates when switching desktops, skips full-screen spaces, keeps the last desktop number while a full-screen app is active, and disappears when the indicator or menu bar option is off.
- [ ] With the bottom-right location enabled and the Dock set to stay visible, every display independently shows its own rounded number badge in the bottom-right corner on normal desktops, with an 18pt right margin and aligned with the bottom Dock, updates with that display's desktop changes, and stays visible while another display is active; the location is off by default, hides when its option, the indicator, a full-screen app, or no desktop is available, hides whenever the Dock is set to auto-hide, and never blocks pointer clicks. The black badge at 70% transparency with an opaque white number, black outline and very subtle rounded border remains legible on light and dark wallpapers; it sits behind normal windows and desktop icons, so they cover it instead of the badge covering them. Both locations can be enabled at once.
- [ ] Clicking the indicator number lists each desktop with the icons of apps running on it; with multiple displays each display numbers its own desktops independently and the indicator follows the display under the pointer.
- [ ] Clicking a desktop switches to it: desktops with a window activate that window to trigger the native sliding animation, empty desktops switch instantly; check the direct fallback if activation fails.
- [ ] With Clipboard History enabled, a separate menu bar icon appears; copying plain text is recorded and persists across relaunches (up to 100 items); the panel supports search and Recent / Favorites / Images tabs (the Favorites and Images tabs show counts); copied images are recorded in the separate Images tab (10 by default, configurable in settings, no favorites), deduplicated by content, click to copy back, right-click to delete, Clear images to wipe them; right-click an item to favorite or delete (deletion can be undone within 5 seconds); favorites stay in the clipboard list and dedupe separately; hover a long item to see its full text; ⌘F favorites and ⌘⌫ deletes the selected item; settings configure the maximum length per item and ignored apps; click-to-copy and clearing history; passwords and concealed content are skipped. The panel grows up to half the screen height, and every reopen selects the Recent history tab.
- [ ] With System Monitor enabled, a separate status bar item shows CPU, memory, temperature and network upload/download in two lines and refreshes every second; disabling a metric hides that block and its separator; memory switches between percentage and used/total; network counts physical interfaces only and excludes VPN tunnels; turning the master switch off removes the status bar item, and settings persist across relaunches.
- [ ] Clicking the System Monitor menu bar item opens a dropdown panel with Memory and Network tabs; memory ranks apps by physical memory (multi-process apps sum every process, each row's background bar sized by share up to 70% of the row), network ranks apps by upload/download speed; the list keeps up to 25 apps and apps without speed stay at the bottom instead of being removed; the footer has a gear settings button and a power button, and Escape or clicking outside closes the panel.
- [ ] With the switcher enabled and Accessibility granted, Cmd+Tab cycles eligible windows in MRU order, Shift reverses, releasing Command activates, and Escape cancels.
- [ ] Holding Command alone, Command+Option+Tab, Command+Control+Tab, and Command+` are passed to the system untouched.
- [ ] A quick Cmd+Tab switches without flashing the overlay; holding Command briefly shows the overlay once, with the selected window highlighted and paging on wide screens.
- [ ] Starting a switcher session dismisses any hover preview, and hover preview stays paused while the switcher is active.
- [ ] With the switcher disabled or Accessibility revoked, the system Cmd+Tab switcher works normally.
- [ ] During secure input (password fields), behavior matches the documented limitation: Cmd+Tab may open the system switcher, and arrow keys / Escape rely on best-effort key-state polling; check remote clients separately.
- [ ] The default switcher is a thumbnail card grid; choosing the text list style shows app names and window titles, and both modes work without Screen Recording.
- [ ] The switcher lists only windows on the current desktop by default; enabling the other-displays / other-desktops switches widens the scope accordingly.
- [ ] Switcher thumbnails match the selected windows; without Screen Recording authorization it falls back to app icons and titles.
- [ ] In the switcher text list, the scroll bar appears only while scrolling and sits close to the panel's right edge; it is hidden when the content fits.

- [ ] Move the pointer between displays and open or close windows while holding Command. The next session uses the new display.
- [ ] Click two desktop targets quickly and disconnect a display. Old requests must not switch back.
- [ ] Verify regular full-screen apps, windowed remote clients and full-screen remote clients separately.
- [ ] Change language in General and check all nine panes and the VoiceOver window names.

## Delivery limitations

Public accessibility APIs do not expose a unified window ID that this implementation can rely on. The app uses conservative matching. Some windows may therefore lack a thumbnail, but a title is never used to guess the target of a window action.

Stage Manager exposes the current sidebar window only as a transformed, lower-resolution proxy. Perspective correction restores a rectangular preview, but cannot recover image detail removed by the system proxy or guarantee a correct frame during every animation.

Reopen the switcher and hover previews after more than 60 seconds of inactivity. Fresh images should appear without a “Last preview” badge. Verify that short bursts coalesce and continuous clicks for over 10 seconds do not postpone a scheduled refresh. Moving a window should not trigger capture. After resizing stops, only the resized window should update.

- [ ] Reopen the switcher repeatedly with a blank Stage Manager window. Verify no spinner or repeated capture during cooldown. Disable Stage Manager and verify that the open panel and the next session can retry missing images while retaining normal captures and upgrading corrected previews. Protected windows must not show old images.
- [ ] Check that a slow capture does not stall the entire page. Change pages during capture, then return and verify window identity and size. Check deferred background work resumes after dismissal.

- [ ] Click during capture. The earlier frame must not clear a later update. Preferring a normal image over a new corrected image must not start a failure cooldown.
- [ ] Open the switcher during maintenance. Confirm the selected window can use the full capture path. Page quickly and dismiss. Check that cancelled work cannot write back and maintenance resumes.
- [ ] Disable Stage Manager with candidates that have neither history nor a failed capture. Verify that eligible visible windows receive thumbnails. See the [technical guide](THUMBNAILS.md).
