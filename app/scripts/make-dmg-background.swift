// Draws the DMG window background at 2x (1320x800 for a 660x400 window).
// Usage: swift make-dmg-background.swift <out@2x.png>
import AppKit

let W: CGFloat = 1320, H: CGFloat = 800
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "background@2x.png"
let image = NSImage(size: NSSize(width: W, height: H))
image.lockFocus()
let ctx = NSGraphicsContext.current!.cgContext

// Soft light gradient
let colors = [NSColor(srgbRed: 0.97, green: 0.97, blue: 1.0, alpha: 1).cgColor,
              NSColor(srgbRed: 0.90, green: 0.90, blue: 0.98, alpha: 1).cgColor] as CFArray
ctx.drawLinearGradient(CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1])!,
                       start: CGPoint(x: 0, y: H), end: CGPoint(x: 0, y: 0), options: [])

let indigo = NSColor(srgbRed: 0.30, green: 0.27, blue: 0.85, alpha: 1)

func text(_ s: String, size: CGFloat, weight: NSFont.Weight, color: NSColor, centerY: CGFloat) {
    let p = NSMutableParagraphStyle(); p.alignment = .center
    let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: size, weight: weight),
                                                .foregroundColor: color, .paragraphStyle: p]
    let str = NSAttributedString(string: s, attributes: attrs)
    let h = str.size().height
    str.draw(in: CGRect(x: 0, y: centerY - h / 2, width: W, height: h))
}

// Title (window y=70 from top)
text("Drag Doppel to Applications", size: 44, weight: .semibold, color: NSColor(white: 0.15, alpha: 1), centerY: H - 130)
text("or just open Doppel: it moves itself there", size: 24, weight: .regular, color: NSColor(white: 0.4, alpha: 1), centerY: H - 190)

// Arrow between the two icons (icons centered at x=165 and x=495, y=200 in window points)
let y = H - 400
ctx.setStrokeColor(indigo.withAlphaComponent(0.75).cgColor)
ctx.setLineWidth(10); ctx.setLineCap(.round); ctx.setLineDash(phase: 0, lengths: [2, 24])
ctx.move(to: CGPoint(x: 520, y: y)); ctx.addLine(to: CGPoint(x: 770, y: y)); ctx.strokePath()
ctx.setLineDash(phase: 0, lengths: [])
ctx.setFillColor(indigo.withAlphaComponent(0.85).cgColor)
ctx.move(to: CGPoint(x: 810, y: y)); ctx.addLine(to: CGPoint(x: 762, y: y + 30)); ctx.addLine(to: CGPoint(x: 762, y: y - 30))
ctx.closePath(); ctx.fillPath()

// Footer
text("Blocked by macOS? System Settings › Privacy & Security › Open Anyway", size: 23, weight: .medium,
     color: NSColor(srgbRed: 0.30, green: 0.27, blue: 0.85, alpha: 1), centerY: 110)
text("Unofficial · not affiliated with Anthropic", size: 20, weight: .regular,
     color: NSColor(white: 0.5, alpha: 1), centerY: 66)
image.unlockFocus()

let rep = NSBitmapImageRep(data: image.tiffRepresentation!)!
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
