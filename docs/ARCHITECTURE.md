# Architecture and code structure

[Thumbnail pipeline](THUMBNAILS.md) · [窗口缩略图技术说明](THUMBNAILS.zh-CN.md)

This document describes how DockHover is organized: the source targets, the module boundaries, the main runtime flows, and the extension points. For per-app behavior see [APP_ADAPTATION.md](APP_ADAPTATION.md).

## Targets and top-level layout

```text
Sources/
├── DockHover/              Main menu bar app: preview, switcher, indicator, metrics, clipboard, settings
├── DockHoverLauncher/      Bundled helper app that provides the optional Launcher Dock icon
├── LauncherShared/         Models and helpers shared between DockHover and DockHoverLauncher
Tests/
└── DockHoverTests/         Swift Testing suites mirroring the source modules
Resources/
└── Info.plist              Bundle identifier, version (CFBundleShortVersionString / CFBundleVersion)
scripts/
├── build-app.sh            Builds dist/DockHover.app (and the Launcher helper)
├── test.sh                 Runs Swift Testing
├── prepare-update.sh       Produces the Sparkle ZIP and appcast.xml for a release
└── validate-localizations.swift
docs/
├── ARCHITECTURE.md             This document (English only)
├── APP_ADAPTATION.md           App provider / per-app adaptation guide (English only)
├── BUILD.md / BUILD.zh-CN.md   Build, test, release, signing, diagnostics
├── PRIVACY_AND_LIMITATIONS.md / .zh-CN.md
│                               Permissions, privacy, caching, secure input and Stage Manager limits
└── CHECKLIST.md / CHECKLIST.zh-CN.md
                                Acceptance checklist
```

`Package.swift` defines two executable targets (`DockHover`, `DockHoverLauncher`), a shared library (`LauncherShared`), and a test target (`DockHoverTests`). All four use Swift 6 language mode with Swift tools 6.2 or later.

## Source modules inside `Sources/DockHover`

| Directory | Responsibility | Does not contain |
|---|---|---|
| `App/` | Process entry point, menu bar, preferences, localization, version/update checks, diagnostics, demo preview, provider composition | Window/panel business logic |
| `AppProviders/` | Per-app adaptations and shared formatting rules (Google Chrome title rule, WebHub window ownership) | Generic mechanisms, UI, references from Core |
| `Core/` | Non-UI capabilities (plus shared overlay/card primitives `OverlayPanel` and `WindowPreviewCard`): window discovery/catalog/capture, focus and activation, Space APIs, provider registry and protocols, geometry, thumbnail storage, AX helpers | Dock hover state, Switcher UI, concrete app knowledge |
| `Preview/` | Window Preview: hover state machine, panel controller, model, SwiftUI card view, settings | Switcher/indicator/metrics/clipboard |
| `Switcher/` | Window Switcher (Cmd+Tab): enumeration, state, hotkey monitor, thumbnails, focus observer, activation coordinator, views | Preview hover logic |
| `Indicator/` | Optional Desktop Indicator: menu bar item and bottom-right numbered badges | Space switching logic (delegated to Core) |
| `Launcher/` | Launcher UI/settings inside the main app; the Dock icon lives in `DockHoverLauncher` | Shared models (`LauncherShared`) |
| `Metrics/` | Menu bar System Monitor (CPU, memory, SMC temperature, network) and ranking panels | Window management |
| `Clipboard/` | Clipboard History, privacy filters, persistence, panel UI, settings | Window management |
| `Settings/` | Settings window shell and shared panes (General, Permissions, About) plus per-feature settings views | Feature controllers |

### Dependency direction

```text
        App/  (wiring, lifecycle, menu bar)
          │ creates and injects
          ▼
  ┌───────────────┬───────────────┬───────────────┬──────────────┐
  │   Preview/    │   Switcher/   │  Indicator/   │ Metrics/ etc.│
  └───────┬───────┴───────┬───────┴───────┬───────┴──────┬───────┘
          │               │               │              │
          ▼               ▼               ▼              ▼
                       Core/  (capabilities, models, registry)
                          ▲
                          │ implements protocols
                     AppProviders/

  App/AppProviderComposition ── registers ──▶ Core/AppProviderRegistry
```

