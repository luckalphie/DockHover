# App adaptation and providers

DockHover keeps generic mechanisms in `Core/` and moves all app-specific behavior into `AppProviders/`. A type in `AppProviders/` declares which capabilities it provides, registers itself at startup, and is queried only through `Core/AppProviderRegistry`. Core, Preview, Switcher and the views never contain concrete app bundle IDs or product names.

## Building blocks

```text
AppProviders/                         Core/
┌────────────────────────────┐       ┌─────────────────────────────────────────────┐
│ GoogleChromeProvider       │       │ AppProviding (marker protocol)              │
│  WindowTitleProviding      │──────▶│  ├─ WindowTitleProviding                    │
│                            │       │  └─ WindowOwnerProviding                    │
│ WebHubProvider             │       │                                             │
│  WindowOwnerProviding      │       │ AppProviderRegistry                         │
│                            │       │  register / unregister / displayTitle /     │
│ ChromiumProfileTitleRule   │       │  owner(for:) / titleFormatter snapshot      │
│  (shared rule algorithm)   │       │                                             │
└────────────────────────────┘       │ WindowTitleFormatter   WindowOwnerResolver  │
                                     └─────────────────────────────────────────────┘
                                          ▲                      ▲
                                          │ displayTitle(...)    │ owner(for:)
                               PreviewView / SwitcherView    DockHoverController
```

Files:

| File | Contents |
|---|---|
| `Core/AppProviding.swift` | `AppProviding` marker protocol and the capability protocols `WindowTitleProviding`, `WindowOwnerProviding` |
| `Core/AppProviderRegistry.swift` | Thread-safe registry, compiled snapshots, `ObservableObject` notifications |
| `Core/WindowTitleFormatter.swift` | `WindowTitleFormatter`, `Rule`, bundle-ID dispatch |
| `Core/WindowOwner.swift` | `WindowOwner`, `WindowOwnerResolver` chain |
| `App/AppProviderComposition.swift` | Startup composition: creates the registry and calls each provider's `register(in:)` |
| `AppProviders/GoogleChromeProvider.swift` | Chrome / Canary / Beta / Dev title rules |
| `AppProviders/ChromiumProfileTitleRule.swift` | Shared `Page - Product - Profile` parser/formatter |
| `AppProviders/WebHubProvider.swift` | Maps WebHub runner Dock icons to the launcher host process plus title-prefix scope |

## Capability protocols

All capability protocols inherit the `AppProviding` marker, so `register` can constrain its input at compile time.

```swift
protocol AppProviding: Sendable {}

protocol WindowTitleProviding: AppProviding {
    func titleRules() -> [WindowTitleFormatter.Rule]
}

protocol WindowOwnerProviding: AppProviding {
    func owner(for application: NSRunningApplication) -> WindowOwner?
}
```

A provider may conform to one or several capability protocols. The registry stores it under every capability it conforms to, and `unregister` removes all of them together.

## Registry and lifecycle

```swift
final class AppProviderRegistry: ObservableObject {
    struct Registration: Hashable, Sendable { let id: Int }

    @discardableResult
    func register<P: AppProviding>(_ provider: P) -> Registration?
    func unregister(_ registration: Registration)

    var titleFormatter: WindowTitleFormatter { get }   // immutable compiled snapshot
    func displayTitle(_ rawTitle: String, bundleID: String?) -> String
    func owner(for application: NSRunningApplication) -> WindowOwner
}
```

- **Registration**: `register` accepts any `AppProviding` value, checks whether it conforms to `WindowTitleProviding` and/or `WindowOwnerProviding`, appends it to the single entry list, and rebuilds the compiled snapshots. A type conforming only to the marker protocol is ignored and the call returns `nil`.
- **Snapshots**: `titleFormatter` is a compiled `WindowTitleFormatter`; the owner side is a compiled `WindowOwnerResolver`. They are rebuilt only on `register` / `unregister`, not per render.
- **Observation**: the registry is an `ObservableObject`; changes emit `objectWillChange` on the main thread. Root views (`PreviewView`, `SwitcherView`) observe it, while leaf card/row views receive the read-only `WindowTitleFormatter` snapshot.
- **Thread safety**: entries and snapshots are guarded by `OSAllocatedUnfairLock`.
- **Startup composition**: `AppProviderComposition.makeRegistry()` is the only place that lists built-in providers:

```swift
enum AppProviderComposition {
    static func makeRegistry() -> AppProviderRegistry {
        let registry = AppProviderRegistry()
        GoogleChromeProvider.register(in: registry)
        WebHubProvider.register(in: registry)
        return registry
    }
}
```

`AppDelegate` creates one registry and injects it into `DockHoverController` and `SwitcherController`; `DemoPreview` creates its own for sample rendering.

## Capability 1: window titles

`WindowTitleProviding` returns `WindowTitleFormatter.Rule` values:

```swift
struct Rule: Sendable {
    let bundleIDs: Set<String>
    let format: @Sendable (_ rawTitle: String) -> String
}
```

