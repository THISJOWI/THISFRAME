import AppKit
import CoreGraphics

// Run from the repository root with: swift scripts/render-icon.swift
let size = 1024
let output = URL(fileURLWithPath: "IconArtwork/ThisFrame.icon/Assets", isDirectory: true)
let space = CGColorSpace(name: CGColorSpace.sRGB)!
func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: space, components: [
        CGFloat((hex >> 16) & 255) / 255, CGFloat((hex >> 8) & 255) / 255,
        CGFloat(hex & 255) / 255, alpha
    ])!
}
func gradient(_ ctx: CGContext, _ colors: [CGColor], _ points: [CGFloat], from: CGPoint, to: CGPoint) {
    let gradient = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: points)!
    ctx.drawLinearGradient(gradient, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
}
func triangle(_ vertices: [CGPoint], radius: CGFloat) -> CGPath {
    func toward(_ a: CGPoint, _ b: CGPoint, _ distance: CGFloat) -> CGPoint {
        let length = hypot(b.x - a.x, b.y - a.y)
        return CGPoint(x: a.x + (b.x - a.x) * distance / length, y: a.y + (b.y - a.y) * distance / length)
    }
    let path = CGMutablePath()
    for i in vertices.indices {
        let v = vertices[i]
        let before = toward(v, vertices[(i + 2) % 3], radius)
        let after = toward(v, vertices[(i + 1) % 3], radius)
        if i == 0 { path.move(to: before) } else { path.addLine(to: before) }
        path.addQuadCurve(to: after, control: v)
    }
    path.closeSubpath()
    return path
}
func glass(_ ctx: CGContext, path: CGPath, front: Bool, light: Bool = false) {
    ctx.saveGState()
    ctx.addPath(path)
    ctx.clip()
    gradient(ctx, light
        ? [color(0xff5570, front ? 0.85 : 0.98), color(0xf21a42, front ? 0.76 : 0.95), color(0x9b082b, front ? 0.78 : 0.94), color(0xe9103b, front ? 0.84 : 0.96)]
        : front
        ? [color(0xff4966, 0.96), color(0xe90032, 0.84), color(0x590318, 0.77), color(0xf90036, 0.88)]
        : [color(0xff3155, 0.98), color(0xa50729, 0.95), color(0x51071c, 0.94), color(0xf51a42, 0.96)],
        [0, 0.24, 0.68, 1], from: CGPoint(x: 260, y: 120), to: CGPoint(x: 620, y: 910))
    gradient(ctx, [color(0xffa4b4, 0.32), color(0xff254f, 0.08), color(0xff254f, 0)],
             [0, 0.34, 1], from: CGPoint(x: 360, y: 130), to: CGPoint(x: 480, y: 480))
    // Reflected light is clipped to the glass silhouette.
    ctx.saveGState()
    ctx.setBlendMode(.screen)
    let reflection = CGGradient(colorsSpace: space, colors: [color(0xff4664, 0.62), color(0xf50030, 0.20), color(0x90001b, 0)] as CFArray, locations: [0, 0.38, 1])!
    ctx.drawRadialGradient(reflection, startCenter: CGPoint(x: front ? 245 : 410, y: 145), startRadius: 0,
                           endCenter: CGPoint(x: front ? 245 : 410, y: 145), endRadius: 390, options: [])
    let glint = CGGradient(colorsSpace: space, colors: [color(0xff284f, 0.55), color(0xdf0030, 0.16), color(0xc00024, 0)] as CFArray, locations: [0, 0.32, 1])!
    ctx.drawRadialGradient(glint, startCenter: CGPoint(x: 850, y: 505), startRadius: 0,
                           endCenter: CGPoint(x: 850, y: 505), endRadius: 230, options: [])
    // Many faint strokes create a continuous falloff at the rim.
    ctx.setStrokeColor(color(0xff1746, 0.035))
    for width in stride(from: 40, through: 2, by: -2) {
        ctx.setLineWidth(CGFloat(width))
        ctx.addPath(path)
        ctx.strokePath()
    }
    ctx.restoreGState()
    ctx.restoreGState()
    ctx.saveGState()
    ctx.addPath(path)
    ctx.setLineWidth(3.2)
    ctx.replacePathWithStrokedPath()
    ctx.clip()
    gradient(ctx, [color(0xffe2e8), color(0xff5676), color(0xff103d), color(0xff7691), color(0x9e092b)],
             [0, 0.18, 0.48, 0.78, 1], from: CGPoint(x: 250, y: 110), to: CGPoint(x: 710, y: 900))
    ctx.restoreGState()
}
let rear = triangle([CGPoint(x: 395, y: 105), CGPoint(x: 735, y: 512), CGPoint(x: 395, y: 919)], radius: 85)
let front = triangle([CGPoint(x: 215, y: 105), CGPoint(x: 925, y: 512), CGPoint(x: 215, y: 919)], radius: 83)
func render(_ name: String, _ draw: (CGContext) -> Void) throws {
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                        bytesPerRow: size * 4, space: space,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.translateBy(x: 0, y: CGFloat(size))
    ctx.scaleBy(x: 1, y: -1)
    // Keep a little more breathing room around the symbol.
    let symbolScale: CGFloat = 0.80
    ctx.translateBy(x: CGFloat(size) * (1 - symbolScale) / 2, y: CGFloat(size) * (1 - symbolScale) / 2)
    ctx.scaleBy(x: symbolScale, y: symbolScale)
    draw(ctx)
    let image = ctx.makeImage()!
    let bitmap = NSBitmapImageRep(cgImage: image)
    let data = bitmap.representation(using: .png, properties: [:])!
    try data.write(to: output.appendingPathComponent(name))
}
try render("Halo.png") { ctx in
    let glow = CGGradient(colorsSpace: space, colors: [color(0xd90035, 0.40), color(0xa90030, 0.17), color(0x78001d, 0)] as CFArray, locations: [0, 0.55, 1])!
    ctx.drawRadialGradient(glow, startCenter: CGPoint(x: 485, y: 510), startRadius: 80,
                           endCenter: CGPoint(x: 485, y: 510), endRadius: 500, options: [.drawsBeforeStartLocation])
}
try render("Rear Glass.png") { glass($0, path: rear, front: false) }
try render("Front Glass.png") { glass($0, path: front, front: true) }
try render("Rear Glass Light.png") { glass($0, path: rear, front: false, light: true) }
try render("Front Glass Light.png") { glass($0, path: front, front: true, light: true) }
