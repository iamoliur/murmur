import AppKit

// Draws the Murmur app icon: five soft sound bars on a deep blue squircle.
let size: CGFloat = 1024
let image = NSImage(size: NSSize(width: size, height: size))
image.lockFocus()
let rect = NSRect(x: 100, y: 100, width: 824, height: 824)
let squircle = NSBezierPath(roundedRect: rect, xRadius: 185, yRadius: 185)
NSGraphicsContext.current?.saveGraphicsState()
let shadow = NSShadow()
shadow.shadowColor = NSColor.black.withAlphaComponent(0.3)
shadow.shadowBlurRadius = 24
shadow.shadowOffset = NSSize(width: 0, height: -10)
shadow.set()
NSColor(red: 0.10, green: 0.16, blue: 0.34, alpha: 1).setFill()
squircle.fill()
NSGraphicsContext.current?.restoreGraphicsState()
NSGradient(colors: [NSColor(red: 0.30, green: 0.45, blue: 0.85, alpha: 1),
                    NSColor(red: 0.09, green: 0.14, blue: 0.32, alpha: 1)])!.draw(in: squircle, angle: -90)

let heights: [CGFloat] = [180, 330, 470, 290, 150]
let barW: CGFloat = 70, gap: CGFloat = 52
let total = CGFloat(heights.count) * barW + CGFloat(heights.count - 1) * gap
var x = (size - total) / 2
for h in heights {
    let bar = NSBezierPath(roundedRect: NSRect(x: x, y: (size - h) / 2, width: barW, height: h), xRadius: barW / 2, yRadius: barW / 2)
    NSColor.white.withAlphaComponent(0.95).setFill()
    bar.fill()
    x += barW + gap
}
image.unlockFocus()
let rep = NSBitmapImageRep(data: image.tiffRepresentation!)!
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
