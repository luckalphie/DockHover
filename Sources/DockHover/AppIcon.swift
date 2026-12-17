import AppKit

@MainActor
enum AppIcon {
    static func image(size: CGFloat) -> NSImage {
        NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            draw(in: rect)
            return true
        }
    }

    private static func draw(in rect: CGRect) {
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        let scale = rect.width / 512
        let transform = NSAffineTransform()
        transform.scale(by: scale)
        transform.concat()
        let background = NSBezierPath(roundedRect: CGRect(x: 26, y: 26, width: 460, height: 460), xRadius: 110, yRadius: 110)
        NSGradient(starting: NSColor(calibratedRed: 0.16, green: 0.49, blue: 0.98, alpha: 1), ending: NSColor(calibratedRed: 0.30, green: 0.24, blue: 0.85, alpha: 1))?.draw(in: background, angle: -80)
        NSColor.white.withAlphaComponent(0.12).setFill()
        NSBezierPath(roundedRect: CGRect(x: 95, y: 113, width: 322, height: 67), xRadius: 25, yRadius: 25).fill()
        for index in 0..<4 {
            NSColor.white.withAlphaComponent(index == 1 ? 1 : 0.43).setFill()
            NSBezierPath(roundedRect: CGRect(x: 123 + index * 68, y: 128, width: 42, height: 37), xRadius: 10, yRadius: 10).fill()
        }
        NSColor.white.withAlphaComponent(0.35).setFill()
        NSBezierPath(roundedRect: CGRect(x: 204, y: 247, width: 185, height: 128), xRadius: 22, yRadius: 22).fill()
        NSColor.white.setFill()
        NSBezierPath(roundedRect: CGRect(x: 121, y: 220, width: 205, height: 145), xRadius: 23, yRadius: 23).fill()
        NSColor(calibratedRed: 0.24, green: 0.43, blue: 0.91, alpha: 1).setFill()
        NSBezierPath(roundedRect: CGRect(x: 137, y: 237, width: 173, height: 91), xRadius: 10, yRadius: 10).fill()
        let pointer = NSBezierPath()
        pointer.move(to: CGPoint(x: 300, y: 205))
        pointer.line(to: CGPoint(x: 300, y: 274))
        pointer.line(to: CGPoint(x: 350, y: 229))
        pointer.line(to: CGPoint(x: 327, y: 225))
        pointer.line(to: CGPoint(x: 316, y: 204))
        pointer.close()
        NSColor.white.setFill()
        NSColor(calibratedRed: 0.18, green: 0.24, blue: 0.63, alpha: 1).setStroke()
        pointer.lineWidth = 6
        pointer.stroke()
        pointer.fill()
    }

    static func exportIconset(to directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for points in [16, 32, 128, 256, 512] {
            for multiplier in [1, 2] {
                let pixels = points * multiplier
                guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                                                    samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
                      let context = NSGraphicsContext(bitmapImageRep: bitmap) else { throw WindowActionError.failed }
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = context
                draw(in: CGRect(x: 0, y: 0, width: pixels, height: pixels))
                context.flushGraphics()
                NSGraphicsContext.restoreGraphicsState()
                guard let png = bitmap.representation(using: .png, properties: [:]) else { throw WindowActionError.failed }
                let suffix = multiplier == 2 ? "@2x" : ""
                try png.write(to: directory.appendingPathComponent("icon_\(points)x\(points)\(suffix).png"))
            }
        }
    }
}
