import AppKit
import Sparkle

@MainActor
final class UpdateChecker: NSObject, SPUStandardUserDriverDelegate {
    static let shared = UpdateChecker()
    private lazy var controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: self)

    @objc func checkForUpdates(_ sender: Any?) {
        controller.checkForUpdates(sender)
    }

    nonisolated func standardUserDriverWillShowReleaseNotesText(
        _ releaseNotesAttributedString: NSAttributedString,
        forUpdate update: SUAppcastItem,
        withBundleDisplayVersion bundleDisplayVersion: String,
        bundleVersion: String
    ) -> NSAttributedString? {
        ReleaseNotesLocalizer.localized(releaseNotesAttributedString, chinese: DockHoverLanguage.isChinese)
    }
}