Rules enforced by this structure:

- **Core has no UI and no concrete app knowledge.** It does not reference `NSApp`, SwiftUI, the preview panel, or bundle IDs of specific apps. The ability to activate the app itself is injected by the preview layer through `WindowCatalog(ownApplicationActivator:)`.
- **Preview, Switcher, Indicator, Metrics and Clipboard are siblings.** They may share Core types (`WindowCatalog`, `WindowCapture`, `ThumbnailStore`, `DisplaySpaces`, `NavigationIntent`) but do not call into each other. Cross-feature coordination (for example, a switcher session pausing hover preview) is wired by `App/DockHoverApp` through closures such as `isSwitcherActive` and `switcherWillBegin`.
- **App-specific behavior lives only in `AppProviders/`** and reaches the rest of the app through `Core/AppProviderRegistry`. See [APP_ADAPTATION.md](APP_ADAPTATION.md).

### Runtime flows

**Window Preview**

```text
DockObserver hit-test ─▶ DockHoverController.tick ─▶ HoverIntent (delay / suppression)
    ─▶ beginPreview ─▶ providers.owner(for: DockTarget.application)
    ─▶ refreshWindows: WindowCatalog + WindowCapture + ForegroundPreviewCache
    ─▶ PreviewModel / PreviewView (cards use providers.titleFormatter snapshot)
click a focus card ─▶ endPreviewInteraction() (dismiss panel, suppress hover)
    ─▶ WindowCatalog.focus ─▶ poll / reactivate / direct-Space fallback
```

**Window Switcher**

```text
hotkey ─▶ SwitcherState ─▶ SwitcherController session
    ─▶ SwitcherCandidates.load
         ├─ SwitcherWindowEnumerator.enumerate (AX per running app)
         ├─ SkyLight descriptors + catalog.restoreElements (off-Space windows)
         └─ catalog.groupedWindows (tab groups / dedupe)
    ─▶ ordered by WindowHistory ─▶ SwitcherView (titles via providers.titleFormatter)
    ─▶ WindowActivationCoordinator ─▶ WindowCatalog.focus
```

**Provider registration**

```text
AppDelegate ─▶ AppProviderComposition.makeRegistry()
    ─▶ GoogleChromeProvider.register(in:) / WebHubProvider.register(in:)
    ─▶ AppProviderRegistry rebuilds WindowTitleFormatter + WindowOwnerResolver snapshots
    ─▶ injected into DockHoverController and SwitcherController (and their SwiftUI roots)
```

## Core subsystems

### 1. Window discovery, catalog and capture

