import SwiftUI
import StudioCore

enum PerformanceKeys {
    static let codes: [UInt16] = [0, 1, 2, 3, 38, 40, 37, 41]
    static let labels = ["A", "S", "D", "F", "J", "K", "L", ";"]
}

struct PerformanceStage: View {
    @ObservedObject var studio: Studio
    @State private var mode = PadInput.trackpad
    @State private var flat = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            StageBackdrop().equatable()
            if studio.hasAudio || studio.noteCount > 0 {
                VStack(spacing: 0) {
                    stageBar
                    ZStack {
                        runway
                        PadView(studio: studio, mode: mode)
                            .help(mode == .trackpad ? "将指针停在舞台内，抬起手指后重新触碰触控板。也可用下方标记的八个键试奏。" : "在舞台上点击、长按或拖动；键盘也可同时使用。")
                    }
                }
            } else {
                welcome
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .overlay {
            if studio.isRecording { Rectangle().strokeBorder(Ink.coral, lineWidth: 2).allowsHitTesting(false) }
        }
    }

    private var welcome: some View {
        VStack(spacing: 12) {
            if studio.isPreparingDemo {
                ProgressView().controlSize(.small)
                Text("正在合成《夜航》…").foregroundStyle(Ink.muted)
            } else {
                Text("把音乐拖到这里").font(.system(size: 23, weight: .semibold))
                Text("跟着节拍录制，或从波形生成一段谱面。").foregroundStyle(Ink.muted)
                HStack(spacing: 8) {
                    Button("导入音乐…", action: studio.importAudio).buttonStyle(StudioButton(accent: Ink.mint))
                    Button("试试《夜航》") { Task { await studio.openDemo() } }.buttonStyle(StudioButton())
                }.padding(.top, 5)
            }
        }
    }

