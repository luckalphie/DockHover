import AppKit
import CryptoKit
import ImageIO

/// 剪贴板图片的读取与格式转换：从剪贴板取图、统一成 PNG、读取像素尺寸与内容哈希。
/// 只读图片头信息拿尺寸，不解码整张图片像素。
enum ClipboardImagePasteboard {
    /// 从剪贴板读取的图片（已统一为 PNG 编码）。
    struct PastedImage: Equatable {
        let data: Data
        let pixelWidth: Int
        let pixelHeight: Int
        let contentHash: String
    }

    /// 读取剪贴板中的图片并统一转成 PNG；没有图片或无法解码时返回 nil。
    /// 优先使用剪贴板自带的 PNG，其次把 TIFF 转成 PNG。
    static func pastedImage(from pasteboard: NSPasteboard) -> PastedImage? {
        if let png = pasteboard.data(forType: .png), let image = pastedImage(pngData: png) {
            return image
        }
        return convert(png: nil, tiff: pasteboard.data(forType: .tiff))
    }

    static func convert(png: Data?, tiff: Data?) -> PastedImage? {
        if let png, let image = pastedImage(pngData: png) { return image }
        guard let tiff,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else { return nil }
        return pastedImage(pngData: png)
    }

    /// 把 PNG 数据解析为可记录的图片：只读头信息取像素尺寸，并计算内容哈希。
    static func pastedImage(pngData: Data) -> PastedImage? {
        guard let size = pixelSize(of: pngData), size.width > 0, size.height > 0 else { return nil }
        let digest = SHA256.hash(data: pngData)
        let hash = digest.map { String(format: "%02x", $0) }.joined()
        return PastedImage(data: pngData, pixelWidth: size.width, pixelHeight: size.height, contentHash: hash)
    }

    /// 读取图片头信息中的像素尺寸（不创建位图、不解码像素）。
    static func pixelSize(of data: Data) -> (width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) > 0,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue else { return nil }
        return (width, height)
    }

    /// 生成写回剪贴板用的条目：PNG 数据立即写入；TIFF 表示按需转换（提供方在目标应用读取时才解码）。
    static func pasteboardItem(pngData: Data) -> NSPasteboardItem {
        let item = NSPasteboardItem()
        item.setData(pngData, forType: .png)
        item.setDataProvider(ClipboardImageTiffProvider(pngData: pngData), forTypes: [.tiff])
        return item
    }

    /// 把 PNG 转成 TIFF（按需调用，避免点击复制时在主线程解码整张大图）。
    static func tiffData(fromPNG pngData: Data) -> Data? {
        guard let rep = NSBitmapImageRep(data: pngData) else { return nil }
        return rep.representation(using: .tiff, properties: [:])
    }
}

/// 剪贴板 TIFF 表示的按需提供方：仅在目标应用读取 `.tiff` 时才把 PNG 转成 TIFF。
private final class ClipboardImageTiffProvider: NSObject, NSPasteboardItemDataProvider {
    private let pngData: Data

    init(pngData: Data) {
        self.pngData = pngData
    }

    func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
        guard type == .tiff, let tiff = ClipboardImagePasteboard.tiffData(fromPNG: pngData) else { return }
        item.setData(tiff, forType: .tiff)
    }
}
