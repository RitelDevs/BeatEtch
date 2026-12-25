import CoreGraphics
import Foundation

public enum StudioBrand {
    public static let name = "BeatEtch"
    public static let chineseName = "律纹"
    public static let displayName = "\(name) · \(chineseName)"
    static let exportErrorDomain = "\(name).Export"
}

public struct EtchMark {
    public let grooves: CGPath
    public let accent: CGPath

    public init(tiny: Bool = false) {
        let width: CGFloat = tiny ? 73 : 54
        let pin: CGFloat = tiny ? 50 : 38
        let rings = CGMutablePath()
        rings.addPath(Self.groove(radius: 293, width: width, from: 75, to: 364))
        rings.addPath(Self.groove(radius: tiny ? 162 : 205, width: width, from: 241, to: 537))
        if !tiny { rings.addPath(Self.groove(radius: 119, width: 50, from: 25, to: 303)) }
        rings.addEllipse(in: CGRect(x: 512 - pin, y: 512 - pin, width: pin * 2, height: pin * 2))
        grooves = rings
        accent = Self.groove(radius: 293, width: width, from: 27, to: 52)
    }

    private static func groove(radius: CGFloat, width: CGFloat, from start: CGFloat, to end: CGFloat) -> CGPath {
        let path = CGMutablePath()
        let steps = Int(ceil(end - start))
        for index in 0...steps {
            let angle = (start + (end - start) * CGFloat(index) / CGFloat(steps)) * .pi / 180
            let ripple = 0.072 * sin(3 * angle + radius / 310) + 0.033 * cos(5 * angle - 0.8)
            let distance = radius * (1 + ripple)
            let point = CGPoint(x: 512 + distance * cos(angle), y: 512 + distance * sin(angle))
            if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        return path.copy(strokingWithWidth: width, lineCap: .round, lineJoin: .round, miterLimit: 2)
    }
}