    private var stageBar: some View {
        HStack(spacing: 10) {
            Image(systemName: studio.isRecording ? "record.circle" : "pianokeys.inverse")
                .foregroundStyle(studio.isRecording ? Ink.coral : Ink.mint)
            Text(studio.isRecording ? "录制中" : (studio.isDrafting ? "草稿试奏" : "演奏台"))
                .font(.system(size: 13, weight: .semibold))
            BeatIndicator(index: studio.project.grid.index(at: studio.currentTime)).equatable()
            Spacer()
            if studio.isPlaying, let timing = studio.timing, abs(studio.currentTime - timing.time) < 0.65 {
                let milliseconds = Int((timing.error * 1000).rounded())
                Text(milliseconds == 0 ? "正拍" : "\(milliseconds < 0 ? "早" : "晚") \(abs(milliseconds)) ms")
                    .font(Ink.mono).foregroundStyle(abs(milliseconds) <= 45 ? Ink.mint : NoteKind.drag.tint)
            } else if !studio.activeTouches.isEmpty {
                Text("\(studio.activeTouches.count) 个触点").font(.caption).foregroundStyle(Ink.mint)
            }
            ToolIcon(studio.monitorEnabled ? "关闭音符提示音" : "打开音符提示音",
                     studio.monitorEnabled ? "speaker.wave.2" : "speaker.slash", active: studio.monitorEnabled) {
                studio.monitorEnabled.toggle()
            }.disabled(studio.isRecording)
            ToolIcon(flat ? "切换为透视轨道" : "切换为平行轨道", "perspective", active: flat) { flat.toggle() }
                .disabled(reduceMotion)
            Picker("输入设备", selection: $mode) {
                ForEach(PadInput.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().controlSize(.small).frame(width: 124)
            .disabled(studio.isRecording)
        }
        .padding(.horizontal, 16).frame(height: 41)
    }

    private var runway: some View {
        let points = studio.activeTouches
        let perspective = !flat && !reduceMotion
        let held = Set(points.values.map { min(7, Int($0.x * 8)) })
        return ZStack {
            RunwayLanes(perspective: perspective, held: held).equatable()
            if let window = StageWindow(time: studio.currentTime, grid: studio.project.grid, loop: studio.loopRange) {
                StageNotes(window: window, perspective: perspective, selected: studio.selected,
                           notes: studio.notes(in: window.range), draftIDs: studio.draftIDs).equatable()
            }
            if !points.isEmpty {
                Canvas { context, size in
                    Runway(size: size, perspective: perspective).drawContacts(in: &context, touches: points)
                }
            }
        }
        .accessibilityElement().accessibilityLabel("八轨试奏，按 A S D F J K L 和分号键，录制时短按或长按。")
    }
}

private struct BeatIndicator: View, Equatable {
    let index: Int

    var body: some View {
        let beat = BeatGrid.beatNumber(index)
        Text(String(format: "%03d.%d", BeatGrid.barNumber(index), beat)).font(Ink.mono).foregroundStyle(Ink.muted)
        HStack(spacing: 3) {
            ForEach(0..<4) { position in
                Capsule().fill(position + 1 == beat ? Ink.mint : Color.white.opacity(0.17)).frame(width: 9, height: 3)
            }
        }.accessibilityHidden(true)
    }
}

private struct StageWindow: Equatable {
    let time: Double
    let grid: BeatGrid
    let lead: Double
    let range: ClosedRange<Double>

    init?(time: Double, grid: BeatGrid, loop: Range<Double>?) {
        self.time = time
        self.grid = grid
        lead = min(3.2, max(1.5, grid.beat * 5.5))
        let lower = max(time - 0.12, loop?.lowerBound ?? 0)
        let upper = min(time + lead, loop?.upperBound.nextDown ?? .infinity)
        guard lower <= upper else { return nil }
        range = lower...upper
    }
}

private struct RunwayLanes: View, Equatable {
    let perspective: Bool
    let held: Set<Int>

    var body: some View {
        Canvas { context, size in
            Runway(size: size, perspective: perspective).drawLanes(in: &context, held: held)
        }
    }
}

private struct StageNotes: View, Equatable {
    let window: StageWindow
    let perspective: Bool
    let selected: UUID?
    let notes: [ChartNote]
    let draftIDs: Set<UUID>

    var body: some View {
        Canvas { context, size in
            let stage = Runway(size: size, perspective: perspective)
            stage.drawBeats(window, in: &context)
            for note in notes {
                stage.draw(note, window: window, in: &context, selected: note.id == selected, ghost: draftIDs.contains(note.id))
            }
        }
    }
}

private struct StageBackdrop: View, Equatable {
    var body: some View {
        Canvas { context, size in
            let width = size.width, height = size.height
            let bounds = Path(CGRect(origin: .zero, size: size))
            context.fill(bounds, with: .linearGradient(Gradient(colors: [
                Color(red: 0.045, green: 0.071, blue: 0.11), Color(red: 0.087, green: 0.17, blue: 0.23), Ink.pad
            ]), startPoint: .zero, endPoint: CGPoint(x: 0, y: height)))
            context.fill(bounds, with: .radialGradient(Gradient(colors: [
                Color(red: 0.23, green: 0.62, blue: 0.58).opacity(0.48), .clear
            ]), center: CGPoint(x: width * 0.5, y: height * 0.47), startRadius: 0, endRadius: height * 0.58))
            for index in 0..<130 {
                let horizontal = CGFloat((index * 283 + 19) % 991) / 991
                let vertical = CGFloat((index * index * 183 + 49) % 761) / 761
                let diameter: CGFloat = index.isMultiple(of: 9) ? 1.8 : 1
                let star = CGRect(x: width * horizontal, y: height * vertical * 0.63,
                                  width: diameter, height: diameter)
                context.fill(Path(ellipseIn: star), with: .color(.white.opacity(0.16 + Double(index % 7) * 0.05)))
            }
            for layer in 0..<4 {
                var ridge = Path()
                for sample in 0...280 {
                    let position = Double(sample) / 280, phase = Double(layer) * 4.23
                    let coarse = sin(position * 19 + phase) + 0.38 * cos(position * 42 - phase)
                    let fine = sin(position * 119 + phase) + 0.55 * sin(position * 247 + phase)
                    let foothill = 0.57 + 0.115 * Double(layer) - abs(position - 0.5) * 0.51
                    let offset = (0.052 * coarse + 0.01 * fine) * (0.45 + abs(position - 0.5))
                    let point = CGPoint(x: width * position, y: height * (foothill + offset))
                    if sample == 0 { ridge.move(to: point) } else { ridge.addLine(to: point) }
                }
                context.stroke(ridge, with: .color(Color.cyan.opacity(0.15)), lineWidth: 1)
                ridge.addLine(to: CGPoint(x: width, y: height)); ridge.addLine(to: CGPoint(x: 0, y: height)); ridge.closeSubpath()
                let depth = Double(layer)
                context.fill(ridge, with: .color(Color(red: 0.075 - 0.012 * depth, green: 0.16 - 0.035 * depth,
                                                     blue: 0.19 - 0.038 * depth).opacity(0.86)))
            }
        }.accessibilityHidden(true)
    }
}

private struct Runway {
    let size: CGSize
    let perspective: Bool

    private var rail: CGFloat { size.height - 33 }
    private var top: CGFloat { perspective ? size.height * 0.116 : 4 }

    private func depth(_ instant: Double, in window: StageWindow) -> CGFloat {
        let fraction = min(1, max(0, 1 - (instant - window.time) / window.lead))
        return perspective ? fraction * (0.48 + 0.52 * fraction) : fraction
    }

    private func location(_ position: CGFloat, _ depth: CGFloat) -> CGPoint {
        let scale = perspective ? 0.30 + depth * 0.60 : 0.90
        return CGPoint(x: size.width * (0.5 + scale * (position - 0.5)), y: top + (rail - top) * depth)
    }

    private func band(from left: CGFloat, to right: CGFloat, far: CGFloat, near: CGFloat) -> Path {
        var band = Path()
        band.addLines([location(left, far), location(right, far), location(right, near), location(left, near)])
        band.closeSubpath()
        return band
    }

    func drawLanes(in context: inout GraphicsContext, held: Set<Int>) {
        let start = location(0.5, 0), end = location(0.5, 1)
        context.fill(band(from: 0, to: 1, far: 0, near: 1), with: .linearGradient(
            Gradient(colors: [Ink.pad.opacity(0.25), Ink.pad.opacity(0.8)]), startPoint: start, endPoint: end))
        for lane in 0...8 {
            let fraction = CGFloat(lane) / 8
            let edge = lane == 0 || lane == 8
            var divider = Path(); divider.addLines([location(fraction, 0), location(fraction, 1)])
            context.stroke(divider, with: .color(.white.opacity(edge ? 0.31 : 0.135)), lineWidth: edge ? 1.35 : 0.8)
            guard lane < 8 else { continue }
            let active = held.contains(lane)
            if active || lane.isMultiple(of: 2) {
                let lanePath = band(from: fraction, to: fraction + 0.125, far: 0, near: 1)
                let tint = active ? Ink.mint.opacity(0.33) : .white.opacity(0.033)
                context.fill(lanePath, with: .linearGradient(Gradient(colors: [.clear, tint]), startPoint: start, endPoint: end))
            }
            let key = CGPoint(x: location(fraction + 0.0625, 1).x, y: rail + 16)
            let keycap = CGRect(x: key.x - 12, y: key.y - 9, width: 24, height: 18)
            context.fill(Path(roundedRect: keycap, cornerRadius: 4), with: .color(active ? Ink.mint : .white.opacity(0.075)))
            context.draw(Text(PerformanceKeys.labels[lane]).font(Ink.mono).foregroundStyle(active ? Ink.pad : Ink.muted), at: key)
        }
        let bar = CGRect(x: location(0, 1).x, y: rail - 1, width: size.width * 0.9, height: 2)
        context.fill(Path(bar), with: .color(.white.opacity(0.85)))
    }

    func drawBeats(_ window: StageWindow, in context: inout GraphicsContext) {
        let first = Int(ceil(window.grid.beatIndex(at: max(window.time, window.range.lowerBound) - songTimeTolerance)))
        let last = Int(floor(window.grid.beatIndex(at: window.range.upperBound)))
        for index in stride(from: first, through: last, by: 1) {
            let instant = window.grid.time(at: Double(index))
            guard instant <= window.range.upperBound else { continue }
            let distance = depth(instant, in: window)
            var line = Path()
            line.addLines([location(0, distance), location(1, distance)])
            let tint = index == 0 ? NoteKind.drag.tint : .white.opacity(index.isMultiple(of: 4) ? 0.24 : 0.087)
            context.stroke(line, with: .color(tint), lineWidth: index == 0 ? 1.5 : 1)
        }
    }

    func draw(_ note: ChartNote, window: StageWindow, in context: inout GraphicsContext,
              selected: Bool = false, ghost: Bool = false) {
        let near = depth(note.start, in: window), position = CGFloat(note.x)
        let center = location(position, near)
        let tint = note.kind.tint
        if note.kind == .hold {
            let far = depth(min(note.start + note.duration, window.range.upperBound), in: window)
            if far < near {
                let path = band(from: position - 0.036, to: position + 0.036, far: far, near: near)
                context.fill(path, with: .linearGradient(Gradient(colors: [tint.opacity(0.12), tint.opacity(ghost ? 0.2 : 0.62)]),
                                                         startPoint: location(position, far), endPoint: center))
                context.stroke(path, with: .color(selected ? .white : tint.opacity(0.9)), lineWidth: 1.2)
            }
            guard note.start >= window.range.lowerBound else { return }
        }
        let width = min(82, location(0.59, near).x - location(0.5, near).x)
        let height = 5 + 5 * near
        let rect = CGRect(x: center.x - width / 2, y: center.y - height / 2, width: width, height: height)
        var mark = Path(roundedRect: rect, cornerRadius: 2.5)
        if note.kind == .drag {
            mark = Path()
            mark.addLines([CGPoint(x: rect.minX, y: center.y), CGPoint(x: center.x, y: rect.minY - 2),
                           CGPoint(x: rect.maxX, y: center.y), CGPoint(x: center.x, y: rect.maxY + 2)])
            mark.closeSubpath()
        }
        if note.kind == .flick {
            var arrow = Path()
            arrow.addLines([CGPoint(x: center.x - width * 0.3, y: rect.minY - 3), CGPoint(x: center.x, y: rect.minY - 10),
                            CGPoint(x: center.x + width * 0.3, y: rect.minY - 3)])
            context.stroke(arrow, with: .color(tint), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
        }
        let struck = note.start <= window.time
        context.fill(mark, with: .color(struck ? .white : tint.opacity(ghost ? 0.24 : 0.95)))
        context.stroke(mark, with: .color(ghost || struck ? tint : .white.opacity(0.52)), lineWidth: ghost || struck ? 1.6 : 0.7)
        if selected {
            context.stroke(Path(roundedRect: rect.insetBy(dx: -3, dy: -3), cornerRadius: 4), with: .color(.white), lineWidth: 1.25)
        }
    }

    func drawContacts(in context: inout GraphicsContext, touches: [Int: CGPoint]) {
        for (identifier, point) in touches where identifier >= 0 {
            let center = CGPoint(x: point.x * size.width, y: (1 - point.y) * size.height)
            let path = Path(ellipseIn: CGRect(x: center.x - 15, y: center.y - 15, width: 30, height: 30))
            context.fill(path, with: .color(Ink.mint.opacity(0.18)))
            context.stroke(path, with: .color(Ink.mint), lineWidth: 1.5)
            context.draw(Text(String(identifier)).font(Ink.mono).foregroundStyle(Ink.mint), at: center)
        }
    }
}
