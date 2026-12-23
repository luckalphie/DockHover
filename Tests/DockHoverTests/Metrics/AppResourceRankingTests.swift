import Testing
import Foundation
@testable import DockHover

@Suite("系统监控排行")
struct AppResourceRankingTests {
    @Test("Chrome / WeChat 的 Helper 进程归到最外层 App 包")
    func appBundlePathGrouping() {
        let chromeHelper = "/Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Framework.framework/Versions/159.0.8154.108/Helpers/Google Chrome Helper (Aperitif Renderer).app/Contents/MacOS/Google Chrome Helper (Aperitif Renderer)"
        #expect(AppResourcePath.appBundlePath(forExecutablePath: chromeHelper) == "/Applications/Google Chrome.app")
        let weChatAppEx = "/Applications/WeChat.app/Contents/MacOS/WeChatAppEx.app/Contents/MacOS/WeChatAppEx"
        #expect(AppResourcePath.appBundlePath(forExecutablePath: weChatAppEx) == "/Applications/WeChat.app")
        #expect(AppResourcePath.appBundlePath(forExecutablePath: "/usr/bin/python3") == nil)
        #expect(AppResourcePath.appBundlePath(forExecutablePath: "relative/path") == nil)

        // 系统组件目录名里含 ".app"（如 com.apple.*）不能被误判成 App 包。
        let webKitService = "/System/Library/Frameworks/WebKit.framework/Versions/A/XPCServices/com.apple.WebKit.Networking.xpc/Contents/MacOS/com.apple.WebKit.Networking"
        #expect(AppResourcePath.appBundlePath(forExecutablePath: webKitService) == nil)
        #expect(AppResourcePath.isAppBundleComponent("com.apple.WebKit.Networking.xpc") == false)
        #expect(AppResourcePath.isAppBundleComponent("Foo.app") == true)
        #expect(AppResourcePath.isAppBundleComponent("Foo.app.bundle") == true)

        // App 未运行时，包内被其他工具拉起的可执行文件按进程本身显示，不冒用 App 名。
        let sourcekitLSP = "/Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/sourcekit-lsp"
        let standalone = AppResourcePath.processGroup(forExecutablePath: sourcekitLSP) { _ in false }
        #expect(standalone?.id == sourcekitLSP)
        #expect(standalone?.bundlePath == nil)
        let attributed = AppResourcePath.processGroup(forExecutablePath: sourcekitLSP) { $0 == "/Applications/Xcode.app" }
        #expect(attributed?.id == "/Applications/Xcode.app")
        #expect(attributed?.bundlePath == "/Applications/Xcode.app")
        #expect(AppResourcePath.processGroup(forExecutablePath: "/usr/bin/python3") { _ in true } == nil)
    }

    @Test("从 App 包路径取显示名")
    func appDisplayName() {
        #expect(AppResourcePath.appDisplayName(forBundlePath: "/Applications/Google Chrome.app") == "Google Chrome")
        #expect(AppResourcePath.appDisplayName(forBundlePath: "/Applications/IntelliJ IDEA CE.app") == "IntelliJ IDEA CE")
        #expect(AppResourcePath.appDisplayName(forBundlePath: "/private/var/folders/x/Microsoft Edge.app.bundle") == "Microsoft Edge")
    }

    @Test("内存容量格式")
    func byteCountFormatting() {
        #expect(MetricsFormat.byteCount(1024 * 1024 * 1024) == "1.00 GB")
        #expect(MetricsFormat.byteCount(950 * 1024 * 1024) == "950 MB")
        #expect(MetricsFormat.byteCount(2048) == "2 KB")
    }

    @Test("解析 nettop 每进程 CSV 快照")
    func nettopSnapshotParsing() {
        let text = """
        time,,bytes_in,bytes_out,
        14:16:28.407294,launchd.1,123,456,
        14:16:28.407295,Google Chrome H.1036,1000,2000,
        14:16:28.407296,中文.app.7890,10,20,
        """
        let snapshot = PerAppNetworkSampler.parseSnapshot(text)
        #expect(snapshot.count == 3)
        #expect(snapshot[1] == PerAppNetworkSampler.Counters(received: 123, sent: 456))
        #expect(snapshot[1036] == PerAppNetworkSampler.Counters(received: 1000, sent: 2000))
        #expect(snapshot[7890] == PerAppNetworkSampler.Counters(received: 10, sent: 20))
    }

    @Test("网速排行保留前 25 个 App，没有网速的留在后面不删除")
    func networkRankingKeepsTopApps() {
        func app(_ id: String, up: Double = 0, down: Double = 0) -> AppNetworkUsage {
            AppNetworkUsage(id: id, name: id, icon: nil,
                            uploadBytesPerSecond: up, downloadBytesPerSecond: down)
        }
        let previous = [app("a", up: 10, down: 10), app("b", up: 5, down: 5), app("c", up: 1, down: 1)]
        let current = [app("b", up: 100, down: 100), app("d", up: 50, down: 50)]
        let merged = AppNetworkRanking.merged(previous: previous, current: current)
        #expect(merged.map(\.id) == ["b", "d", "a", "c"])
        #expect(merged.first(where: { $0.id == "a" })?.totalBytesPerSecond == 0)

        let many = (0..<25).map { app("old\($0)", up: Double(25 - $0), down: 0) }
        let withNew = AppNetworkRanking.merged(previous: many, current: [app("new", up: 100, down: 0)])
        #expect(withNew.count == 25)
        #expect(withNew.first?.id == "new")
        #expect(withNew.contains { $0.id == "old24" } == false)
    }
}
