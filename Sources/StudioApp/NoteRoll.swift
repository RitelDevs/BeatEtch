import SwiftUI
import StudioCore

private let rulerHeight: CGFloat = 22

struct NoteRoll: View {
    @ObservedObject var studio: Studio
    @State private var bars = 4
    @State private var drawing = false
    @State private var kind = NoteKind.tap
    @State private var hoveredKind: NoteKind?
    @State private var hover: CGPoint?
    @GestureState private var drag: RollDrag?

    private var canDraw: Bool { studio.hasAudio && studio.canEdit }
    private var count: Int { studio.noteCount }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            GeometryReader { proxy in
                let page = drag?.page ?? page(for: proxy.size)
                let preview = drag?.preview(subdivision: studio.subdivision, loop: studio.loopRange) ?? pencilPreview(on: page)
                let selected = studio.isDrafting ? nil : studio.selected.flatMap(studio.note(id:))
                let needle = drag?.seekTime ?? studio.currentTime
                ZStack {
                    RollLayer(studio: studio, revision: studio.notesRevision, page: page, subdivision: studio.subdivision,
                              duration: studio.duration, loop: studio.loopRange, drafting: studio.isDrafting,
                              hidden: preview == nil ? nil : drag?.hit?.note.id).equatable()
                    Canvas { context, size in
                        if let selected, selected.id != preview?.id { page.draw(selected, in: context, selected: true) }
                        if let preview { page.draw(preview, in: context, selected: true) }
                        page.drawNeedle(at: needle, in: &context, height: size.height)
                    }
                }
                .clipped()
                .contentShape(Rectangle())
                .gesture(gesture(on: page))
                .onContinuousHover { phase in
                    if case .active(let point) = phase, drawing && canDraw { hover = point }
                    else { hover = nil }
                }
                .allowsHitTesting(!studio.isRecording && (studio.hasAudio || count > 0))
                .accessibilityElement()
                .accessibilityLabel("音符轨道，\(count) 个音符")
                .accessibilityValue(clockText(studio.currentTime, precise: true))
                .help(studio.isDrafting ? "预览中，点击可定位试听。" : "左右拖动调整时间，上下拖动调整触控板位置。拖动 Hold 尾端改变时长。点击空白处定位，使用画笔时写入音符。")
            }
        }
        .background(Ink.studio)
    }

    private var toolbar: some View {
        HStack(spacing: 10) {
            Label("音符轨道", systemImage: "pianokeys").font(.system(size: 13, weight: .semibold))
            Text(count.formatted()).font(Ink.mono).foregroundStyle(studio.isDrafting ? Ink.mint : Ink.muted)
            Spacer(minLength: 0)
            HStack(spacing: 1) {
                ToolIcon("选择与移动", "cursorarrow", active: !drawing || !canDraw) { drawing = false }
                    .accessibilityAddTraits(!drawing || !canDraw ? .isSelected : []).disabled(!studio.canEdit)
                ToolIcon("绘制音符", "pencil", active: drawing && canDraw) { drawing = true }
                    .accessibilityAddTraits(drawing && canDraw ? .isSelected : []).disabled(!canDraw)
            }
            .padding(2).background(Ink.pad, in: RoundedRectangle(cornerRadius: 6))
            HStack(spacing: 1) {
                ForEach(NoteKind.allCases, id: \.self) { option in
                    let active = drawing && kind == option && canDraw
                    Button {
                        kind = option; drawing = true
                    } label: {
                        HStack(spacing: 4) {
                            NoteGlyph(kind: option).fill(option.tint).frame(width: 11, height: 8)
                            Text(option.label).font(.system(size: 11, weight: .medium))
                        }
                        .foregroundStyle(active ? option.tint : Ink.muted)
                        .padding(.horizontal, 6).frame(height: 24)
                        .background(option.tint.opacity(active ? 0.14 : (hoveredKind == option ? 0.08 : 0)), in: RoundedRectangle(cornerRadius: 5))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityLabel("绘制 \(option.label)")
                    .accessibilityAddTraits(active ? .isSelected : [])
                    .onHover { hoveredKind = $0 ? option : nil }
                    .help("切换到画笔，绘制 \(option.label)")
                }
            }
            .disabled(!canDraw)
            ToolIcon("在播放头添加 \(kind.label)", "plus") { studio.addNote(at: studio.currentTime, x: 0.5, kind: kind) }
                .disabled(!canDraw)
            Divider().frame(height: 16)
            Picker("可见小节数", selection: $bars) {
                ForEach([1, 2, 4, 8], id: \.self) { Text("\($0) 小节").tag($0) }
                Text("全曲").tag(0)
            }
            .labelsHidden().controlSize(.small).frame(width: 78)
        }
        .lineLimit(1).padding(.horizontal, 16).frame(height: 42)
    }

    private func page(for size: CGSize) -> RollGeometry {
        let plot = CGRect(x: 32, y: rulerHeight + 12, width: max(1, size.width - 48), height: max(1, size.height - rulerHeight - 26))
        return RollGeometry(plot: plot, bpm: studio.project.bpm, bars: bars, playhead: studio.currentTime,
                            duration: studio.duration, lastNoteEnd: bars == 0 ? studio.lastNoteEnd : 0,
                            firstBeat: studio.project.firstBeatSeconds)
    }

    private func pencilPreview(on page: RollGeometry) -> ChartNote? {
        guard canDraw, drawing else { return nil }
        let point: CGPoint
        if let drag {
            guard drag.drawing else { return nil }
            point = drag.value.location
        } else {
            guard let hover, hover.y >= rulerHeight, hover.x >= page.plot.minX - 6,
                  hover.x <= min(page.plot.maxX, page.column(studio.duration)),
                  studio.hit(at: hover, on: page) == nil else { return nil }
            point = hover
        }
        let note = ChartNote(kind: kind, start: page.time(at: point.x), duration: kind == .hold ? page.beat : 0,
                             x: page.position(at: point.y))
        return page.grid.drawing(note, subdivision: studio.subdivision, duration: studio.duration, loop: studio.loopRange)
    }

    private func start(_ value: DragGesture.Value, on page: RollGeometry) -> RollDrag {
        let point = value.startLocation
        let inPlot = point.y >= rulerHeight && point.x >= page.plot.minX - 6
        let hit = inPlot && !studio.isDrafting ? studio.hit(at: point, on: page) : nil
        let write = hit == nil && inPlot && canDraw && drawing && point.x <= min(page.plot.maxX, page.column(studio.duration))
        return RollDrag(page: page, hit: hit, drawing: write, value: value)
    }

    private func gesture(on page: RollGeometry) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($drag) { value, state, _ in
                if state == nil { state = start(value, on: page) }
                state?.value = value
            }
            .onEnded { value in
                guard !studio.isRecording else { return }
                var edit = drag ?? start(value, on: page)
                edit.value = value
                if let time = edit.seekTime {
                    if !studio.isDrafting { studio.selected = nil }
                    studio.seek(time)
                } else if let hit = edit.hit, !studio.isDrafting, studio.note(id: hit.note.id) == hit.note {
                    studio.selected = hit.note.id
                    if let note = edit.preview(subdivision: studio.subdivision, loop: studio.loopRange) {
                        studio.updateNote(note)
                        if !studio.isPlaying && !edit.page.contains(note) { studio.seek(note.start) }
                    } else {
                        let start = hit.note.start
                        let location = edit.page.time(at: value.location.x)
                        studio.seek(start < edit.page.origin ? location : start)
                    }
                } else if edit.drawing, canDraw {
                    studio.addNote(at: edit.page.time(at: value.location.x), x: edit.page.position(at: value.location.y),
                                   kind: kind, on: edit.page)
                }
            }
    }
}