| File | Role |
|---|---|
| `WindowCatalog.swift` (actor) | Authoritative per-process window cache (`verifiedWindows`), window grouping/tab grouping, merging AX and SkyLight descriptors, restoring elements for off-Space windows, remote-scan miss cache, focus tuning and own-app activation hooks |
| `WindowDiscovery.swift` | Enumerates windows via Accessibility and supplements missing ones from SkyLight descriptors; resolves window numbers and applies location metadata |
| `WindowAdmission.swift` | Normalizes AX window attributes into `AccessibleWindow` / `AdmittedWindow` (`withElement(_:)` creates element-replaced copies) |
| `WindowFilter.swift` | Eligibility rules: excluded bundle IDs, helper processes, window size/layer filters |
| `WindowCapture.swift` | Captures window images (`SCWindow`/CoreGraphics) and aspect-fit thumbnails |
| `WindowTabGrouping.swift` | Detects tabbed/grouped windows belonging to the same native tab group |
| `ThumbnailStore`, `ThumbnailCache`, `ThumbnailRefreshPolicy` | Shared request entry point, image quality and memory limits, event timing and failure cooldowns |
| `ThumbnailMaintenance`, `ForegroundPreviewCache`, `ThumbnailKeeper` | Pause and reset, focus events, batched window changes |
| `StageManagerMonitor`, `ThumbnailCaptureCoordinator`, `ThumbnailCaptureMetrics` | Mode transitions, request coalescing and priority, aggregate diagnostics |
| `AppProviding.swift`, `AppProviderRegistry.swift`, `WindowTitleFormatter.swift`, `WindowOwner.swift` | Provider capability protocols, registry with compiled snapshots, generic title formatter and window-owner resolver; see [APP_ADAPTATION.md](APP_ADAPTATION.md) |
| `PreviewGeometry.swift` | Pure geometry: aspect fit, panel frame positioning, AppKit/Quartz coordinate conversion |
| `PreviewWindowOrdering.swift` | Per-app persisted card ordering |
| `DesktopSnapshot.swift`, `StageManagerPerspective.swift` | Desktop/Space membership snapshots and Stage Manager perspective correction |
| `DockObserver.swift` | Accessibility lookups for Dock icons and hit-testing Dock targets |
| `SystemLifecycleObservers.swift` | Sleep/wake, screen change and menu-open notifications shared by controllers |
| `OverlayPanel.swift`, `AccessibilityService.swift`, `AXRemoteElement.swift` | Non-activating overlay panel, AX wrappers, remote-token AX element lookup for windows on other Spaces |
| `DisplaySpaces.swift` | SkyLight wrappers: current Space, Space list, window IDs per Space, direct Space switching |
| `NavigationIntent.swift` | Cancellation token per navigation action; also `mayRetry(...)` policy for focus polling |

### 2. Window actions and activation

Window activation is split across small, testable pieces:

| File | Role |
|---|---|
| `WindowCatalog+Focus.swift` | Orchestration of `focus(_:application:intent:)`: submit front request, poll front app/Space/focus confirmation, decide next step, run deactivate-then-reactivate for animated Space switches, late direct-switch fallback |
| `FocusPolicy.swift` | Pure decision layer: `FocusTuning` (all timeouts/attempt counts), `FocusObservation` snapshot, `FocusStep` result, `FocusDecision.decide(_:tuning:)` |
| `WindowFocusPromotion.swift` | Low-level primitives used by `focus`: `requestFront`, window-server promotion, AX raise/main promotion, `confirmsFocus`, `currentSpace(for:)`, `hasNewInput(since:)` |
| `WindowServerFront.swift` | Private SkyLight wrappers (`_SLPSSetFrontProcessWithOptions` and the synthetic key-window event record) exposed as `WindowServerFront.promote(pid:windowID:)` |
| `WindowActions.swift` | Window actions that are not focus: `validate`, `close`, `isWindowPresent`, `toggleMinimized`, and `revealSpace` for the Desktop Indicator |
| `AXRemoteElement.swift` | Builds 20-byte AX remote tokens, scans element IDs on a detached task with a time budget, finds `AXWindow` elements matching given window IDs |

`focus` flow in short:

```text
requestFront(target window)
   ├─ WindowServerFront.promote (private front + synthetic key event)
   └─ AX raise + AXMain = true, up to 3 rounds, fallback to public activate
poll every 80 ms (FocusTuning)
   ├─ FocusDecision decides: succeeded / reactivate / resubmit / directSpaceSwitch / keepWaiting / cancel
   ├─ reactivate: app itself takes focus (injected activator), then target app.activate()
   │              so macOS performs a real app switch and animates to the target Space
   ├─ resubmit: requestFront again before reactivation
   └─ directSpaceSwitch at attempt 20: DisplaySpaces.activateSpace, then requestFront again
```

### 3. Preview layer

