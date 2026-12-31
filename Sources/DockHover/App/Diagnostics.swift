import AppKit
import os

@MainActor
enum Diagnostics {
    static func report() {
        print("DockHover \(AppVersion.display)")
        print("macOS: \(ProcessInfo.processInfo.operatingSystemVersionString)")
        print("Accessibility: \(AXIsProcessTrusted() ? "granted" : "not granted")")
        print("Screen capture: \(CGPreflightScreenCaptureAccess() ? "granted" : "not granted")")
        let docks = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock")
        print("Dock processes: \(docks.count)")
        guard !docks.isEmpty else {
            print("Window counts unavailable (no Dock session)")
            return
        }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let excluded = WindowFilter.excludedBundleIDs(
            from: UserDefaults.standard.string(forKey: "switcherExcludedApplications")
                ?? WindowFilter.defaultSwitcherExcludedApplications
        )
        var known = Set<CGWindowID>()
        if AXIsProcessTrusted() {
            let pids = NSWorkspace.shared.runningApplications.filter {
                WindowFilter.isSwitcherEligibleApplication($0, excludedBundleIDs: excluded)
            }.map(\.processIdentifier)
            let semaphore = DispatchSemaphore(value: 0)
            let counts = OSAllocatedUnfairLock(initialState: (read: 0, elements: 0, admitted: 0, rejected: 0, known: Set<CGWindowID>()))
            Task.detached {
                await withTaskGroup(of: Void.self) { group in
                    for pid in pids {
                        group.addTask {
                            guard case .read(let windows) = WindowDiscovery.enumerateAX(pid: pid) else { return }
                            let admitted = windows.filter { $0.admitted != nil }.count
                            let rejected = windows.filter { $0.rejectedNumber != nil }.count
                            let elementCount = windows.count
                            let numbers = windows.compactMap { $0.admitted?.windowNumber ?? $0.rejectedNumber }
                            counts.withLock {
                                $0.read += 1
                                $0.elements += elementCount
                                $0.admitted += admitted
                                $0.rejected += rejected
                                $0.known.formUnion(numbers)
                            }
                        }
                    }
                }
                semaphore.signal()
            }
            let completed = semaphore.wait(timeout: .now() + 5) == .success
            let result = counts.withLock { $0 }
            known = result.known
            print("Applications (AX readable/eligible): \(result.read)/\(pids.count)")
            print("AX elements: \(result.elements), rejected window IDs: \(result.rejected)")
            let count = result.read == 0 ? "unavailable" : String(result.admitted)
            print("Windows (AX admitted): \(count)\(completed ? "" : " (partial, timeout)")")
        } else {
            print("Windows (AX admitted): permission required")
        }
        let capture = WindowCapture()
        let descriptors = capture.allSpaceWindowDescriptors(targetDisplayID: nil)
        let otherDesktops = descriptors.filter { $0.locationLabel != nil }
        print("Space windows (presented): \(descriptors.count)")
        print("Space windows (other desktops/displays): \(otherDesktops.count)")
        if AXIsProcessTrusted() {
            let extra = SwitcherWindowEnumerator.supplement(from: descriptors, excluding: known,
                                                            excludedPIDs: [ownPID], excludedBundleIDs: excluded)
            print("Supplement candidates (before grouping and display filter): \(extra.count)")
        }
    }
}