private struct RollLayer: View, Equatable {
    let studio: Studio
    let revision: UInt64
    let page: RollGeometry
    let subdivision: Int
    let duration: Double
    let loop: Range<Double>?
    let drafting: Bool
    let hidden: UUID?

    var body: some View {
        let notes = studio.notes(in: page.window)
        let drafts = studio.draftIDs
        return Canvas { context, size in
            page.drawGrid(in: &context, size: size, subdivision: subdivision, duration: duration, loop: loop)
            if drafting {
                page.drawNotes(notes.filter { !drafts.contains($0.id) }, in: &context)
                page.drawNotes(notes.filter { drafts.contains($0.id) }, in: &context, ghost: true)
            } else {
                page.drawNotes(notes, in: &context, hidden: hidden)
            }
        }
    }
}

private struct RollDrag {
    let page: RollGeometry
    let hit: RollGeometry.Hit?
    let drawing: Bool
    var value: DragGesture.Value

    var seekTime: Double? { hit == nil && !drawing ? page.time(at: value.location.x) : nil }

    func preview(subdivision: Int, loop: Range<Double>?) -> ChartNote? {
        guard let hit, hypot(value.translation.width, value.translation.height) >= 3 else { return nil }
        return page.dragging(hit, by: value.translation, subdivision: subdivision, loop: loop)
    }
}

