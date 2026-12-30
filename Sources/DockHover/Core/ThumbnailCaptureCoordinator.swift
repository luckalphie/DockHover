@preconcurrency import ScreenCaptureKit

@MainActor
final class ThumbnailCaptureCoordinator {
    private final class ShareableResult: @unchecked Sendable {
        let windows: [SCWindow]
        init(_ windows: [SCWindow]) { self.windows = windows }
    }
    private var shareableTask: Task<ShareableResult, Error>?
    func loadShareableWindows(_ loader: @escaping () async throws -> [SCWindow]) async throws -> [SCWindow] {
        if let shareableTask { return try await shareableTask.value.windows }
        let task = Task { ShareableResult(try await loader()) }
        shareableTask = task
        defer { shareableTask = nil }
        return try await task.value.windows
    }

    enum Priority: Int {
        case selected, visible, foreground, maintenance
        var isBackground: Bool { self == .foreground || self == .maintenance }
    }

    typealias Request = ThumbnailStore.Request
    private struct Flight {
        let id: UUID
        let priority: Priority
        let size: CGSize?
        let task: Task<Thumbnail, Never>
        var waiters: Set<UUID>
    }


    private struct Waiter {
        let id: UUID
        let priority: Priority
        let continuation: CheckedContinuation<Bool, Never>
    }

    static let capacity = 2
    private var active = 0
    private var backgroundActive = false
    private var waiting: [Waiter] = []
    private var flights: [Request: Flight] = [:]
    var requests: [Request] { Array(flights.keys) }
    func contains(_ request: Request) -> Bool { flights[request] != nil }
    var paused = false {
        didSet {
            if paused { cancel { flights[$0]?.priority.isBackground == true } }
        }
    }

    func cancel(where predicate: (Request) -> Bool) {
        for request in requests where predicate(request) {
            flights.removeValue(forKey: request)?.task.cancel()
        }
    }

    private func acquire(_ id: UUID, _ priority: Priority) async -> Bool {
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                waiting.append(Waiter(id: id, priority: priority, continuation: continuation))
                drain()
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                guard let self, let i = self.waiting.firstIndex(where: { $0.id == id }) else { return }
                self.waiting.remove(at: i).continuation.resume(returning: false)
            }
        }
    }

    private func releaseSlot(_ priority: Priority) {
        active -= 1
        if priority.isBackground { backgroundActive = false }
        drain()
    }

    private func drain() {
        while active < Self.capacity {
            let eligible = waiting.indices.filter { !waiting[$0].priority.isBackground || (!backgroundActive && !paused) }
            guard let index = eligible.min(by: { waiting[$0].priority.rawValue < waiting[$1].priority.rawValue }) else { return }
            let waiter = waiting.remove(at: index)
            active += 1
            if waiter.priority.isBackground { backgroundActive = true }
            waiter.continuation.resume(returning: true)
        }
    }

    func captureOnce(_ request: Request, size: CGSize?, priority: Priority,
                     completed: @escaping @MainActor (Thumbnail, TimeInterval) -> Void,
                     capture: @escaping @MainActor () async -> Thumbnail) async -> Thumbnail? {
        guard !Task.isCancelled, !priority.isBackground || !paused else { return nil }
        let waiter = UUID()
        if let previous = flights[request] {
            let upgradesBackground = previous.priority.isBackground && !priority.isBackground
            let resized = ThumbnailStore.sizeChanged(previous.size, size)
            if resized && priority.isBackground && !previous.priority.isBackground { return nil }
            if upgradesBackground || resized {
                previous.task.cancel()
                flights[request] = nil
            }
        }
        if flights[request] == nil {
            let id = UUID()
            let task = Task { @MainActor [weak self] in
                guard !Task.isCancelled else { return Thumbnail(image: nil, state: .unavailable) }
                guard let self, await self.acquire(id, priority) else { return Thumbnail(image: nil, state: .unavailable) }
                defer { self.releaseSlot(priority) }
                guard !Task.isCancelled, !priority.isBackground || !self.paused else { return Thumbnail(image: nil, state: .unavailable) }
                let started = ProcessInfo.processInfo.systemUptime
                var result = await capture()
                result.captureStartedAt = started
                if !Task.isCancelled, self.flights[request]?.id == id, !priority.isBackground || !self.paused {
                    completed(result, started)
                }
                return result
            }
            flights[request] = Flight(id: id, priority: priority, size: size, task: task, waiters: [])
        }
        flights[request]?.waiters.insert(waiter)
        guard let flight = flights[request] else { return nil }
        let result = await withTaskCancellationHandler {
            await flight.task.value
        } onCancel: {
            Task { @MainActor [weak self] in self?.release(request, waiter: waiter) }
        }
        defer { release(request, waiter: waiter) }
        guard !Task.isCancelled, !flight.task.isCancelled, flights[request]?.id == flight.id, !priority.isBackground || !paused else { return nil }
        return result
    }

    private func release(_ request: Request, waiter: UUID) {
        guard flights[request]?.waiters.remove(waiter) != nil else { return }
        if flights[request]?.waiters.isEmpty == true {
            flights.removeValue(forKey: request)?.task.cancel()
        }
    }

}
