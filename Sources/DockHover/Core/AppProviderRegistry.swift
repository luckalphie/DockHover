import AppKit
import Combine
import os

/// 应用提供者注册表：汇总各 App 提供者注册的能力（标题展示规则、窗口归属解析等）。
///
/// 提供者在自己的 `register(in:)` 里登记到这里；调用方只通过本表查询通用能力。
/// 支持运行时注册/注销，每次增删会重建编译好的规则快照并通过 `objectWillChange` 通知界面刷新。
/// 视图通过 `titleFormatter` 取只读快照展示标题，避免每次渲染都重建规则；
/// `owner(for:)` 由预览控制器用于按 Dock 图标聚合窗口，切换器按真实窗口枚举、只消费标题展示。
final class AppProviderRegistry: ObservableObject, @unchecked Sendable {
    /// 注册凭证，用于之后注销。
    struct Registration: Hashable, Sendable {
        let id: Int
    }

    private struct Entry {
        let registration: Registration
        let provider: any AppProviding
    }

    private struct State: @unchecked Sendable {
        var entries: [Entry] = []
        var titleFormatter = WindowTitleFormatter(rules: [])
        var ownerResolver = WindowOwnerResolver()
        var nextID = 1
    }

    let objectWillChange = ObservableObjectPublisher()
    private let state = OSAllocatedUnfairLock(initialState: State())

    /// 注册一个提供者；按它符合的能力协议自动归类。
    /// 只遵循标记协议、未提供任何能力的对象会被忽略并返回 nil。
    @discardableResult
    func register<P: AppProviding>(_ provider: P) -> Registration? {
        guard provider is any WindowTitleProviding || provider is any WindowOwnerProviding else { return nil }
        let registration = state.withLock { state -> Registration in
            let registration = Registration(id: state.nextID)
            state.nextID += 1
            state.entries.append(Entry(registration: registration, provider: provider))
            Self.rebuild(&state)
            return registration
        }
        notifyChange()
        return registration
    }

    /// 注销之前注册的提供者；该提供者提供的所有能力一并移除。
    func unregister(_ registration: Registration) {
        let changed = state.withLock { state -> Bool in
            let before = state.entries.count
            state.entries.removeAll { $0.registration == registration }
            guard state.entries.count != before else { return false }
            Self.rebuild(&state)
            return true
        }
        if changed { notifyChange() }
    }

    /// 当前编译好的标题格式化快照；注册表变更时重建。
    var titleFormatter: WindowTitleFormatter {
        state.withLock { $0.titleFormatter }
    }

    /// 把原始窗口标题转成展示标题；没有提供者命中时原样返回。
    func displayTitle(_ rawTitle: String, bundleID: String?) -> String {
        titleFormatter.displayTitle(rawTitle, bundleID: bundleID)
    }

    /// 解析 Dock 图标应用的真实窗口归属；没有提供者命中时归应用本身。
    func owner(for application: NSRunningApplication) -> WindowOwner {
        state.withLock { $0.ownerResolver }.owner(for: application)
    }

    /// 增删提供者后重建标题规则与归属解析器快照（在锁内调用）。
    private nonisolated static func rebuild(_ state: inout State) {
        let rules = state.entries
            .compactMap { $0.provider as? any WindowTitleProviding }
            .flatMap { $0.titleRules() }
        state.titleFormatter = WindowTitleFormatter(rules: rules)
        state.ownerResolver = WindowOwnerResolver(
            resolvers: state.entries.compactMap { $0.provider as? any WindowOwnerProviding }
        )
    }

    private func notifyChange() {
        if Thread.isMainThread {
            objectWillChange.send()
        } else {
            DispatchQueue.main.async { [weak self] in self?.objectWillChange.send() }
        }
    }
}
