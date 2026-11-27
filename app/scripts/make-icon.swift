// Draws Doppel's app icon: two overlapping app windows on an indigo tile.
// Usage: swift make-icon.swift <out.png>
import AppKit

let size: CGFloat = 1024
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon.png"
let image = NSImage(size: NSSize(width: size, height: size))
image.lockFocus()
let ctx = NSGraphicsContext.current!.cgContext

// macOS icon grid: 824pt tile centered in 1024 with ~185pt corner radius.
let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
let tilePath = CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: NSColor.black.withAlphaComponent(0.3).cgColor)
ctx.addPath(tilePath); ctx.setFillColor(NSColor.black.cgColor); ctx.fillPath()
ctx.restoreGState()
ctx.saveGState()
ctx.addPath(tilePath); ctx.clip()
let colors = [NSColor(srgbRed: 0.36, green: 0.33, blue: 0.95, alpha: 1).cgColor,
              NSColor(srgbRed: 0.17, green: 0.12, blue: 0.48, alpha: 1).cgColor] as CFArray
let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1])!
ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: 924), end: CGPoint(x: 0, y: 100), options: [])
ctx.restoreGState()

func window(_ rect: CGRect, fill: NSColor, bar: NSColor, alpha: CGFloat) {
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 30, color: NSColor.black.withAlphaComponent(0.35).cgColor)
    let p = CGPath(roundedRect: rect, cornerWidth: 46, cornerHeight: 46, transform: nil)
    ctx.addPath(p); ctx.setFillColor(fill.withAlphaComponent(alpha).cgColor); ctx.fillPath()
    ctx.restoreGState()
    ctx.saveGState()
    ctx.addPath(CGPath(roundedRect: rect, cornerWidth: 46, cornerHeight: 46, transform: nil)); ctx.clip()
    ctx.setFillColor(bar.withAlphaComponent(alpha).cgColor)
    ctx.fill(CGRect(x: rect.minX, y: rect.maxY - 78, width: rect.width, height: 78))
    ctx.restoreGState()
    for (i, c) in [NSColor.systemRed, .systemYellow, .systemGreen].enumerated() {
        ctx.setFillColor(c.withAlphaComponent(alpha).cgColor)
        ctx.fillEllipse(in: CGRect(x: rect.minX + 34 + CGFloat(i) * 42, y: rect.maxY - 54, width: 28, height: 28))
    }
}

window(CGRect(x: 205, y: 330, width: 430, height: 400),
       fill: NSColor(white: 1, alpha: 1), bar: NSColor(srgbRed: 0.86, green: 0.86, blue: 0.93, alpha: 1), alpha: 0.55)
window(CGRect(x: 390, y: 215, width: 430, height: 400),
       fill: NSColor(white: 1, alpha: 1), bar: NSColor(srgbRed: 0.86, green: 0.86, blue: 0.93, alpha: 1), alpha: 1)
// content lines in the front window
ctx.setFillColor(NSColor(srgbRed: 0.36, green: 0.33, blue: 0.95, alpha: 0.85).cgColor)
for (i, w) in [300.0, 230.0, 270.0].enumerated() {
    ctx.addPath(CGPath(roundedRect: CGRect(x: 450, y: 450 - Double(i) * 70, width: w, height: 30),
                       cornerWidth: 15, cornerHeight: 15, transform: nil))
    ctx.fillPath()
}
image.unlockFocus()

let rep = NSBitmapImageRep(data: image.tiffRepresentation!)!
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
