// Draws Resources/AppIcon.icns: run `swift tools/icon/make-icon.swift` from the project root.
import AppKit

func render(_ side: CGFloat) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(side), pixelsHigh: Int(side), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let inset = side * 0.1, rect = NSRect(x: inset, y: inset, width: side - 2 * inset, height: side - 2 * inset)
    let shape = NSBezierPath(roundedRect: rect, xRadius: rect.width * 0.225, yRadius: rect.width * 0.225)
    NSGraphicsContext.current?.saveGraphicsState()
    let shadow = NSShadow(); shadow.shadowBlurRadius = side * 0.03; shadow.shadowOffset = NSSize(width: 0, height: -side * 0.012)
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.35); shadow.set()
    NSColor.black.setFill(); shape.fill()
    NSGraphicsContext.current?.restoreGraphicsState()
    NSGradient(colors: [NSColor(red: 0.20, green: 0.80, blue: 0.95, alpha: 1), NSColor(red: 0.36, green: 0.36, blue: 0.95, alpha: 1), NSColor(red: 0.95, green: 0.40, blue: 0.65, alpha: 1)])!
        .draw(in: shape, angle: -45)
    // soft fan silhouette behind the panda
    if let fan = NSImage(systemSymbolName: "fan.fill", accessibilityDescription: nil)?
        .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: rect.width * 0.62, weight: .bold).applying(.init(paletteColors: [.white]))) {
        fan.draw(in: NSRect(x: rect.midX - fan.size.width / 2, y: rect.midY - fan.size.height / 2, width: fan.size.width, height: fan.size.height),
                 from: .zero, operation: .sourceOver, fraction: 0.28)
    }
    let panda = NSAttributedString(string: "🐼", attributes: [.font: NSFont.systemFont(ofSize: rect.width * 0.52)])
    let size = panda.size()
    panda.draw(at: NSPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2 - rect.width * 0.02))
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let folder = URL(fileURLWithPath: "Resources/AppIcon.iconset")
try? FileManager.default.removeItem(at: folder)
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = scale == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
        try render(CGFloat(base * scale)).representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(name))
    }
}
