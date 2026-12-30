import Foundation
import Testing
@testable import DockHoverLauncher

@MainActor
@Test("首次扫描前恢复隐藏应用不会清空文件夹和其他隐藏项", arguments: [true, false])
func restoreBeforeLauncherScan(complete: Bool) async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let repository = LayoutRepository(fileURL: directory.appendingPathComponent("layout.json"))
    let folder = LauncherItem.folder(name: "Work", applicationIDs: ["a", "b"])
    let original = LauncherLayout(items: [folder], hiddenApplicationIDs: ["x", "y"], organizationVersion: 1, isManuallyArranged: true)
    try repository.save(original)
    let apps = (complete ? ["a", "b", "x", "y"] : ["x"]).map {
        InstalledApplication(id: $0, url: directory, name: $0, searchTerms: $0)
    }
    let model = LauncherModel(repository: repository, preferences: UserDefaults(suiteName: UUID().uuidString)!, scanApplications: {
        CatalogSnapshot(applications: apps, inaccessibleRoots: complete ? [] : [directory.path])
    })
    model.publishStatus = { _ in }
    model.restoreApplication(id: "x")
    model.restoreApplication(id: "x")
    #expect(try repository.load() == original)
    await model.refreshApplications().value
    let result = try repository.load()
    #expect(result.items.contains(folder))
    #expect(result.hiddenApplicationIDs == ["y"])
    #expect(result.items.flatMap(\.applicationIDs).filter { $0 == "x" }.count == 1)
}