- **`DockHoverController`** owns the hover timer, the preview panel, window refresh tasks, thumbnail page loading, window actions (focus/close/minimize), hover suppression, and lifecycle subscriptions. It injects `AppProviderRegistry` and an own-app activator into `WindowCatalog`, and passes the registry to the preview view.
- **`HoverIntent`** is the hover state machine: candidate icon, hover delay timer, dismissal grace, per-icon suppression (`suppressUntilExit`), whole-Dock suppression anchored to a pointer position (`suppressAllUntilExit(at:)`, `updateSuppression(at:now:)`), and menu state (`beginMenu(owner:)` / `endMenu()`) that blocks the right-clicked Dock icon while its context menu is open. Menu state is only armed by right-clicks that hit a Dock element (`DockObserver.containsDockElement(at:)`), is cleared on sleep / wake / screen changes so it cannot get stuck, and other icons can still preview: `DockHoverController` posts a synthetic Escape to dismiss the Dock menu before showing another icon's preview.
- **`PreviewModel` / `PreviewView`** are the observable state and SwiftUI card layout. `PreviewView` observes `AppProviderRegistry` only at the root; `WindowCard` receives a read-only `WindowTitleFormatter` snapshot.
- Clicking a focus card dismisses the panel immediately and enables hover suppression, so the `canJoinAllSpaces` panel does not travel with the old desktop during the Space-switch animation.

### 4. Switcher layer

| File | Role |
|---|---|
| `SwitcherController.swift` (`@MainActor`) | Hotkey events, session lifecycle, panel, refresh scheduling, selection/activation coordination |
| `SwitcherCandidates.swift` | Loads snapshot: AX enumeration plus SkyLight supplements, element restoration, tab-group dedupe, ordering/history filtering |
| `SwitcherWindow.swift` | `SwitcherWindow` model and `SwitcherWindowEnumerator` (AX-first enumeration, supplemental descriptors, icon fallback) |
| `SwitcherState.swift` | Pure session state machine (Command down/up, Tab cycling, Escape) |
| `SwitcherNavigation.swift` | Key codes and grid/page navigation rules |
| `SwitcherHotkeyMonitor.swift` | Event tap installation and callback plumbing |
| `WindowFocusObserver.swift` | Tracks the most recently focused window/pid and emits change notifications |
| `WindowActivationCoordinator.swift` | Chooses the window to activate and calls `WindowCatalog.focus` |
| `WindowHistory.swift` | MRU window history and surviving-selection logic |
| `SwitcherThumbnails.swift` | Visible-page thumbnail loading |
| `SwitcherView.swift`, `SwitcherModel.swift`, `SwitcherSettingsView.swift` | List/grid views and preferences UI |

The switcher enumerates real windows by process, so it does not use `WindowOwnerProviding`; it only consumes `WindowTitleProviding` through the shared title formatter snapshot.

### 5. Other feature modules

