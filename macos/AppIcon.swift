import AppKit

let side: CGFloat = 1024
let icon = NSImage(size: NSSize(width: side, height: side), flipped: false) { _ in
    let tile = NSBezierPath(
        roundedRect: NSRect(x: 56, y: 56, width: 912, height: 912),
        xRadius: 218, yRadius: 218
    )
    let indigo = NSColor(srgbRed: 0.33, green: 0.28, blue: 0.76, alpha: 1)
    let ink = NSColor(srgbRed: 0.09, green: 0.08, blue: 0.23, alpha: 1)
    NSGradient(starting: indigo, ending: ink)?.draw(in: tile, angle: -48)

    let rim = NSBezierPath(
        roundedRect: NSRect(x: 63, y: 63, width: 898, height: 898),
        xRadius: 211, yRadius: 211
    )
    rim.lineWidth = 8
    NSColor.white.withAlphaComponent(0.19).setStroke()
    rim.stroke()

    let stem = NSBezierPath()
    stem.move(to: NSPoint(x: 326, y: 320))
    stem.line(to: NSPoint(x: 326, y: 704))
    stem.lineWidth = 106
    stem.lineCapStyle = .round
    NSColor(srgbRed: 0.98, green: 0.97, blue: 1, alpha: 1).setStroke()
    stem.stroke()

    NSGraphicsContext.saveGraphicsState()
    if let context = NSGraphicsContext.current?.cgContext {
        context.beginPath()
        context.move(to: CGPoint(x: 677, y: 704))
        context.addLine(to: CGPoint(x: 460, y: 512))
        context.addLine(to: CGPoint(x: 677, y: 320))
        context.setLineWidth(102)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.replacePathWithStrokedPath()
        context.clip()

        let frost = NSColor(srgbRed: 0.85, green: 0.97, blue: 1, alpha: 1)
        let lilac = NSColor(srgbRed: 0.66, green: 0.61, blue: 1, alpha: 1)
        NSGradient(starting: frost, ending: lilac)?.draw(
            from: NSPoint(x: 565, y: 735), to: NSPoint(x: 565, y: 285),
            options: [.drawsBeforeStartingLocation, .drawsAfterEndingLocation]
        )
    }
    NSGraphicsContext.restoreGraphicsState()
    return true
}

guard let destination = CommandLine.arguments.dropFirst().first,
      let data = icon.tiffRepresentation,
      let bitmap = NSBitmapImageRep(data: data),
      let png = bitmap.representation(using: .png, properties: [:]) else {
    fatalError("Could not render Kai’s icon.")
}
try png.write(to: URL(fileURLWithPath: destination))
