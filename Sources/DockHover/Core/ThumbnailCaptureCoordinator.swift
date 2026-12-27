@preconcurrency import ScreenCaptureKit

@MainActor
final class ThumbnailCaptureCoordinator {
    private final class ShareableResult: @unchecked Sendable {
        let windows: [SCWindow]
        init(_ windows: [SCWindow]) { self.windows = windows }
    }
    private var shareableTask: Task<ShareableResult, Error>?
    private var activeCaptures = 0
    private let maximumConcurrentCaptures = 2
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func loadShareableWindows(_ loader: @escaping () async throws -> [SCWindow]) async throws -> [SCWindow] {
        if let shareableTask { return try await shareableTask.value.windows }
        let task = Task { ShareableResult(try await loader()) }
        shareableTask = task
        defer { shareableTask = nil }
        return try await task.value.windows
    }

    func withCapture<T>(_ operation: @escaping () async throws -> T) async throws -> T {
        while activeCaptures >= maximumConcurrentCaptures {
            await withCheckedContinuation { continuation in waiters.append(continuation) }
            try Task.checkCancellation()
        }
        activeCaptures += 1
        defer {
            activeCaptures -= 1
            if let continuation = waiters.first {
                waiters.removeFirst()
                continuation.resume()
            }
        }
        return try await operation()
    }
}
