import Testing
import Foundation
@testable import DockHover

@Suite("剪贴板历史逻辑")
struct ClipboardHistoryTests {
    private func item(_ text: String, at date: TimeInterval, app: String? = nil) -> ClipboardItem {
        ClipboardItem(text: text, sourceApp: app, createdAt: Date(timeIntervalSince1970: date))
    }

    @Test("归一化去掉首尾空白，空内容返回 nil，超长文本返回 nil 不记录")
    func normalization() {
        #expect(ClipboardHistoryLogic.normalized("  hello \n") == "hello")
        #expect(ClipboardHistoryLogic.normalized("   \n\t ") == nil)
        let long = String(repeating: "a", count: ClipboardHistoryLogic.maxTextLength + 10)
        #expect(ClipboardHistoryLogic.normalized(long) == nil)
        let exact = String(repeating: "a", count: ClipboardHistoryLogic.maxTextLength)
        #expect(ClipboardHistoryLogic.normalized(exact)?.count == ClipboardHistoryLogic.maxTextLength)
    }

    @Test("可配置的单条最大长度：超过上限的文本不记录")
    func configurableMaxLength() {
        #expect(ClipboardHistoryLogic.normalized("abcdef", maxLength: 3) == nil)
        #expect(ClipboardHistoryLogic.normalized("abcdef", maxLength: 6) == "abcdef")
        #expect(ClipboardHistoryLogic.normalized("  abc  ", maxLength: 10) == "abc")
        let items = ClipboardHistoryLogic.inserting([], text: "abcdefghij", sourceApp: nil,
                                                    sourceBundleID: nil, maxTextLength: 4)
        #expect(items.isEmpty)
        let kept = ClipboardHistoryLogic.inserting([], text: "abcd", sourceApp: nil,
                                                   sourceBundleID: nil, maxTextLength: 4)
        #expect(kept.first?.text == "abcd")
    }

    @Test("记录文本时清除两端空白，并与去除空白后的内容去重")
    func trimsWhitespaceOnRecord() {
        var items = ClipboardHistoryLogic.inserting([], text: "  hello world \n\t ", sourceApp: nil,
                                                    sourceBundleID: nil, date: Date(timeIntervalSince1970: 100))
        #expect(items.count == 1)
        #expect(items[0].text == "hello world")
        items = ClipboardHistoryLogic.inserting(items, text: "hello world", sourceApp: nil,
                                                sourceBundleID: nil, date: Date(timeIntervalSince1970: 200))
        #expect(items.count == 1)
        #expect(items[0].text == "hello world")
    }

    @Test("剪贴板列表：相同内容去重并移到最前")
    func clipboardDedupeMovesToTop() {
        var items = [item("first", at: 100), item("second", at: 200)]
        items = ClipboardHistoryLogic.inserting(items, text: "second", sourceApp: "Safari", sourceBundleID: "com.apple.Safari", date: Date(timeIntervalSince1970: 300))
        #expect(items.count == 2)
        #expect(items[0].text == "second")
        #expect(items[0].sourceApp == "Safari")
        #expect(items[0].createdAt == Date(timeIntervalSince1970: 300))
        #expect(items[1].text == "first")
    }

    @Test("空白内容不会插入")
    func blankIgnored() {
        let items = [item("keep", at: 100)]
        #expect(ClipboardHistoryLogic.inserting(items, text: "  \n ", sourceApp: nil, sourceBundleID: nil) == items)
    }

    @Test("剪贴板列表超过 100 条时淘汰最旧条目")
    func clipboardLimitTrimsOldest() {
        // 数组按新到旧排列：index 0 最新，index 99 最旧。
        var items = [ClipboardItem]()
        for i in 0..<100 {
            items.append(item("item-\(i)", at: TimeInterval(100 - i)))
        }
        let updated = ClipboardHistoryLogic.inserting(items, text: "new", sourceApp: nil, sourceBundleID: nil,
                                                      date: Date(timeIntervalSince1970: 200))
        #expect(updated.count == 100)
        #expect(updated.first?.text == "new")
        #expect(updated.contains { $0.text == "item-0" })
        #expect(!updated.contains { $0.text == "item-99" }) // 最旧条目被淘汰
    }

    @Test("置顶列表独立去重：重复置顶同一内容不产生副本")
    func pinnedDedupe() {
        var pinned = [ClipboardItem]()
        pinned = ClipboardHistoryLogic.pinning(pinned, item: item("same", at: 100))
        pinned = ClipboardHistoryLogic.pinning(pinned, item: item("other", at: 200))
        pinned = ClipboardHistoryLogic.pinning(pinned, item: item("same", at: 300))
        #expect(pinned.count == 2)
        #expect(pinned.map(\.text) == ["other", "same"])
        #expect(ClipboardHistoryLogic.isPinned(pinned, text: "same"))
        #expect(!ClipboardHistoryLogic.isPinned(pinned, text: "missing"))
    }

