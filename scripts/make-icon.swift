// Draws the app icon and writes Resources/AppIcon.icns, plus .github/assets/icon.png for the README.
// Run: swift scripts/make-icon.swift
//
// A note and two lyric lines in white on a near-black body; flat, with the only glass being light
// along the edge (bright top-left, faint bottom-right).
//
// The body is the 824 rounded rect (corner 185) of Apple's macOS grid, centred on the 1024 canvas,
// with no shadow of its own. macOS 26 and later only accept an .icns whose shape matches theirs: a
// superellipse, or a baked-in shadow, gets the icon shrunk onto a grey plate. The system adds the shadow.
import AppKit

let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: alpha)
}

func capsule(_ r: CGRect) -> CGPath {
    CGPath(roundedRect: r, cornerWidth: r.height / 2, cornerHeight: r.height / 2, transform: nil)
}

/// Eighth note with its head centred on the origin (y down), about 470 tall.
func note() -> CGPath {
    let head = CGPath(ellipseIn: CGRect(x: -95, y: -70, width: 190, height: 140),
                      transform: [CGAffineTransform(rotationAngle: -0.36)])
    let stem = CGPath(roundedRect: CGRect(x: 54, y: -400, width: 36, height: 400), cornerWidth: 10, cornerHeight: 10, transform: nil)
    let flag = CGMutablePath()
    flag.move(to: CGPoint(x: 60, y: -400))
    flag.addCurve(to: CGPoint(x: 232, y: -168), control1: CGPoint(x: 110, y: -300), control2: CGPoint(x: 250, y: -270))
    flag.addCurve(to: CGPoint(x: 196, y: -40), control1: CGPoint(x: 226, y: -120), control2: CGPoint(x: 215, y: -70))
    flag.addCurve(to: CGPoint(x: 60, y: -260), control1: CGPoint(x: 220, y: -150), control2: CGPoint(x: 150, y: -230))
    flag.closeSubpath()
    return head.union(stem).union(flag)
}

func render(size: Int) -> CGImage {
    let s = CGFloat(size) / 1024
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: sRGB,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.translateBy(x: 0, y: CGFloat(size)); ctx.scaleBy(x: s, y: -s) // 1024 design units, y down

    func fill(_ p: CGPath, _ c: CGColor) { ctx.addPath(p); ctx.setFillColor(c); ctx.fillPath() }
    func gradient(in p: CGPath, _ colors: [CGColor], _ locations: [CGFloat], from: CGPoint, to: CGPoint) {
        ctx.saveGState(); ctx.addPath(p); ctx.clip()
        let g = CGGradient(colorsSpace: sRGB, colors: colors as CFArray, locations: locations)!
        ctx.drawLinearGradient(g, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        ctx.restoreGState()
    }

    let body = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 185, cornerHeight: 185, transform: nil)
    fill(body, color(0x1C1C1E))
    gradient(in: body, [color(0x2C2C2F), color(0x161618)], [0, 1], from: CGPoint(x: 512, y: 100), to: CGPoint(x: 512, y: 924))

    // Edge light: the inner half of a 7-unit stroke.
    let edge = body.copy(strokingWithWidth: 7, lineCap: .round, lineJoin: .round, miterLimit: 4)
    ctx.saveGState(); ctx.addPath(body); ctx.clip()
    gradient(in: edge, [color(0xFFFFFF, 0.45), color(0xFFFFFF, 0.04), color(0xFFFFFF, 0.04), color(0xFFFFFF, 0.16)],
             [0, 0.4, 0.6, 1], from: CGPoint(x: 100, y: 100), to: CGPoint(x: 924, y: 924))
    ctx.restoreGState()

    // Note and two lyric lines, scaled 1.4 around the group's centre.
    var t = CGAffineTransform(translationX: 512, y: 512).scaledBy(x: 1.4, y: 1.4).translatedBy(x: -515, y: -496)
    var noteAt = CGAffineTransform(translationX: 318, y: 556).scaledBy(x: 0.3, y: 0.3)
    fill(note().copy(using: &noteAt)!.copy(using: &t)!, color(0xFFFFFF))
    fill(capsule(CGRect(x: 420, y: 462, width: 320, height: 34)).copy(using: &t)!, color(0xFFFFFF))
    fill(capsule(CGRect(x: 420, y: 530, width: 210, height: 34)).copy(using: &t)!, color(0xFFFFFF, 0.45))
    return ctx.makeImage()!
}

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
let iconset = FileManager.default.temporaryDirectory.appendingPathComponent("AppIcon-\(getpid()).iconset")
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = scale == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
        let png = NSBitmapImageRep(cgImage: render(size: base * scale)).representation(using: .png, properties: [:])!
        try png.write(to: iconset.appendingPathComponent(name))
    }
}
let out = root.appendingPathComponent("Resources/AppIcon.icns")
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", iconset.path, "-o", out.path]
try p.run(); p.waitUntilExit()
try? FileManager.default.removeItem(at: iconset)
guard p.terminationStatus == 0 else { fatalError("iconutil failed") }
print("Wrote \(out.path)")

let png = root.appendingPathComponent(".github/assets/icon.png")
try FileManager.default.createDirectory(at: png.deletingLastPathComponent(), withIntermediateDirectories: true)
try NSBitmapImageRep(cgImage: render(size: 512)).representation(using: .png, properties: [:])!.write(to: png)
print("Wrote \(png.path)")
