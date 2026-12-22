import AppKit
import SwiftUI

@MainActor
enum DemoPreview {
    static let providers = AppProviderComposition.makeRegistry()

    static func model() -> PreviewModel {
        let model = PreviewModel()
        model.applicationName = DockHoverLanguage.text("Demo application · not real windows")
        model.applicationIcon = NSImage(systemSymbolName: "macwindow.on.rectangle", accessibilityDescription: nil)
        model.cardWidth = 240
        let element = AXUIElementCreateSystemWide()
        let specs: [(String, CGSize, NSColor, Bool)] = [
            (DockHoverLanguage.text("Workspace"), CGSize(width: 640, height: 400), .systemBlue, true),
            (DockHoverLanguage.text("Portrait document"), CGSize(width: 280, height: 500), .systemTeal, true),
            (DockHoverLanguage.text("Ultra-wide canvas"), CGSize(width: 900, height: 290), .systemIndigo, false)
        ]
        for (title, size, color, isOnCurrentDesktop) in specs {
            let window = AccessibleWindow(id: UUID(), element: element, title: title, frame: CGRect(origin: .zero, size: size), windowNumber: nil, isMinimized: false, canClose: false, canMinimize: false, isOnCurrentDesktop: isOnCurrentDesktop, locationLabel: isOnCurrentDesktop ? nil : DockHoverLanguage.format("Desktop %d", 2))
            model.windows.append(window)
            let image = illustration(size: size, accent: color)
            var rect = CGRect(origin: .zero, size: size)
            if let cgImage = image.cgImage(forProposedRect: &rect, context: nil, hints: nil) {
                model.thumbnails[window.id] = Thumbnail(image: cgImage, state: .ready)
            }
        }
        return model
    }

    private static func illustration(size: CGSize, accent: NSColor) -> NSImage {
        let image = NSImage(size: size)
        image.lockFocus()
        NSColor(calibratedWhite: 0.12, alpha: 1).setFill()
        NSBezierPath(roundedRect: CGRect(origin: .zero, size: size), xRadius: 12, yRadius: 12).fill()
        NSColor(calibratedWhite: 0.18, alpha: 1).setFill()
        NSBezierPath(rect: CGRect(x: 0, y: size.height - 36, width: size.width, height: 36)).fill()
        for (index, color) in [NSColor.systemRed, .systemYellow, .systemGreen].enumerated() {
            color.setFill()
            NSBezierPath(ovalIn: CGRect(x: 12 + index * 18, y: Int(size.height) - 24, width: 10, height: 10)).fill()
        }
        accent.withAlphaComponent(0.24).setFill()
        NSBezierPath(roundedRect: CGRect(x: 16, y: 18, width: size.width * 0.24, height: size.height - 70), xRadius: 8, yRadius: 8).fill()
        for row in 0..<5 {
            accent.withAlphaComponent(0.85 - Double(row) * 0.11).setFill()
            NSBezierPath(roundedRect: CGRect(x: size.width * 0.31, y: size.height - 77 - CGFloat(row) * 34, width: size.width * (row % 2 == 0 ? 0.59 : 0.41), height: 12), xRadius: 5, yRadius: 5).fill()
        }
        image.unlockFocus()
        return image
    }

    static func export(to url: URL) throws {
        let model = model()
        let host = NSHostingView(rootView: PreviewView(model: model, providers: providers))
        host.frame = CGRect(origin: .zero, size: model.panelSize)
        host.appearance = NSAppearance(named: .darkAqua)
        host.layoutSubtreeIfNeeded()
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { throw WindowActionError.failed }
        host.cacheDisplay(in: host.bounds, to: bitmap)
        guard let data = bitmap.representation(using: .png, properties: [:]) else { throw WindowActionError.failed }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
    }
}
