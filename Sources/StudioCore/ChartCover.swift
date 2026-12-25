import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

struct ChartCover {
    private let context: CGContext
    private let center = CGPoint(x: 910, y: 360)
    private let turn = 2 * Double.pi

    static func write(_ project: ChartProject, to url: URL) throws {
        let error = NSError(domain: StudioBrand.exportErrorDomain, code: 2,
                            userInfo: [NSLocalizedDescriptionKey: "无法生成谱面封面。"])
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: 1280, height: 720, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
              let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { throw error }
        let cover = ChartCover(context: context)
        cover.drawRecord(project)
        cover.drawText(project.title, title: true)
        cover.drawText(project.composer, title: false)
        guard let image = context.makeImage() else { throw error }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw error }
    }

    private func color(_ hex: Int, _ alpha: CGFloat = 1) -> CGColor {
        CGColor(red: CGFloat(hex >> 16) / 255, green: CGFloat(hex >> 8 & 255) / 255,
                blue: CGFloat(hex & 255) / 255, alpha: alpha)
    }

    private func point(_ angle: Double, _ radius: Double) -> CGPoint {
        CGPoint(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle))
    }

    private func drawRecord(_ project: ChartProject) {
        let background = [color(0x0A151C), color(0x17383A), color(0x0D1D23), color(0x080D13)] as CFArray
        if let gradient = CGGradient(colorsSpace: context.colorSpace, colors: background, locations: nil) {
            context.drawRadialGradient(gradient, startCenter: center, startRadius: 40,
                                       endCenter: center, endRadius: 850,
                                       options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
        let bar = 240 / project.bpm
        let end = project.notes.reduce(0.0) { max($0, $1.start + $1.duration) }
        let length = (floor(end / bar) + 1) * bar
        let step = turn / length
        var energy = [Double](repeating: 0, count: 256)
        for note in project.notes {
            let sector = Int(note.start / length * Double(energy.count)) % energy.count
            energy[sector] += 0.4 + note.x + min(1, note.duration / bar)
        }
        let density = max(20, 36 * Double(project.notes.count) / Double(energy.count))
        let wave = energy.indices.map { sector in
            var sum = 0.0
            for offset in -5...5 {
                let weight = 3 * (1 + cos(.pi * Double(offset) / 6))
                sum += energy[(sector + energy.count + offset) % energy.count] * weight
            }
            return tanh(sum / density)
        }
        func orbit(_ radius: Double, opacity: CGFloat) {
            context.setStrokeColor(color(0xBDFFDA, opacity))
            context.setLineWidth(0.9)
            context.strokeEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        }
        for radius in [42.0, 67, 216, 344, 351, 384] { orbit(radius, opacity: 0.19) }
        for radius in [432.0, 526] { orbit(radius, opacity: 0.1) }
        for lane in 0..<8 { orbit(225 + Double(lane) * 14, opacity: 0.12) }
        for index in 0..<192 {
            let angle = Double(index) * turn / 192
            let accent = index.isMultiple(of: 12)
            context.setStrokeColor(color(0xBDF7E2, accent ? 0.66 : 0.26))
            context.move(to: point(angle, 351))
            context.addLine(to: point(angle, accent ? 367 : 356)); context.strokePath()
        }
        for ring in 0...42 {
            let depth = Double(ring) / 42
            let phase = depth * 4.6 + project.bpm / 60
            let opacity = 0.36 + 0.48 * depth
            context.setStrokeColor(CGColor(red: 0.36 + depth * 0.4, green: 0.84 + depth * 0.15,
                                           blue: 0.98 - depth * 0.54, alpha: opacity))
            context.setLineWidth(ring == 42 ? 2.5 : 0.9)
            for sector in wave.indices {
                let angle = .pi / 2 - turn * Double(sector) / Double(wave.count)
                let ripple = sin(angle * 3 + phase) * 15 + cos(angle * 5 - phase) * 8
                let radius = 94 + depth * 69 + ripple + 27 * wave[sector]
                let position = point(angle, radius)
                if sector == 0 { context.move(to: position) } else { context.addLine(to: position) }
            }
            context.closePath(); context.strokePath()
        }
        context.setLineCap(.round)
        let limit = min(360, project.notes.count)
        for bucket in 0..<limit {
            let first = bucket * project.notes.count / limit
            let next = (bucket + 1) * project.notes.count / limit
            let phase = (Double(bucket) * 0.61803398875).truncatingRemainder(dividingBy: 1)
            let note = project.notes[first + Int(phase * Double(next - first))]
            let angle = .pi / 2 - note.start * step, radius = 218 + 112 * note.x
            let ink: Int
            switch note.kind {
            case .tap: ink = 0x63CAFF
            case .hold: ink = 0xC0FC70
            case .flick: ink = 0xFF7971
            case .drag: ink = 0xFFD265
            }
            context.setStrokeColor(color(ink, 0.26)); context.setLineWidth(1)
            context.move(to: point(angle, radius)); context.addLine(to: point(angle, 343)); context.strokePath()
            context.setStrokeColor(color(ink)); context.setLineWidth(note.kind == .hold ? 9 : 6)
            if note.kind == .flick {
                context.move(to: point(angle + 0.01, radius - 7))
                context.addLine(to: point(angle - 0.01, radius + 7))
            } else {
                let sweep = max(note.duration * step, note.kind == .drag ? 0.038 : 0.014)
                context.addArc(center: center, radius: radius, startAngle: angle, endAngle: angle - sweep, clockwise: true)
            }
            context.strokePath()
        }
        context.setFillColor(color(0xC0FC70))
        context.fillEllipse(in: CGRect(x: center.x - 8, y: center.y - 8, width: 16, height: 16))
    }

    private func drawText(_ source: String, title: Bool) {
        let text = String(decoding: source.utf16.prefix(256), as: UTF16.self)
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !text.isEmpty else { return }
        let width = 425.0
        func line(_ value: String, size: CGFloat) -> CTLine {
            let font = CTFontCreateUIFontForLanguage(title ? .emphasizedSystem : .system, size, "zh-Hans" as CFString)
                ?? CTFontCreateWithName("Helvetica" as CFString, size, nil)
            let attributes: [NSAttributedString.Key: Any] = [
                .init(kCTFontAttributeName as String): font,
                .init(kCTForegroundColorAttributeName as String): color(title ? 0xEDF7F0 : 0xAECCC7),
                .init(kCTKernAttributeName as String): title ? (text.count <= 4 ? 5.0 : -1.0) : 1.4
            ]
            return CTLineCreateWithAttributedString(NSAttributedString(string: value, attributes: attributes))
        }
        let maximum: CGFloat = title ? 110 : 26
        let measured = CTLineGetTypographicBounds(line(text, size: maximum), nil, nil, nil)
        let size = max(title ? 49 : 22, maximum * min(1, width / max(1, measured)))
        let full = line(text, size: size)
        guard let fitted = CTLineCreateTruncatedLine(full, width, .end, line("…", size: size)) else { return }
        context.saveGState()
        context.textMatrix = .identity
        context.textPosition = CGPoint(x: 88, y: title ? 350 - (maximum - size) * 0.32 : 285)
        CTLineDraw(fitted, context)
        context.restoreGState()
    }
}
