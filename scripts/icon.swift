// Disegna l'icona di Schermo Agenti: schermo nero, anello verde tipo pomodoro
// e tre righe di stato in grigio. Uso: swift scripts/icon.swift <cartella.iconset>
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1])
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

func render(_ px: Int) -> Data {
    let s = CGFloat(px)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    // Fondo: quadrato arrotondato nero come un OLED spento, con un bordo appena visibile.
    let inset = s * 0.1
    let body = NSBezierPath(roundedRect: NSRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset),
                            xRadius: s * 0.18, yRadius: s * 0.18)
    NSColor.black.setFill(); body.fill()
    NSColor(white: 0.22, alpha: 1).setStroke(); body.lineWidth = max(1, s * 0.008); body.stroke()

    // Anello: traccia grigia e arco verde ai due terzi.
    let center = NSPoint(x: s * 0.5, y: s * 0.6)
    let r = s * 0.17, w = s * 0.045
    let track = NSBezierPath(); track.appendArc(withCenter: center, radius: r, startAngle: 0, endAngle: 360)
    track.lineWidth = w; NSColor(white: 0.18, alpha: 1).setStroke(); track.stroke()
    let arc = NSBezierPath(); arc.appendArc(withCenter: center, radius: r, startAngle: 90, endAngle: 90 - 240, clockwise: true)
    arc.lineWidth = w; arc.lineCapStyle = .round
    NSColor(red: 0.25, green: 0.72, blue: 0.42, alpha: 1).setStroke(); arc.stroke()

    // Tre righe di stato: pallino verde e testo grigio.
    for i in 0..<3 {
        let y = s * (0.33 - CGFloat(i) * 0.075)
        let dot = NSBezierPath(ovalIn: NSRect(x: s * 0.27, y: y - s * 0.016, width: s * 0.032, height: s * 0.032))
        (i < 2 ? NSColor(red: 0.25, green: 0.72, blue: 0.42, alpha: 1) : NSColor(white: 0.3, alpha: 1)).setFill(); dot.fill()
        let bar = NSBezierPath(roundedRect: NSRect(x: s * 0.33, y: y - s * 0.011, width: s * (0.38 - CGFloat(i) * 0.07), height: s * 0.022),
                               xRadius: s * 0.011, yRadius: s * 0.011)
        NSColor(white: i < 2 ? 0.42 : 0.26, alpha: 1).setFill(); bar.fill()
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for (name, px) in [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128),
                   ("128x128@2x", 256), ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)] {
    try! render(px).write(to: out.appendingPathComponent("icon_\(name).png"))
}
