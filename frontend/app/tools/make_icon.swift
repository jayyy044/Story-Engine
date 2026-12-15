// Draws the app icon at 1024 x 1024: a frame of film (graphite, sprocket holes) with
// two Story frames on it. The back one is crossed out in China-marker red, the front
// one is kept: the app's whole job in one picture.
// Usage: swift tools/make_icon.swift out.png [--small]
//   --small: a simpler drawing for the 16 and 32 point sizes (no back frame,
//   fewer and bigger holes), still drawn at 1024 and scaled down by the build script.
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1])
let small = CommandLine.arguments.contains("--small")
let S: CGFloat = 1024
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(S), pixelsHigh: Int(S), bitsPerSample: 8,
                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                           bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let ctx = NSGraphicsContext.current!.cgContext

func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}

// macOS icon grid: 824 x 824 body centred, corner radius ~185.
let body = CGRect(x: 100, y: 100, width: 824, height: 824)
let bodyPath = CGPath(roundedRect: body, cornerWidth: 185, cornerHeight: 185, transform: nil)

ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 28, color: rgb(0x000000, 0.28))
ctx.addPath(bodyPath); ctx.setFillColor(rgb(0x252B2F)); ctx.fillPath()
ctx.restoreGState()

ctx.saveGState()
ctx.addPath(bodyPath); ctx.clip()
let film = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                      colors: [rgb(0x30373C), rgb(0x1F2427)] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(film, start: CGPoint(x: 0, y: body.maxY), end: CGPoint(x: 0, y: body.minY), options: [])

// Sprocket holes along the top and bottom edges, centred, clear of the corners.
let hole = small ? CGSize(width: 80, height: 52) : CGSize(width: 46, height: 30)
let pitch: CGFloat = small ? 150 : 84
let usable = body.width - 2 * 120                       // keep out of the rounded corners
let count = Int((usable - hole.width) / pitch) + 1
let rowWidth = CGFloat(count - 1) * pitch + hole.width
let x0 = body.midX - rowWidth / 2
for i in 0..<count {
    for y in [body.maxY - (small ? 100 : 78), body.minY + (small ? 48 : 48)] {
        ctx.addPath(CGPath(roundedRect: CGRect(x: x0 + CGFloat(i) * pitch, y: y, width: hole.width, height: hole.height),
                           cornerWidth: small ? 12 : 7, cornerHeight: small ? 12 : 7, transform: nil))
    }
}
ctx.setFillColor(rgb(0xECF0F2, small ? 0.32 : 0.22)); ctx.fillPath()

/// A Story frame (9:16): white mount, photo inside, rotated about its centre.
/// Returns the mount rectangle in its own rotated space (for drawing a cross on it).
func storyFrame(center: CGPoint, height: CGFloat, angle: CGFloat, photo: CGColor, crossed: Bool) {
    let w = height * 9 / 16
    ctx.saveGState()
    ctx.translateBy(x: center.x, y: center.y)
    ctx.rotate(by: angle * .pi / 180)
    let mount = CGRect(x: -w / 2, y: -height / 2, width: w, height: height)
    ctx.setShadow(offset: CGSize(width: 0, height: -6), blur: 18, color: rgb(0x000000, 0.35))
    ctx.addPath(CGPath(roundedRect: mount, cornerWidth: 22, cornerHeight: 22, transform: nil))
    ctx.setFillColor(rgb(crossed ? 0xC9D1D6 : 0xFFFFFF)); ctx.fillPath()
    ctx.setShadow(offset: .zero, blur: 0, color: nil)
    let inner = mount.insetBy(dx: small ? 26 : 20, dy: small ? 26 : 20)
    let innerPath = CGPath(roundedRect: inner, cornerWidth: 10, cornerHeight: 10, transform: nil)
    ctx.addPath(innerPath); ctx.setFillColor(photo); ctx.fillPath()
    // A hill and a sun: just enough to read as "a photo".
    ctx.saveGState()
    ctx.addPath(innerPath); ctx.clip()
    ctx.setFillColor(rgb(0x8E9DA6, 0.9))
    ctx.move(to: CGPoint(x: inner.minX, y: inner.minY + inner.height * 0.36))
    ctx.addQuadCurve(to: CGPoint(x: inner.maxX, y: inner.minY + inner.height * 0.30),
                     control: CGPoint(x: inner.midX, y: inner.minY + inner.height * 0.52))
    ctx.addLine(to: CGPoint(x: inner.maxX, y: inner.minY)); ctx.addLine(to: CGPoint(x: inner.minX, y: inner.minY))
    ctx.closePath(); ctx.fillPath()
    ctx.setFillColor(rgb(0xFFFFFF, 0.85))
    ctx.fillEllipse(in: CGRect(x: inner.maxX - inner.width * 0.42, y: inner.minY + inner.height * 0.66,
                               width: inner.width * 0.22, height: inner.width * 0.22))
    ctx.restoreGState()
    if crossed {
        // Two curved China-marker strokes corner to corner, like the app's cross.
        let r = mount.insetBy(dx: 18, dy: 30)
        ctx.setStrokeColor(rgb(0xC8223A)); ctx.setLineWidth(30); ctx.setLineCap(.round)
        ctx.move(to: CGPoint(x: r.minX, y: r.maxY))
        ctx.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY), control: CGPoint(x: r.midX + 30, y: r.midY + 10))
        ctx.move(to: CGPoint(x: r.maxX, y: r.maxY))
        ctx.addQuadCurve(to: CGPoint(x: r.minX, y: r.minY), control: CGPoint(x: r.midX - 20, y: r.midY + 20))
        ctx.strokePath()
    }
    ctx.restoreGState()
}

if small {
    storyFrame(center: CGPoint(x: 512, y: 510), height: 560, angle: 0, photo: rgb(0xD5DEE3), crossed: false)
} else {
    storyFrame(center: CGPoint(x: 630, y: 530), height: 470, angle: 10, photo: rgb(0xB9C5CC), crossed: true)
    storyFrame(center: CGPoint(x: 430, y: 500), height: 520, angle: -5, photo: rgb(0xD5DEE3), crossed: false)
}

ctx.restoreGState()
NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: out)
print("wrote \(out.path)")
