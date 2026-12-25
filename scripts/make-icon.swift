import CoreGraphics
import Foundation
import ImageIO
import StudioCore
import UniformTypeIdentifiers

let space = CGColorSpace(name: CGColorSpace.sRGB)!

func color(_ hex: Int, alpha: CGFloat = 1) -> CGColor {
    let components = [16, 8, 0].map { CGFloat(hex >> $0 & 255) / 255 }
    return CGColor(colorSpace: space, components: components + [alpha])!
}

func tileOutline() -> CGPath {
    let path = CGMutablePath()
    var turn = CGAffineTransform(translationX: 512, y: 512)
    func point(_ horizontal: CGFloat, _ vertical: CGFloat) -> CGPoint {
        CGPoint(x: horizontal, y: vertical).applying(turn)
    }
    path.move(to: point(-132, 412))
    for _ in 0..<4 {
        path.addLine(to: point(132, 412))
        path.addCurve(to: point(306, 393), control1: point(229, 412), control2: point(272, 408))
        path.addCurve(to: point(393, 306), control1: point(344, 377), control2: point(377, 344))
        path.addCurve(to: point(412, 132), control1: point(408, 272), control2: point(412, 229))
        turn = turn.rotated(by: -.pi / 2)
    }
    path.closeSubpath()
    return path
}

func render(_ pixels: Int) throws -> CGImage {
    guard let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { throw CocoaError(.fileWriteUnknown) }
    let scale = CGFloat(pixels) / 1024
    context.scaleBy(x: scale, y: scale)
    func paint(_ path: CGPath, _ palette: [Int], from start: CGPoint, to end: CGPoint) {
        context.saveGState()
        context.addPath(path); context.clip()
        let colors = palette.map { color($0) } as CFArray
        let gradient = CGGradient(colorsSpace: space, colors: colors, locations: nil)!
        context.drawLinearGradient(gradient, start: start, end: end,
                                   options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        context.restoreGState()
    }

    let tile = tileOutline()
    paint(tile, [0x435452, 0x243332, 0x142222, 0x0B1112],
          from: CGPoint(x: 358, y: 924), to: CGPoint(x: 648, y: 100))
    context.addPath(tile); context.clip()
    context.addPath(tile)
    context.setLineWidth(6)
    context.setStrokeColor(color(0xD4FFF1, alpha: 0.15))
    context.strokePath()

    let mark = EtchMark(tiny: pixels == 16)
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -12 * scale), blur: 36 * scale,
                      color: color(0x020908, alpha: 0.78))
    context.setFillColor(color(0x457E5A))
    context.addPath(mark.grooves); context.addPath(mark.accent)
    context.fillPath()
    context.restoreGState()
    paint(mark.grooves, [0xE0FF98, 0xC0FC70, 0x84EE91], from: CGPoint(x: 340, y: 808), to: CGPoint(x: 652, y: 196))
    paint(mark.accent, [0x9CF7FA, 0x58C8FF], from: CGPoint(x: 680, y: 736), to: CGPoint(x: 785, y: 641))
    guard let image = context.makeImage() else { throw CocoaError(.fileWriteUnknown) }
    return image
}

guard CommandLine.arguments.count == 2 else {
    fputs("Usage: make-icon <output.iconset>\n", stderr)
    exit(64)
}
let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    for density in 1...2 {
        let suffix = density == 2 ? "@2x" : ""
        let url = output.appendingPathComponent("icon_\(size)x\(size)\(suffix).png")
        guard let target = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(target, try render(size * density), nil)
        guard CGImageDestinationFinalize(target) else { throw CocoaError(.fileWriteUnknown) }
    }
}