private struct NoteGlyph: Shape {
    let kind: NoteKind

    func path(in rect: CGRect) -> Path {
        switch kind {
        case .tap, .hold:
            return Path(roundedRect: rect, cornerRadius: kind == .hold ? 4 : 2)
        case .flick, .drag:
            var mark = Path()
            let side = kind == .drag ? rect.midY : rect.midY + 1
            mark.move(to: CGPoint(x: rect.minX, y: side))
            mark.addLine(to: CGPoint(x: rect.midX, y: rect.minY))
            mark.addLine(to: CGPoint(x: rect.maxX, y: side))
            if kind == .flick {
                mark.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
                mark.addLine(to: CGPoint(x: rect.midX, y: rect.midY))
                mark.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            } else { mark.addLine(to: CGPoint(x: rect.midX, y: rect.maxY)) }
            mark.closeSubpath()
            return mark
        }
    }
}

private extension RollGeometry {
    func drawGrid(in context: inout GraphicsContext, size: CGSize, subdivision: Int, duration: Double, loop: Range<Double>?) {
        let ruler = CGRect(x: 0, y: 0, width: size.width, height: rulerHeight)
        context.fill(Path(ruler), with: .color(.white.opacity(0.035)))
        if let loop {
            let lower = max(plot.minX, column(loop.lowerBound)), upper = min(plot.maxX, column(loop.upperBound))
            if upper > lower {
                context.fill(Path(CGRect(x: lower, y: 0, width: upper - lower, height: size.height)), with: .color(Ink.mint.opacity(0.055)))
            }
        }
        for lane in 0...8 {
            let height = row(Double(lane) / 8).rounded() + 0.5
            let rule = CGRect(x: plot.minX, y: height, width: plot.width, height: 1)
            context.fill(Path(rule), with: .color(.white.opacity(lane == 4 ? 0.13 : 0.055)))
            if lane.isMultiple(of: 4) {
                let label = ["L", "C", "R"][lane / 4]
                context.draw(Text(label).font(Ink.mono).foregroundStyle(Ink.muted), at: CGPoint(x: 16, y: height))
            }
        }
        for line in gridLines(subdivision: subdivision) {
            let column = column(line.time).rounded()
            let opacity = line.isSubdivision ? 0.035 : (line.isMajor ? 0.20 : 0.095)
            let top = line.isSubdivision ? rulerHeight : (line.isMajor ? 0 : rulerHeight - 5)
            context.fill(Path(CGRect(x: column, y: top, width: 1, height: size.height - top)), with: .color(.white.opacity(opacity)))
            guard let text = line.label, column < plot.maxX - 6 - CGFloat(text.count) * 7 else { continue }
            context.draw(Text(text).font(Ink.mono).foregroundStyle(line.isMajor ? Color.white.opacity(0.85) : Ink.muted),
                         at: CGPoint(x: column + 6, y: rulerHeight / 2), anchor: .leading)
        }
        if duration > 0, column(duration) < plot.maxX {
            let edge = max(plot.minX, column(duration))
            context.fill(Path(CGRect(x: edge, y: 0, width: plot.maxX - edge, height: size.height)), with: .color(.black.opacity(0.3)))
        }
    }