    @Test("收藏条数超过上限时淘汰最旧的收藏")
    func favoriteLimit() {
        var pinned = [ClipboardItem]()
        for i in 0..<5 {
            pinned = ClipboardHistoryLogic.pinning(pinned, item: item("f-\(i)", at: TimeInterval(i)), limit: 3)
        }
        #expect(pinned.map(\.text) == ["f-4", "f-3", "f-2"])
    }

    @Test("置顶不影响剪贴板列表，取消置顶也不影响剪贴板列表")
    func pinDoesNotAffectClipboardList() {
        var items = [item("a", at: 100), item("b", at: 200)]
        var pinned = [ClipboardItem]()
        pinned = ClipboardHistoryLogic.pinning(pinned, item: items[1])
        #expect(items.map(\.text) == ["a", "b"]) // 置顶后仍留在剪贴板列表
        #expect(pinned.map(\.text) == ["b"])
        let pinnedID = pinned[0].id
        pinned = ClipboardHistoryLogic.unpinning(pinned, id: pinnedID)
        #expect(pinned.isEmpty)
        #expect(items.map(\.text) == ["a", "b"]) // 取消置顶后剪贴板列表不变
        // 置顶文本再次复制：只更新剪贴板列表（去重置顶），置顶列表不受影响
        pinned = ClipboardHistoryLogic.pinning(pinned, item: items[1])
        items = ClipboardHistoryLogic.inserting(items, text: "b", sourceApp: nil, sourceBundleID: nil,
                                                date: Date(timeIntervalSince1970: 400))
        #expect(items.map(\.text) == ["b", "a"])
        #expect(pinned.map(\.text) == ["b"])
    }

    @Test("取消收藏：历史里没有同文本时插到顶部并保留来源")
    func restoringFromFavoriteInsertsAtTopWhenMissing() {
        let items = [item("a", at: 200), item("b", at: 100)]
        let favorite = ClipboardItem(text: "fav", sourceApp: "Safari", sourceBundleID: "com.apple.Safari",
                                     createdAt: Date(timeIntervalSince1970: 50))
        let restored = ClipboardHistoryLogic.restoringFromFavorite(
            items, item: favorite, date: Date(timeIntervalSince1970: 400), limit: 100
        )
        #expect(restored.map(\.text) == ["fav", "a", "b"])
        #expect(restored[0].sourceApp == "Safari")
        #expect(restored[0].sourceBundleID == "com.apple.Safari")
        #expect(restored[0].createdAt == Date(timeIntervalSince1970: 400))
    }

    @Test("取消收藏：历史里已有同文本时原地不动，不重复也不换顺序")
    func restoringFromFavoriteLeavesExistingInPlace() {
        let existing = item("same", at: 100)
        let items = [item("a", at: 300), existing, item("b", at: 50)]
        let favorite = ClipboardItem(text: "same", sourceApp: "Notes",
                                     createdAt: Date(timeIntervalSince1970: 999))
        let restored = ClipboardHistoryLogic.restoringFromFavorite(
            items, item: favorite, date: Date(timeIntervalSince1970: 1000), limit: 100
        )
        #expect(restored.map(\.id) == items.map(\.id))
        #expect(restored.map(\.text) == ["a", "same", "b"])
        #expect(restored[1].createdAt == Date(timeIntervalSince1970: 100))
    }

    @Test("取消收藏补回历史仍遵守历史条数上限，淘汰最旧条目")
    func restoringFromFavoriteRespectsLimit() {
        let items = [item("a", at: 300), item("b", at: 200), item("c", at: 100)]
        let favorite = item("fav", at: 50)
        let restored = ClipboardHistoryLogic.restoringFromFavorite(
            items, item: favorite, date: Date(timeIntervalSince1970: 400), limit: 3
        )
        #expect(restored.map(\.text) == ["fav", "a", "b"])
    }

    @Test("取消收藏补回历史时按条目实际长度放宽上限，已收藏过的长文本不会丢失")
    func restoringFromFavoriteKeepsLongText() {
        let long = String(repeating: "x", count: 20)
        let favorite = item(long, at: 50)
        let restored = ClipboardHistoryLogic.restoringFromFavorite(
            [], item: favorite, date: Date(timeIntervalSince1970: 400), limit: 100, maxTextLength: long.count
        )
        #expect(restored.map(\.text) == [long])
    }

    @Test("备注归一化：去首尾空白，空内容为 nil，超长截断为短名")
    func normalizedNote() {
        #expect(ClipboardHistoryLogic.normalizedNote("  工作邮箱 \n") == "工作邮箱")
        #expect(ClipboardHistoryLogic.normalizedNote("   \n\t") == nil)
        #expect(ClipboardHistoryLogic.normalizedNote(nil) == nil)
        let long = String(repeating: "备", count: ClipboardHistoryLogic.maxNoteLength + 5)
        #expect(ClipboardHistoryLogic.normalizedNote(long)?.count == ClipboardHistoryLogic.maxNoteLength)
    }

