import AppKit

let size = NSSize(width: 1024, height: 1024)
let image = NSImage(size: size)
image.lockFocus()
NSColor.clear.setFill()
NSRect(origin: .zero, size: size).fill()
let shape = NSBezierPath(roundedRect: NSRect(x: 70, y: 70, width: 884, height: 884), xRadius: 200, yRadius: 200)
NSGradient(starting: NSColor(calibratedRed: 0.055, green: 0.058, blue: 0.075, alpha: 1), ending: NSColor(calibratedRed: 0.16, green: 0.17, blue: 0.20, alpha: 1))!.draw(in: shape, angle: 90)
NSColor.white.withAlphaComponent(0.10).setStroke()
shape.lineWidth = 3
shape.stroke()
shape.addClip()
let lavender = NSColor(calibratedRed: 0.78, green: 0.75, blue: 1, alpha: 1)
// Three records leaning in the crate, back to front.
for (index, center) in [NSPoint(x: 400, y: 560), NSPoint(x: 512, y: 590), NSPoint(x: 624, y: 560)].enumerated() {
    let radius: CGFloat = 215
    let disc = NSBezierPath(ovalIn: NSRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
    NSColor(calibratedRed: 0.09 + CGFloat(index) * 0.02, green: 0.09 + CGFloat(index) * 0.02, blue: 0.12 + CGFloat(index) * 0.02, alpha: 1).setFill()
    disc.fill()
    lavender.withAlphaComponent(0.55).setStroke()
    disc.lineWidth = 6
    disc.stroke()
    for groove in stride(from: radius - 40, through: 90, by: -34) {
        let ring = NSBezierPath(ovalIn: NSRect(x: center.x - groove, y: center.y - groove, width: groove * 2, height: groove * 2))
        NSColor.white.withAlphaComponent(0.06).setStroke()
        ring.lineWidth = 3
        ring.stroke()
    }
    let label = NSBezierPath(ovalIn: NSRect(x: center.x - 58, y: center.y - 58, width: 116, height: 116))
    NSColor(calibratedRed: 0.62, green: 0.56, blue: 0.94, alpha: 1).setFill()
    label.fill()
}
// The crate front, with a waveform cut through it.
let crate = NSBezierPath(roundedRect: NSRect(x: 190, y: 150, width: 644, height: 390), xRadius: 56, yRadius: 56)
NSGraphicsContext.saveGraphicsState()
let glow = NSShadow()
glow.shadowColor = NSColor(calibratedRed: 0.58, green: 0.52, blue: 1, alpha: 0.35)
glow.shadowBlurRadius = 40
glow.shadowOffset = .zero
glow.set()
lavender.setFill()
crate.fill()
NSGraphicsContext.restoreGraphicsState()
NSGradient(starting: NSColor(calibratedRed: 0.62, green: 0.56, blue: 0.94, alpha: 1), ending: NSColor(calibratedRed: 0.94, green: 0.93, blue: 1, alpha: 1))!.draw(in: crate, angle: 90)
let heights: [CGFloat] = [70, 130, 210, 270, 190, 240, 140, 80]
let waveform = NSBezierPath()
for (index, height) in heights.enumerated() {
    let rectangle = NSRect(x: 263 + CGFloat(index) * 64, y: 345 - height / 2, width: 34, height: height)
    waveform.append(NSBezierPath(roundedRect: rectangle, xRadius: 17, yRadius: 17))
}
NSColor(calibratedRed: 0.12, green: 0.12, blue: 0.16, alpha: 0.85).setFill()
waveform.fill()
image.unlockFocus()
let bitmap = NSBitmapImageRep(data: image.tiffRepresentation!)!
try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
