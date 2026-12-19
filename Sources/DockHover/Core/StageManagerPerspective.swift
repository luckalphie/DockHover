import CoreGraphics
import CoreImage
import Vision

/// 从透明边界拟合窗口四边，避免将窗口内部的内容误识别为窗口边缘。
actor StageManagerPerspective {
    enum Result {
        case straight(CGImage)
        case corrected(CGImage)
        case unavailable
    }

    private let context = CIContext(options: [.cacheIntermediates: false])

    func prepare(_ image: CGImage, aspectRatio: CGFloat?, knownProxy: Bool, possibleProxy: Bool) -> Result {
        if let corners = AlphaEdges(image: image)?.skewedCorners() {
            guard let corrected = correct(image, corners: corners, aspectRatio: aspectRatio) else { return .unavailable }
            return .corrected(corrected)
        }
        guard knownProxy || possibleProxy else { return .straight(image) }

        // 没有 AX 信息的窄侧栏窗口也可能是不透明截图，检查覆盖整张图的四边形。
        let request = VNDetectRectanglesRequest()
        request.maximumObservations = 4
        request.minimumAspectRatio = 0.15
        request.quadratureTolerance = 45
        request.minimumSize = 0.5
        request.minimumConfidence = 0.2
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        try? handler.perform([request])
        guard let rectangle = request.results?.max(by: {
            $0.boundingBox.width * $0.boundingBox.height < $1.boundingBox.width * $1.boundingBox.height
        }), rectangle.boundingBox.width * rectangle.boundingBox.height >= 0.65 else {
            return knownProxy ? .unavailable : .straight(image)
        }
        let topSkew = abs(rectangle.topLeft.y - rectangle.topRight.y)
        let bottomSkew = abs(rectangle.bottomLeft.y - rectangle.bottomRight.y)
        guard max(topSkew, bottomSkew) > 0.025 else { return .straight(image) }
        guard let corrected = correct(image, corners: [rectangle.topLeft, rectangle.topRight,
                                                     rectangle.bottomLeft, rectangle.bottomRight],
                                    aspectRatio: aspectRatio) else { return .unavailable }
        return .corrected(corrected)
    }

    private func correct(_ image: CGImage, corners: [CGPoint], aspectRatio: CGFloat?) -> CGImage? {
        guard corners.count == 4, let filter = CIFilter(name: "CIPerspectiveCorrection") else { return nil }
        filter.setValue(CIImage(cgImage: image), forKey: kCIInputImageKey)
        for (key, point) in zip(["inputTopLeft", "inputTopRight", "inputBottomLeft", "inputBottomRight"], corners) {
            filter.setValue(CIVector(x: point.x * CGFloat(image.width), y: point.y * CGFloat(image.height)), forKey: key)
        }
        guard var output = filter.outputImage, output.extent.height > 0, output.extent.width > 0 else { return nil }
        if let aspectRatio, aspectRatio.isFinite, aspectRatio > 0 {
            let currentAspect = output.extent.width / output.extent.height
            output = output.transformed(by: CGAffineTransform(scaleX: aspectRatio / currentAspect, y: 1))
        }
        return context.createCGImage(output, from: output.extent.integral)
    }
}

private struct AlphaEdges {
    private let width: Int
    private let height: Int
    private let pixels: [UInt8]

    init?(image: CGImage) {
        let scale = min(1, 160 / CGFloat(max(image.width, image.height)))
        let width = Int(CGFloat(image.width) * scale)
        let height = Int(CGFloat(image.height) * scale)
        guard width >= 16, height >= 16 else { return nil }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        self.width = width
        self.height = height
        self.pixels = pixels
    }

    private func opaque(_ x: Int, _ y: Int) -> Bool { pixels[(y * width + x) * 4 + 3] >= 64 }

    private struct Line {
        let slope: CGFloat
        let intercept: CGFloat
        let error: CGFloat
        func at(_ value: CGFloat) -> CGFloat { slope * value + intercept }
    }

    private func fit(_ points: [CGPoint]) -> Line? {
        guard points.count >= 5 else { return nil }
        let count = CGFloat(points.count)
        let x = points.reduce(0) { $0 + $1.x } / count
        let y = points.reduce(0) { $0 + $1.y } / count
        let variance = points.reduce(0) { $0 + ($1.x - x) * ($1.x - x) }
        guard variance > 0 else { return nil }
        let slope = points.reduce(0) { $0 + ($1.x - x) * ($1.y - y) } / variance
        let intercept = y - slope * x
        let error = points.map { abs($0.y - (slope * $0.x + intercept)) }.max() ?? .infinity
        return Line(slope: slope, intercept: intercept, error: error)
    }

    func skewedCorners() -> [CGPoint]? {
        var top = [CGPoint](), bottom = [CGPoint](), left = [CGPoint](), right = [CGPoint]()
        for fraction in [0.15, 0.27, 0.39, 0.5, 0.61, 0.73, 0.85] {
            let x = Int(CGFloat(width - 1) * fraction)
            if let first = (0..<height).first(where: { opaque(x, $0) }),
               let last = (0..<height).reversed().first(where: { opaque(x, $0) }) {
                top.append(CGPoint(x: CGFloat(x), y: CGFloat(first)))
                bottom.append(CGPoint(x: CGFloat(x), y: CGFloat(last)))
            }
        }
        // 上下边倾斜时，靠近顶部和底部的横向扫描会命中上下边。
        for fraction in [0.30, 0.36, 0.43, 0.5, 0.57, 0.64, 0.70] {
            let y = Int(CGFloat(height - 1) * fraction)
            if let first = (0..<width).first(where: { opaque($0, y) }),
               let last = (0..<width).reversed().first(where: { opaque($0, y) }) {
                left.append(CGPoint(x: CGFloat(y), y: CGFloat(first)))
                right.append(CGPoint(x: CGFloat(y), y: CGFloat(last)))
            }
        }
        guard let t = fit(top), let b = fit(bottom), let l = fit(left), let r = fit(right),
              t.error < 3, b.error < 3, l.error < 3, r.error < 3,
              max(abs(t.slope), abs(b.slope)) * CGFloat(width) > CGFloat(height) * 0.025 else { return nil }

        func intersection(_ horizontal: Line, _ vertical: Line) -> CGPoint? {
            let denominator = 1 - horizontal.slope * vertical.slope
            guard abs(denominator) > 0.1 else { return nil }
            let y = (horizontal.slope * vertical.intercept + horizontal.intercept) / denominator
            let x = vertical.at(y)
            guard x >= -3, x <= CGFloat(width + 2), y >= -3, y <= CGFloat(height + 2) else { return nil }
            return CGPoint(x: min(1, max(0, x / CGFloat(width))),
                           y: 1 - min(1, max(0, y / CGFloat(height))))
        }
        guard let tl = intersection(t, l), let tr = intersection(t, r),
              let bl = intersection(b, l), let br = intersection(b, r) else { return nil }
        return [tl, tr, bl, br]
    }
}