    @Test("设置备注只修改目标收藏条目，空备注等同清除")
    func settingNote() {
        let first = item("first", at: 100)
        let second = item("second", at: 200)
        let items = [second, first]
        let noted = ClipboardHistoryLogic.settingNote(items, id: first.id, note: "  常用地址  ")
        #expect(noted[1].note == "常用地址")
        #expect(noted[0].note == nil)
        let cleared = ClipboardHistoryLogic.settingNote(noted, id: first.id, note: "   ")
        #expect(cleared[1].note == nil)
        #expect(ClipboardHistoryLogic.settingNote(items, id: UUID(), note: "x") == items)
    }

    @Test("搜索同时匹配备注")
    func filteringMatchesNote() {
        var noteItem = item("https://example.com/very/long/path", at: 100)
        noteItem.note = "工作邮箱"
        let items = [item("plain text", at: 200), noteItem]
        #expect(ClipboardHistoryLogic.filtered(items, query: "邮箱").map(\.id) == [noteItem.id])
        #expect(ClipboardHistoryLogic.filtered(items, query: "EXAMPLE").count == 1)
    }

    @Test("旧数据没有 note 字段也能正常解码，备注随条目持久化")
    func noteCodableCompatibility() throws {
        let legacyJSON = """
        {"id":"11111111-1111-1111-1111-111111111111","text":"hello","createdAt":0}
        """
        let legacy = try JSONDecoder().decode(ClipboardItem.self, from: Data(legacyJSON.utf8))
        #expect(legacy.text == "hello")
        #expect(legacy.note == nil)
        var noted = item("hello", at: 100)
        noted.note = "问候"
        let data = try JSONEncoder().encode(noted)
        let decoded = try JSONDecoder().decode(ClipboardItem.self, from: data)
        #expect(decoded.note == "问候")
    }

    @Test("取消收藏补回历史只保留原文，不带收藏备注")
    func restoringFromFavoriteDropsNote() {
        var favorite = item("content", at: 50)
        favorite.note = "我的备注"
        let restored = ClipboardHistoryLogic.restoringFromFavorite(
            [], item: favorite, date: Date(timeIntervalSince1970: 400), limit: 100
        )
        #expect(restored.map(\.text) == ["content"])
        #expect(restored[0].note == nil)
    }

    @Test("搜索匹配正文与来源应用，不区分大小写，保持原有顺序")
    func filtering() {
        let items = [
            item("Hello World", at: 100, app: "Safari"),
            item("swift code", at: 300, app: "Xcode"),
            item("pinned hello", at: 50, app: "Notes"),
        ]
        #expect(ClipboardHistoryLogic.filtered(items, query: "HELLO").map(\.text) == ["Hello World", "pinned hello"])
        #expect(ClipboardHistoryLogic.filtered(items, query: "xcode").map(\.text) == ["swift code"])
        #expect(ClipboardHistoryLogic.filtered(items, query: "  ").count == 3)
    }

    @Test("点击条目后移到列表顶部并刷新时间")
    func movingToTop() {
        let first = item("first", at: 100)
        let second = item("second", at: 200)
        let third = item("third", at: 300)
        let items = [third, second, first]
        let moved = ClipboardHistoryLogic.movingToTop(items, id: first.id, date: Date(timeIntervalSince1970: 400))
        #expect(moved.map(\.text) == ["first", "third", "second"])
        #expect(moved[0].createdAt == Date(timeIntervalSince1970: 400))
        #expect(moved[0].id == first.id)
        #expect(ClipboardHistoryLogic.movingToTop(items, id: UUID()) == items)
    }

    @Test("删除条目只移除指定项")
    func removingItem() {
        let first = item("first", at: 100)
        let second = item("second", at: 200)
        let items = [second, first]
        let removed = ClipboardHistoryLogic.removing(items, id: first.id)
        #expect(removed.map(\.text) == ["second"])
        #expect(ClipboardHistoryLogic.removing(items, id: UUID()) == items)
    }

    @Test("敏感内容类型被跳过，普通文本类型正常记录")
    func privacyFilter() {
        #expect(ClipboardPrivacy.shouldIgnore(types: ["public.utf8-plain-text", "org.nspasteboard.ConcealedType"]))
        #expect(ClipboardPrivacy.shouldIgnore(types: ["org.nspasteboard.TransientType"]))
        #expect(ClipboardPrivacy.shouldIgnore(types: ["org.nspasteboard.AutoGeneratedType"]))
        #expect(ClipboardPrivacy.shouldIgnore(types: ["com.agilebits.onepassword"]))
        #expect(!ClipboardPrivacy.shouldIgnore(types: ["public.utf8-plain-text"]))
    }
}
