import Testing
@testable import DockHover

@Suite("AX 远程元素 token")
struct AXRemoteElementTests {
    @Test("token 按 pid + 0 + 魔数 + elementID 的小端布局编码")
    func tokenLayout() {
        let bytes = [UInt8](AXRemoteElement.token(pid: 0x01020304, elementID: 0x0102030405060708))
        #expect(bytes.count == AXRemoteElement.TokenLayout.size)
        #expect(Array(bytes[0..<4]) == [0x04, 0x03, 0x02, 0x01])
        #expect(Array(bytes[4..<8]) == [0, 0, 0, 0])
        #expect(Array(bytes[8..<12]) == [0x6f, 0x63, 0x6f, 0x63])
        #expect(Array(bytes[12..<20]) == [0x08, 0x07, 0x06, 0x05, 0x04, 0x03, 0x02, 0x01])
    }

    @Test("没有目标窗口时不触发扫描")
    func emptyWindowSet() async {
        let found = await AXRemoteElement.windowElements(pid: 0, windowIDs: [])
        #expect(found.isEmpty)
    }
}
