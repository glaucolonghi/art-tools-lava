// Renders the macOS app icon from Brand/longhi-academy-mark.svg into an .iconset folder.
import AppKit

let root = CommandLine.arguments[1], out = CommandLine.arguments[2]
let mark = NSImage(contentsOfFile: "\(root)/Brand/longhi-academy-mark.svg")!

func render(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: 1024, height: 1024)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    // Apple's grid: an 824 pt rounded square centred on 1024, with a soft shadow.
    let body = NSRect(x: 100, y: 100, width: 824, height: 824)
    let shape = NSBezierPath(roundedRect: body, xRadius: 185, yRadius: 185)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow(); shadow.shadowColor = NSColor.black.withAlphaComponent(0.28); shadow.shadowBlurRadius = 18; shadow.shadowOffset = NSSize(width: 0, height: -8)
    shadow.set()
    NSColor.white.setFill(); shape.fill()
    NSGraphicsContext.restoreGraphicsState()
    // Paper: white to a faint warm grey.
    NSGradient(starting: NSColor(white: 1, alpha: 1), ending: NSColor(red: 0.93, green: 0.93, blue: 0.95, alpha: 1))!.draw(in: shape, angle: -90)
    NSColor.black.withAlphaComponent(0.08).setStroke(); shape.lineWidth = 2; shape.stroke()
    // The mark, optically centred.
    let side: CGFloat = 520
    mark.draw(in: NSRect(x: 512 - side / 2, y: 512 - side / 2, width: side, height: side))
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    try! render(size).write(to: URL(fileURLWithPath: "\(out)/icon_\(size)x\(size).png"))
    try! render(size * 2).write(to: URL(fileURLWithPath: "\(out)/icon_\(size)x\(size)@2x.png"))
}
