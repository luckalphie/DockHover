import CoreGraphics

extension WindowCapture {
    nonisolated static func preferredThumbnail(_ prepared: StageManagerPerspective.Result, cached: Thumbnail?) -> Thumbnail {
        if case .straight(let image) = prepared, !isLikelyBlank(image) {
            return Thumbnail(image: image, state: .ready)
        }
        if case .corrected(let image) = prepared, !isLikelyBlank(image) {
            if let cached, cached.state == .cached, cached.image != nil { return cached }
            return Thumbnail(image: image, state: .corrected)
        }
        if var fallback = cached, fallback.image != nil {
            fallback.failure = .temporary
            return fallback
        }
        return Thumbnail(image: nil, state: .unavailable)
    }

    /// 台前调度隐藏窗口的代理表面可能返回全透明或单色图片，不能把它当成有效截图。
    nonisolated static func isLikelyBlank(_ image: CGImage) -> Bool {
        let width = min(image.width, 64)
        let height = min(image.height, 64)
        guard width > 0, height > 0 else { return true }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)
            else { return false }
            context.interpolationQuality = .low
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return true }
        var minimumLuma = 255
        var maximumLuma = 0
        var opaquePixels = 0
        for index in stride(from: 0, to: pixels.count, by: 4) {
            let alpha = Int(pixels[index + 3])
            guard alpha > 8 else { continue }
            opaquePixels += 1
            let luma = (Int(pixels[index]) * 299 + Int(pixels[index + 1]) * 587 + Int(pixels[index + 2]) * 114) / 1000
            minimumLuma = min(minimumLuma, luma)
            maximumLuma = max(maximumLuma, luma)
        }
        guard opaquePixels > width * height / 100 else { return true }
        return maximumLuma - minimumLuma < 6
    }
}
