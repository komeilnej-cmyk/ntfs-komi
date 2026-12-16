import AppKit
let out = CommandLine.arguments[1]
func render(_ px: Int, _ draw: (CGFloat) -> Void) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    draw(CGFloat(px) / 1024)
    NSGraphicsContext.restoreGraphicsState()
    return rep
}
func save(_ rep: NSBitmapImageRep, _ path: String) { try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path)) }
func logo(_ s: CGFloat, alpha: CGFloat = 1) {
    // background squircle
    let bg = NSRect(x: 100*s, y: 100*s, width: 824*s, height: 824*s)
    let sh = NSShadow(); sh.shadowBlurRadius = 24*s; sh.shadowOffset = NSSize(width: 0, height: -10*s); sh.shadowColor = NSColor.black.withAlphaComponent(0.35*alpha)
    NSGraphicsContext.saveGraphicsState(); sh.set()
    let bgPath = NSBezierPath(roundedRect: bg, xRadius: 185*s, yRadius: 185*s)
    NSColor(calibratedRed: 0.08, green: 0.36, blue: 0.85, alpha: alpha).setFill(); bgPath.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(starting: NSColor(calibratedRed: 0.20, green: 0.55, blue: 1.0, alpha: alpha), ending: NSColor(calibratedRed: 0.05, green: 0.22, blue: 0.62, alpha: alpha))!.draw(in: bgPath, angle: -90)
    // drive body
    let body = NSRect(x: 215*s, y: 330*s, width: 594*s, height: 380*s)
    let bp = NSBezierPath(roundedRect: body, xRadius: 70*s, yRadius: 70*s)
    let sh2 = NSShadow(); sh2.shadowBlurRadius = 18*s; sh2.shadowOffset = NSSize(width: 0, height: -12*s); sh2.shadowColor = NSColor.black.withAlphaComponent(0.4*alpha)
    NSGraphicsContext.saveGraphicsState(); sh2.set(); NSColor.white.withAlphaComponent(alpha).setFill(); bp.fill(); NSGraphicsContext.restoreGraphicsState()
    NSGradient(starting: NSColor(white: 0.99, alpha: alpha), ending: NSColor(white: 0.80, alpha: alpha))!.draw(in: bp, angle: -90)
    // bottom strip + LED
    let strip = NSBezierPath(roundedRect: NSRect(x: 255*s, y: 365*s, width: 514*s, height: 50*s), xRadius: 25*s, yRadius: 25*s)
    NSColor(white: 0.62, alpha: alpha).setFill(); strip.fill()
    NSColor(calibratedRed: 0.2, green: 0.9, blue: 0.4, alpha: alpha).setFill()
    NSBezierPath(ovalIn: NSRect(x: 705*s, y: 375*s, width: 30*s, height: 30*s)).fill()
    // NT mark
    let font = NSFont.systemFont(ofSize: 230*s, weight: .heavy)
    let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor(calibratedRed: 0.06, green: 0.28, blue: 0.72, alpha: alpha), .kern: -6*s]
    let str = NSAttributedString(string: "NT", attributes: attrs)
    let sz = str.size()
    str.draw(at: NSPoint(x: 512*s - sz.width/2, y: 430*s + (270*s - sz.height)/2 + 6*s))
    // cable
    let cable = NSBezierPath(); cable.lineWidth = 26*s; cable.lineCapStyle = .round
    cable.move(to: NSPoint(x: 512*s, y: 710*s)); cable.curve(to: NSPoint(x: 700*s, y: 840*s), controlPoint1: NSPoint(x: 512*s, y: 800*s), controlPoint2: NSPoint(x: 620*s, y: 840*s))
    NSColor.white.withAlphaComponent(0.9*alpha).setStroke(); cable.stroke()
}
save(render(1024) { s in logo(s) }, out + "/icon_1024.png")
// installer background: logo bottom-left, faded
let W = 620, H = 418
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: W*2, pixelsHigh: H*2, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
rep.size = NSSize(width: W, height: H)
NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
NSGraphicsContext.current!.cgContext.translateBy(x: -10, y: -10)
logo(170.0/1024.0)
NSGraphicsContext.restoreGraphicsState()
save(rep, out + "/background.png")
