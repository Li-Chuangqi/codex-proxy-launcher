import AppKit

let sizes = [16, 32, 128, 256, 512]
for size in sizes {
    for scale in [1, 2] {
        let n = size * scale
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)!
        NSGraphicsContext.current!.cgContext.scaleBy(x: CGFloat(n) / 1024, y: CGFloat(n) / 1024)
        let r = NSRect(x: 100, y: 100, width: 824, height: 824)
        let base = NSBezierPath(roundedRect: r, xRadius: 190, yRadius: 190)
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowOffset = NSSize(width: 0, height: -14)
        shadow.shadowColor = .black.withAlphaComponent(0.26)
        shadow.shadowBlurRadius = 30
        shadow.set()
        NSColor.black.setFill()
        base.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSGradient(
            starting: NSColor(srgbRed: 0.045, green: 0.1, blue: 0.19, alpha: 1),
            ending: NSColor(srgbRed: 0.14, green: 0.31, blue: 0.47, alpha: 1))!.draw(in: base, angle: 75)
        NSColor.white.withAlphaComponent(0.27).setStroke()
        base.lineWidth = 5
        base.stroke()
        func line(_ points: [NSPoint], _ color: NSColor, _ width: CGFloat) {
            let path = NSBezierPath()
            path.move(to: points[0])
            for p in points.dropFirst() { path.line(to: p) }
            path.lineWidth = width
            path.lineJoinStyle = .round
            path.lineCapStyle = .round
            color.setStroke()
            path.stroke()
        }
        let mint = NSColor(srgbRed: 0.30, green: 0.97, blue: 0.78, alpha: 1)
        line([NSPoint(x: 395, y: 665), NSPoint(x: 242, y: 512), NSPoint(x: 395, y: 359)], .white, 76)
        line([NSPoint(x: 629, y: 665), NSPoint(x: 782, y: 512), NSPoint(x: 629, y: 359)], .white, 76)
        line([NSPoint(x: 450, y: 505), NSPoint(x: 498, y: 457), NSPoint(x: 584, y: 565)], mint, 53)
        NSGraphicsContext.restoreGraphicsState()
        let name = "\(CommandLine.arguments[1])/icon_\(size)x\(size)\(scale==2 ? "@2x" : "").png"
        try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: name))
    }
}
