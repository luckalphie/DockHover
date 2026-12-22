import AppKit
import Combine
import os

/// 应用提供者注册表：汇总各 App 提供者注册的能力（标题展示规则、窗口归属解析等）。
///
/// 提供者在自己的 `register(in:)` 里登记到这里；调用方只通过本表查询通用能力。
/// 支持运行时注册/注销，并通过 `objectWillChange` 通知界面刷新。
final class AppProviderRegistry: ObservableObject, @unchecked Sendable {
    /// 注册凭证，用于之后注销。
    struct Registration: Hashable, Sendable {
        let id: Int
    }

    private struct Entry {
        let registration: Registration
        let provider: Any
    }

    private struct State: @unchecked Sendable {
        var titleEntries: [Entry] = []
        var ownerEntries: [Entry] = []
        var nextID = 1
        var version = 0
    }

    let objectWillChange = ObservableObjectPublisher()
    private let state = OSAllocatedUnfairLock(initialState: State())

    /// 每次注册/注销递增，供界面或测试判断提供者集合是否变化。
    var version: Int { state.withLock { $0.version } }

    /// 注册一个提供者；按它符合的能力协议自动归类。
    /// 既不提供标题规则也不解析窗口归属的对象会被忽略并返回 nil。
    @discardableResult
    func register(_ provider: Any) -> Registration? {
        let result: (registration: Registration, version: Int)? = state.withLock { state in
            let providesTitle = provider is any WindowTitleProviding
            let resolvesOwner = provider is any WindowOwnerProviding
            guard providesTitle || resolvesOwner else { return nil }
            let registration = Registration(id: state.nextID)
            state.nextID += 1
            let entry = Entry(registration: registration, provider: provider)
            if providesTitle { state.titleEntries.append(entry) }
            if resolvesOwner { state.ownerEntries.append(entry) }
            state.version += 1
            return (registration, state.version)
        }
        guard let result else { return nil }
        notifyChange()
        return result.registration
    }

    /// 注销之前注册的提供者；该提供者提供的所有能力一并移除。
    func unregister(_ registration: Registration) {
        let changed = state.withLock { state -> Bool in
            let before = state.titleEntries.count + state.ownerEntries.count
            state.titleEntries.removeAll { $0.registration == registration }
            state.ownerEntries.removeAll { $0.registration == registration }
            let removed = before - (state.titleEntries.count + state.ownerEntries.count)
            if removed > 0 { state.version += 1 }
            return removed > 0
        }
        if changed { notifyChange() }
    }

    /// 当前所有标题规则（按注册顺序）。
    var titleRules: [WindowTitleFormatter.Rule] {
        let providers = state.withLock { $0.titleEntries.compactMap { $0.provider as? any WindowTitleProviding } }
        return providers.flatMap { $0.titleRules() }
    }

    func handlesTitle(bundleID: String?) -> Bool {
        WindowTitleFormatter(rules: titleRules).handles(bundleID: bundleID)
    }

    /// 把原始窗口标题转成展示标题；没有提供者命中时原样返回。
    func displayTitle(_ rawTitle: String, bundleID: String?) -> String {
        WindowTitleFormatter(rules: titleRules).displayTitle(rawTitle, bundleID: bundleID)
    }

    /// 解析 Dock 图标应用的真实窗口归属；没有提供者命中时归应用本身。
    func owner(for application: NSRunningApplication) -> WindowOwner {
        let resolvers = state.withLock { $0.ownerEntries.compactMap { $0.provider as? any WindowOwnerProviding } }
        return WindowOwnerResolver(resolvers: resolvers).owner(for: application)
    }

    private func notifyChange() {
        if Thread.isMainThread {
            objectWillChange.send()
        } else {
            DispatchQueue.main.async { [weak self] in self?.objectWillChange.send() }
        }
    }
}