- **Indicator**: `DesktopIndicatorController` owns the menu bar item, desktop list panel and bottom-right badges; it uses `DisplaySpaces` for desktop numbering/state and calls `WindowCatalog.revealSpace` (shared focus flow) when a desktop is selected. `revealSpace` first activates a window on the target desktop to request a native animated switch; empty desktops or unconfirmed switches fall back to direct switching. Badge images are pre-rendered and cached for every desktop number and reused when switching; the menu bar image is regenerated when the app appearance changes. The badge window sits at the desktop background level, behind normal windows and desktop icons. Drawing and visibility rules are split into `DesktopIndicatorDrawing` and `DesktopIndicatorVisibility`.
- **Launcher**: `DockHoverLauncher` is a separate process providing the Dock icon; `LauncherShared` holds models used by both targets; `Launcher/` in the main app hosts the grid/settings UI. The grid uses a non-activating panel with all-stage compatibility so it works with Stage Manager without taking focus.
- **Metrics**: `SystemMetricsController` and `MetricsPanelController` drive sampling (`SystemMetricsSampler`, `AppResourceSampler`, `PerAppNetworkSampler`, `AppleSMCTemperatureReader`) and the status item/panel. Sampling types are independent of UI. Implementation details: the menu bar network block uses the same font size as the CPU / MEM / SEN labels on both lines and reserves a fixed width so digit changes do not shift the menu bar; network ranking runs `nettop -L 1 -x -n -P -t external` each second for per-process cumulative byte CSV snapshots, subtracts the previous snapshot, divides by the interval (`bytes_in` download, `bytes_out` upload; external non-loopback interfaces only), sums processes per app and sorts by total rate. Sampling timers exist only while the monitor is enabled; disabling a metric skips its sampling (for example no SMC reads when temperature is hidden). Reopening the panel keeps the previously selected tab (`show()` refreshes the active tab instead of resetting to Memory). The panel refreshes only while open: the Memory tab samples every 2 seconds and Network tab polls every second; while the panel is closed, `nettop` also polls once every 30 seconds in the background to accumulate rolling hourly traffic totals. Memory ranking sorts first and caches icons only for the top 25 apps. Sampling pauses on sleep and rebuilds baselines after wake.
- **Clipboard**: `ClipboardHistory` (text/favorites) and `ClipboardImageHistory` (PNG image list, deduped by SHA-256 hash) with privacy filtering (`ClipboardPrivacy`). Image handling is split into pure list logic (`ClipboardImageHistoryLogic`), pasteboard reading and PNG/TIFF conversion (`ClipboardImagePasteboard`), and an injectable file/thumbnail/preview store (`ClipboardImageStore`); `ClipboardController+Images.swift` orchestrates record/copy/delete/clear/limit through a single `applyImages` entry that deletes files of removed entries. The clipboard image preview and pinned-image features live in their own submodules under `Clipboard/`: `ImagePreview/` (`ClipboardController+ImagePreview.swift` hover preview beside the panel with a pin button and a "More" menu, `ClipboardImagePreviewView.swift`, `ClipboardImageExport.swift` export actions + native `NSMenu` presenter/anchor, `ClipboardController+ImageExport.swift` menu action execution), `PinnedImage/` (`ClipboardController+PinnedImage.swift` creates draggable, resizable, closable floating windows pinned to the desktop — each pin is a new independent window decoupled from the image list and preview, and the same image can be pinned multiple times; `ClipboardPinnedImageWindow.swift` window/panel with drag + free four-edge/four-corner resize (image stays aspect-fit inside the window); `ClipboardPinnedImageView.swift` content with "More"/close buttons; `PinnedImageSnapshot.swift` per-window PNG copy kept in `ClipboardImages/PinnedImages` so export survives list removal, stale copies cleaned on launch; `PinnedImageCloseKeyMonitor.swift` closes a pinned window on ⌘W when the cursor hovers over it without making the nonactivating panel key, via a CGEvent tap with autorepeat suppression so other apps' ⌘W is untouched elsewhere, and the user-requested ⌘Q confirmation alert lives in `AppDelegate`), and `ImagePreviewLayout/` (`ClipboardPreviewLayout.swift` pure sizing/placement/resize math). The preview module reaches the pinned-image module only through the `onPinImage` closure injected in `ClipboardController.init`, so the two stay independent. Persistence and panel actions are split across `ClipboardController+*.swift`, plus `ClipboardLayout`, `ClipboardRow`, `ClipboardImageRow`, the shared `ClipboardListView` scroll container, `ClipboardImageListView`, and `ClipboardPanelView`.
- **Settings**: `SettingsView` + `SettingsPane`/`SettingsSection` provide the sidebar shell; feature-specific settings views live in their own modules (`PreviewSettingsView`, `SwitcherSettingsView`, `IndicatorSettingsView`, `LauncherSettingsView`, `MetricsSettingsView`, `ClipboardSettingsView`).

## App wiring and lifecycle

- `DockHoverApp` defines the executable entry; `AppDelegate` configures permissions, preferences, menu bar, settings window, hotkey/services and owns the controllers.
- Startup creates the shared provider registry via `AppProviderComposition.makeRegistry()` and injects the same instance into `DockHoverController` and `SwitcherController`, which forward it to their SwiftUI roots.
- `AppPreferences` centralizes observable user settings (including feature toggles and excluded apps); controllers subscribe to the relevant published values.
- `Localization.swift` loads `en.json` / `zh-CN.json`; `build-app.sh` validates key and format-placeholder parity before packaging.
- `UpdateChecker` wraps Sparkle; `Diagnostics` implements `--diagnose`; `AppVersion` reads bundle version metadata.

## Concurrency model

- `WindowCatalog` serializes cache updates and coordinates focus. `AXRemoteElement.windowElements` runs on the concurrent executor and transfers the results to the catalog with `sending`. Cancellation stops the scan without caching partial misses.
- After discovery, the main actor owns the ScreenCaptureKit window references. The capture coordinator shares in-flight ScreenCaptureKit enumeration. Window liveness and sharing checks run off the main actor, as do synchronous SkyLight captures. The cache validates image quality again on insertion.
- UI controllers, keyboard taps and launcher directory callbacks use the main actor. Their run loop or dispatch queue must remain on the main thread wherever a callback uses `MainActor.assumeIsolated`.
- `ClipboardImageStore` keeps NSImage caches on the main actor. Background workers write files and downsample bitmaps using immutable configuration.
- `NavigationIntent` protects a UUID token with a lock. Asynchronous focus and activation loops check `isCurrent(_:)` and abort with `CancellationError` when a new navigation action starts.
- **`HoverIntent`** is a value-type state machine mutated only from the preview timer on the main thread.

Four types still require manual review when their stored properties change because they use `@unchecked Sendable`.

- `AppProviderRegistry` protects entries and compiled snapshots with `OSAllocatedUnfairLock` and delivers Combine change notifications on the main queue.
- `SystemSymbols` retains a read-only handle for the lifetime of the process. Loaded function pointers rely on that lifetime.
- `WindowKey` and `AccessibleWindow` carry opaque AX references. Passing these values across actors does not transfer ownership of the underlying system windows. Keep mutable state in the catalog or in local copies.

## Tests and build

- `Tests/DockHoverTests/` mirrors source modules (`Core`, `Preview`, `Switcher`, `AppProviders`, `Clipboard`, `Metrics`, `Launcher`). Pure logic (focus decisions, hover timing, formatting, parsing, geometry, state machines) is separated from AppKit/AX side effects so it can be unit tested without permissions or screen access.
- Run `sh scripts/test.sh` for Swift Testing; `sh scripts/build-app.sh` builds and restarts `dist/DockHover.app`; `sh scripts/prepare-update.sh` produces the Sparkle update archive and appcast. See [BUILD.md](BUILD.md) for requirements and the release checklist, [PRIVACY_AND_LIMITATIONS.md](PRIVACY_AND_LIMITATIONS.md) for runtime/privacy limits, and [CHECKLIST.md](CHECKLIST.md) for manual acceptance checks.

## Conventions

- **Capability naming**: capability protocols are `<Capability>Providing` (for example `WindowTitleProviding`); concrete per-app types are `<AppName>Provider`; shared formatting/parsing algorithms are named after the rule itself (for example `ChromiumProfileTitleRule`). See [APP_ADAPTATION.md](APP_ADAPTATION.md).
- **App knowledge stays in `AppProviders/`**: Core, Preview, Switcher and views must not contain concrete bundle IDs, product names, or host bundle IDs.
- **Core does not touch app-level facilities**: no `NSApp` in Core; own-app activation is injected into `WindowCatalog`; feature controllers coordinate through closures supplied in `App/`.
- **Views receive read-only snapshots**: only the root preview/switcher views observe `AppProviderRegistry`; leaf views get `WindowTitleFormatter` by value.
- **Pure policy, thin effects**: timing/decision logic (for example `FocusDecision`, `HoverIntent`, `SwitcherState`) is separated from AppKit/AX calls and covered by unit tests.

## Where to change what

| Change | Location |
|---|---|
| New capability or low-level macOS behavior | `Core/`, exposed through an existing controller-facing type |
| Per-app title formatting or window ownership | `AppProviders/` + `App/AppProviderComposition.swift` (see [APP_ADAPTATION.md](APP_ADAPTATION.md)) |
| Hover timing/panel behavior | `Preview/` (`HoverIntent`, `DockHoverController`) |
| Window activation decisions/parameters | `Core/FocusPolicy.swift`, `Core/WindowCatalog+Focus.swift`, `Core/WindowFocusPromotion.swift` |
| Switcher session rules | `Switcher/SwitcherState.swift`, `Switcher/SwitcherNavigation.swift`, `Switcher/SwitcherController.swift` |
| Menu bar / settings / app wiring | `App/`, `Settings/` |
