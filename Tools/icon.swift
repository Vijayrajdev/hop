import AppKit
let out = CommandLine.arguments[1]
for (pt, sc) in [(16,1),(16,2),(32,1),(32,2),(128,1),(128,2),(256,1),(256,2),(512,1),(512,2)] {
    let px = pt * sc, f = CGFloat(px) / 1024
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    func c(_ h: Int) -> NSColor { NSColor(srgbRed: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: 1) }
    c(0x01183B).setFill(); NSBezierPath(roundedRect: NSRect(x: 100*f, y: 100*f, width: 824*f, height: 824*f), xRadius: 185*f, yRadius: 185*f).fill()
    let p = NSBezierPath(); p.lineWidth = 56*f; p.lineCapStyle = .round
    p.move(to: NSPoint(x: 270*f, y: 400*f)); p.curve(to: NSPoint(x: 512*f, y: 400*f), controlPoint1: NSPoint(x: 300*f, y: 660*f), controlPoint2: NSPoint(x: 482*f, y: 660*f))
    p.curve(to: NSPoint(x: 754*f, y: 400*f), controlPoint1: NSPoint(x: 542*f, y: 760*f), controlPoint2: NSPoint(x: 724*f, y: 760*f))
    c(0x3C7FE5).setStroke(); p.stroke()
    for (x, r, h) in [(270, 62, 0xFFFFFF), (512, 62, 0xFFFFFF), (754, 82, 0xED1F7E)] { c(h).setFill()
        NSBezierPath(ovalIn: NSRect(x: CGFloat(x - r)*f, y: CGFloat(400 - r)*f, width: CGFloat(2*r)*f, height: CGFloat(2*r)*f)).fill() }
    NSGraphicsContext.restoreGraphicsState()
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(out)/icon_\(pt)x\(pt)\(sc == 2 ? "@2x" : "").png"))
}