    func drawNotes(_ notes: [ChartNote], in context: inout GraphicsContext, hidden: UUID? = nil, ghost: Bool = false) {
        guard notes.count > max(512, Int(plot.width) * 2) else {
            for note in notes where note.id != hidden { draw(note, in: context, ghost: ghost) }
            return
        }
        var marks: [NoteKind: [CGRect]] = [:]
        var bodies: [CGRect] = []
        for note in notes where note.id != hidden {
            guard let segment = segment(of: note) else { continue }
            let center = row(note.x).rounded()
            if let head = segment.head {
                marks[note.kind, default: []].append(CGRect(x: head.rounded() - 1, y: center - 3, width: 2, height: 6))
            }
            if note.kind == .hold {
                let start = segment.head ?? plot.minX, end = segment.tail ?? plot.maxX
                bodies.append(CGRect(x: start, y: center - 1, width: end - start, height: 2))
                if let tail = segment.tail {
                    marks[.hold, default: []].append(CGRect(x: tail.rounded() - 1, y: center - 3, width: 2, height: 6))
                }
            }
        }
        context.withCGContext { canvas in
            canvas.setAlpha(ghost ? 0.45 : 1)
            canvas.setFillColor(NSColor(NoteKind.hold.tint).withAlphaComponent(0.5).cgColor)
            canvas.fill(bodies)
            for kind in NoteKind.allCases {
                guard let rects = marks[kind] else { continue }
                canvas.setFillColor(NSColor(kind.tint).cgColor)
                canvas.fill(rects)
            }
        }
    }

    func draw(_ note: ChartNote, in layer: GraphicsContext, selected: Bool = false, ghost: Bool = false) {
        guard let segment = segment(of: note) else { return }
        var context = layer
        let start = segment.head ?? plot.minX - 8, end = segment.tail ?? plot.maxX + 8
        if segment.head == nil || segment.tail == nil {
            let left = segment.head == nil ? plot.minX : plot.minX - 10
            let right = segment.tail == nil ? plot.maxX : plot.maxX + 10
            context.clip(to: Path(CGRect(x: left, y: plot.minY - 10, width: right - left, height: plot.height + 20)))
        }
        let center = row(note.x), hold = note.kind == .hold
        let width: CGFloat = hold ? end - start + 6 : (note.kind == .flick ? 13 : 11)
        let height: CGFloat = note.kind == .tap || hold ? 8 : 11
        let rect = CGRect(x: start - (hold ? 3 : width / 2), y: center - height / 2, width: width, height: height)
        let path = NoteGlyph(kind: note.kind).path(in: rect)
        let tint = note.kind.tint
        context.fill(path, with: .color(tint.opacity(ghost ? 0.14 : (hold ? 0.50 : 1))))
        if ghost || hold {
            context.stroke(path, with: .color(tint), style: StrokeStyle(lineWidth: 1.2, dash: hold && ghost ? [4, 3] : []))
        }
        if hold && !ghost {
            for case let edge? in [segment.head, segment.tail] {
                let handle = CGRect(x: edge - 2.5, y: center - 5, width: 5, height: 10)
                context.fill(Path(roundedRect: handle, cornerRadius: 2), with: .color(tint))
            }
        }
        if selected {
            context.stroke(Path(roundedRect: rect.insetBy(dx: -3, dy: -3), cornerRadius: 4), with: .color(.white), lineWidth: 1.2)
        }
    }

    func drawNeedle(at time: Double, in context: inout GraphicsContext, height: CGFloat) {
        let mark = column(time)
        guard mark >= plot.minX - 1, mark <= plot.maxX + 1 else { return }
        context.fill(Path(CGRect(x: mark - 0.75, y: 0, width: 1.5, height: height)), with: .color(Ink.mint))
        var flag = Path()
        flag.addLines([CGPoint(x: mark - 5, y: 0), CGPoint(x: mark + 5, y: 0), CGPoint(x: mark + 5, y: 5),
                       CGPoint(x: mark, y: 10), CGPoint(x: mark - 5, y: 5)])
        flag.closeSubpath()
        context.fill(flag, with: .color(Ink.mint))
    }
}