`WindowTitleFormatter` builds a `bundleID -> format` table. If multiple rules claim the same bundle ID, the first registered one wins. Unknown bundle IDs (or `nil`) return the raw title unchanged.

- **Display only**: title formatting is applied in `PreviewView`/`SwitcherView` for rendering. Matching, deduplication, grouping and focus confirmation always use the original `window.title`.
- Built-in example (`GoogleChromeProvider`): four Chrome channels are registered; each builds a `ChromiumProfileTitleRule(productName:)` and exposes `display(_:)` as a rule closure.
- `ChromiumProfileTitleRule` parses titles in the form `Page - Product` or `Page - Product - Profile`. It matches the last occurrence of ` - Product - ` (so profile names may contain ` - ` and page titles may contain the product name), falls back to stripping a trailing ` - Product`, and returns the title unchanged when neither matches. Display output is `Profile - Page` when a profile exists, otherwise `Page`.

## Capability 2: window ownership

Some apps use a shell process for their Dock icon while a host process creates the windows. `WindowOwner` describes the real owner and which windows belong to one Dock icon:

```swift
struct WindowOwner {
    let application: NSRunningApplication        // process that actually owns/handles windows
    private let scope: (@Sendable (AccessibleWindow) -> Bool)?
    func includes(_ window: AccessibleWindow) -> Bool  // nil scope means "all windows"
}
```

`WindowOwnerResolver` is a chain of `WindowOwnerProviding` values. Each provider returns `nil` when it does not handle the app; the first non-nil result wins, and if none matches the window is owned by the Dock application itself.

- **Consumer**: preview (`DockHoverController`) calls `providers.owner(for: target.application)` when a Dock icon is hovered, then uses `owner.application` for enumeration/capture/focus/close and `owner.includes(_:)` to filter cards.
- **Not used by Switcher**: the switcher enumerates real windows per process and displays each window under its own owning application, so it does not need to regroup windows under Dock icons. It consumes only title formatting. This is intentional, not a missing integration.
- Built-in example (`WebHubProvider`): identifies runner apps whose bundle ID starts with `cn.webhub.runner.`, finds the running host app `cn.webhub.launcher`, and returns `WindowOwner(application: host)` with a scope that keeps windows whose title begins with `"<runner localizedName> - "`. An empty site name yields no title filter (`scope` includes all host windows).

## Built-in behavior reference

### Google Chrome title examples

| Raw window title | Displayed title |
|---|---|
| `Home - Google Chrome - work` | `work - Home` |
| `Docs - Google Chrome - My Profile - 1` | `My Profile - 1 - Docs` |
| `foo - Google Chrome - bar - Google Chrome - test58` | `test58 - foo - Google Chrome - bar` |
| `New Tab - Google Chrome` | `New Tab` |
| `Notes - TextEdit` | unchanged |

The four registered channels are `com.google.Chrome`, `com.google.Chrome.canary`, `com.google.Chrome.beta`, and `com.google.Chrome.dev`, with product names `Google Chrome`, `Google Chrome Canary`, `Google Chrome Beta`, and `Google Chrome Dev`.

### WebHub ownership example

A running runner app with bundle ID `cn.webhub.runner.<id>` and localized name `Bing` resolves through `WebHubProvider` to:

- `WindowOwner.application` = the first non-terminated `cn.webhub.launcher` process
- `WindowOwner.includes(window)` = `window.title.hasPrefix("Bing - ")`

If the runner's localized name is empty or whitespace, the prefix is `nil` and all windows of the host are included for that Dock icon. Non-runner bundle IDs return `nil` from `owner(for:)` and fall through to the next provider or the default (`WindowOwner(application: the Dock application itself)`).

## Adding a new provider

1. **Create the file** under `Sources/DockHover/AppProviders/`, named `<AppName>Provider.swift` (for example `MicrosoftEdgeProvider.swift`). The type is usually a `struct` and has the same name as the file.

2. **Conform to the needed capability protocols.** For a Chromium-based browser that only changes titles:

```swift
import Foundation

struct MicrosoftEdgeProvider: WindowTitleProviding {
    static let variants: [(bundleID: String, productName: String)] = [
        ("com.microsoft.edgemac", "Microsoft Edge"),
        ("com.microsoft.edgemac.Beta", "Microsoft Edge Beta"),
    ]

    static func register(in registry: AppProviderRegistry) {
        registry.register(MicrosoftEdgeProvider())
    }

    func titleRules() -> [WindowTitleFormatter.Rule] {
        Self.variants.map { variant in
            let rule = ChromiumProfileTitleRule(productName: variant.productName)
            return WindowTitleFormatter.Rule(bundleIDs: [variant.bundleID]) { rule.display($0) }
        }
    }
}
```

3. **Register it** in `App/AppProviderComposition.makeRegistry()`:

```swift
MicrosoftEdgeProvider.register(in: registry)
```

4. **Add tests** under `Tests/DockHoverTests/AppProviders/<AppName>ProviderTests.swift`. Use a fresh `AppProviderRegistry()` per test instead of any global state:

```swift
let registry = AppProviderRegistry()
MicrosoftEdgeProvider.register(in: registry)
#expect(registry.displayTitle("Home - Microsoft Edge - work",
                               bundleID: "com.microsoft.edgemac") == "work - Home")
```

A provider that supports multiple capabilities simply conforms to both protocols; one `register(in:)` call registers both:

```swift
struct SomeHostProvider: WindowTitleProviding, WindowOwnerProviding {
    static func register(in registry: AppProviderRegistry) {
        registry.register(SomeHostProvider())
    }
    func titleRules() -> [WindowTitleFormatter.Rule] { ... }
    func owner(for application: NSRunningApplication) -> WindowOwner? { ... }
}
```

Runtime registration is also supported: keep the returned `Registration` and pass it to `unregister(_:)` to remove all capabilities of that provider. Root views update automatically through `objectWillChange`; ownership changes take effect on the next preview open/refresh.

## Adding a new capability

If a new kind of per-app behavior is needed:

1. Define a protocol in `Core/AppProviding.swift` that inherits `AppProviding`, with the smallest useful method set (for example `protocol WindowActivationProviding: AppProviding { ... }`).
2. Extend `AppProviderRegistry`: include the provider in the entry's capability check in `register`, add its compiled representation to `State`, rebuild it in `rebuild(_:)`, and expose a query method. `unregister` already removes whole entries.
3. Wire the consumer (the controller/mechanism that needs the capability) to call the registry method. Core must still not know concrete app names.
4. Implement the protocol in relevant providers and add a test to `AppProviderRegistryTests` plus provider-specific tests.

## Testing

Run `sh scripts/test.sh`. Relevant suites:

| File | Covers |
|---|---|
| `Tests/DockHoverTests/Core/AppProviderRegistryTests.swift` | Register/unregister, capability classification, compiled snapshot behavior, multi-capability providers, marker-only rejection |
| `Tests/DockHoverTests/Core/WindowTitleFormatterTests.swift` | Bundle-ID dispatch, first-rule-wins, unknown bundle ID fallback |
| `Tests/DockHoverTests/Core/WindowOwnerTests.swift` | Ownership chain and default fallback |
| `Tests/DockHoverTests/AppProviders/ChromiumProfileTitleRuleTests.swift` | Chrome profile formatting through the registry plus rule-level parsing |
| `Tests/DockHoverTests/AppProviders/WebHubProviderTests.swift` | WebHub title prefix and non-runner pass-through |

Use a fresh `AppProviderRegistry()` in every test; avoid shared global state. For a new provider, add a `Tests/DockHoverTests/AppProviders/<AppName>ProviderTests.swift` and register the provider into that local registry.

## Troubleshooting

- **Title rule not applied**: the bundle ID must match exactly (including `canary` / `beta` / `dev` suffixes); formatted titles are display-only and window matching still uses raw titles.
- **Duplicate bundle IDs**: the first registered rule wins; check registration order in `AppProviderComposition` and any runtime registrations.
- **Title not refreshed after runtime `register`**: root views must observe the registry (`@ObservedObject var providers`); leaf views only receive a snapshot and re-render when the root does.
- **Ownership looks stale**: `owner(for:)` is resolved when the preview opens/refreshes; changes to registered providers take effect on the next preview session.
- **WebHub scope seems wrong**: confirm the runner's localized name matches the title prefix before ` - `; whitespace-only names disable filtering; verify only one `cn.webhub.launcher` host is running.
- **Provider has no effect at all**: check it conforms to at least one capability protocol (a marker-only `AppProviding` value is ignored) and that it is listed in `AppProviderComposition.makeRegistry()`.

## Conventions and constraints

- **Naming**: capability protocols are `<Capability>Providing`; concrete app providers are `<AppName>Provider`; shared algorithms are named after the rule itself (for example `ChromiumProfileTitleRule`), not after an app.
- **No app-specific knowledge in Core or UI**: bundle IDs, product names, host bundle IDs and title prefixes belong only in `AppProviders/`.
- **Return `nil` when not handling an app** from `WindowOwnerProviding.owner(for:)` so the chain can continue. For title rules, simply do not claim unrelated bundle IDs.
- **Formatting must be side-effect free** and display-only; never rely on formatted titles for window identity.
- **Sendable**: capability protocols require `Sendable`; providers should be stateless value types or immutable.
- **Scope limits**: registration is in-process only; there is no external plugin/dylib loading. Built-in providers are still listed explicitly in `AppProviderComposition`. `WindowOwnerProviding` is consumed by preview only, while `WindowTitleProviding` is consumed by both preview and switcher.
- **Provider matching is exact**: title rules are keyed by exact bundle ID with no version checks; `WebHubProvider` uses the first running non-terminated host process; formatting/parsing is synchronous and side-effect free.
- **Build settings**: the package uses Swift 5 language mode; provider protocols already require `Sendable`, so keep new provider state immutable.
