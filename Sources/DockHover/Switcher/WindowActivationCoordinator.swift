import AppKit
import os

@MainActor
final class WindowActivationCoordinator {
    private let catalog: WindowCatalog
    private let onConfirmed: (WindowKey) -> Void
    private(set) var target: WindowKey?
    private var sourcePID: pid_t?
    private var targetPID: pid_t?
    private var activation: Task<Void, Never>?
    private let logger = Logger(subsystem: "com.luckalphie.dockhover", category: "Activation")

    init(catalog: WindowCatalog, onConfirmed: @escaping (WindowKey) -> Void) {
        self.catalog = catalog
        self.onConfirmed = onConfirmed
    }

    func activate(_ item: SwitcherWindow) {
        cancel()
        target = item.key
        targetPID = item.pid
        sourcePID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let intent = catalog.navigation.begin()
        activation = Task { [weak self, catalog] in
            do {
                try await catalog.focus(item.window, application: item.application, intent: intent)
                guard !Task.isCancelled else { return }
                guard catalog.navigation.isCurrent(intent) else { self?.cancel(); return }
                self?.onConfirmed(item.key)
            } catch {
                guard !Task.isCancelled else { return }
                guard catalog.navigation.isCurrent(intent) else { self?.cancel(); return }
                self?.logger.notice("activation unconfirmed pid=\(item.pid, privacy: .public)")
                if let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
                   let focus = await Task.detached(operation: { WindowFocusObserver.readFocus(pid) }).value,
                   !Task.isCancelled, catalog.navigation.isCurrent(intent),
                   NSWorkspace.shared.frontmostApplication?.processIdentifier == pid, focus.key == item.key {
                    self?.onConfirmed(item.key)
                }
            }
            if !Task.isCancelled { self?.cancel() }
        }
    }

    func observe(_ id: WindowKey) {
        let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier
        if target != nil, pid == targetPID || pid == sourcePID { return }
        cancel()
        onConfirmed(id)
    }

    func cancel() {
        activation?.cancel()
        activation = nil
        target = nil
        targetPID = nil
        sourcePID = nil
    }
}
