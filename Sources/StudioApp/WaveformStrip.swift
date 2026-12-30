import StudioCore
import SwiftUI

struct WaveformStrip: View {
    @ObservedObject var studio: Studio
    @GestureState private var region: Range<Double>?

    private var selection: Range<Double>? { region ?? studio.loopRange }

    var body: some View {
        let grid = studio.project.grid
        let offset = studio.project.firstBeatMS
        let firstBeat = offset == 0 ? "首拍 0 ms" : String(format: "首拍 %+d ms", offset)
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "waveform").foregroundStyle(Ink.muted)
                Text(studio.hasAudio ? studio.audioName : "未载入音乐")
                    .font(.system(size: 12, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                    .help(studio.audioName)
                Spacer(minLength: 8)
                if studio.hasAudio {
                    Text(firstBeat).font(Ink.mono).foregroundStyle(NoteKind.drag.tint).fixedSize()
                }
                if let selection {
                    Image(systemName: "repeat").foregroundStyle(Ink.mint)
                    Text(clockText(selection.lowerBound, precise: true) + " – " + clockText(selection.upperBound, precise: true))
                        .foregroundStyle(Ink.mint).font(Ink.mono).fixedSize()
                    ToolIcon("清除循环选区  C", "xmark.circle", action: studio.toggleLoop).disabled(!studio.canEdit)
                } else if studio.isAnalyzing {
                    ProgressView().controlSize(.mini)
                    Text("正在分析音频…").font(.caption).foregroundStyle(Ink.muted)
                } else if studio.hasAudio {
                    Text(studio.isDrafting ? "全曲预览 · 点击定位" : "点击定位，拖选循环片段")
                        .font(.caption).foregroundStyle(Ink.muted).fixedSize()
                }
            }.frame(height: 32)
            GeometryReader { proxy in
                let width = max(1, proxy.size.width), height = proxy.size.height
                let length = max(0.001, studio.duration)
                let playhead = min(width, studio.currentTime / length * width)
                let peaks = studio.analysis?.peaks ?? []
                ZStack(alignment: .leading) {
                    ZStack(alignment: .leading) {
                        Rectangle().fill(Ink.muted.opacity(0.64))
                        Rectangle().fill(Ink.mint).frame(width: playhead)
                    }
                    .mask { WaveEnvelope(peaks: peaks).equatable() }
                    if let selection {
                        let lower = selection.lowerBound / length * width, upper = selection.upperBound / length * width
                        Rectangle().fill(Ink.mint.opacity(0.14)).frame(width: upper - lower)
                            .overlay(alignment: .leading) { Rectangle().fill(Ink.mint).frame(width: 2) }
                            .overlay(alignment: .trailing) { Rectangle().fill(Ink.mint).frame(width: 2) }
                            .offset(x: lower)
                    }
                    if studio.hasAudio {
                        Rectangle().fill(.white).frame(width: 1.5, height: height).offset(x: min(width - 1.5, playhead))
                        WaveGrid(grid: grid, length: length).equatable().allowsHitTesting(false)
                    }
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).updating($region) { value, state, _ in
                    guard studio.canEdit, abs(value.translation.width) >= 4 else { state = nil; return }
                    let start = min(width, max(0, value.startLocation.x)) * length / width
                    let end = min(width, max(0, value.location.x)) * length / width
                    state = min(start, end)..<max(start, end)
                }.onEnded { value in
                    let end = min(width, max(0, value.location.x)) * length / width
                    if abs(value.translation.width) < 4 || studio.isDrafting { studio.seek(end) }
                    else { studio.setLoop(from: value.startLocation.x * length / width, to: end) }
                })
                .allowsHitTesting(studio.hasAudio && !studio.isRecording)
                .accessibilityElement().accessibilityLabel("全曲波形与播放进度")
                .accessibilityValue(studio.hasAudio ? "\(clockText(studio.currentTime, precise: true))，\(firstBeat)" : "未载入音乐")
                .accessibilityAdjustableAction { direction in
                    guard studio.hasAudio else { return }
                    studio.seek(studio.currentTime + (direction == .increment ? 1 : -1) * grid.beat)
                }
            }
        }
        .padding(.horizontal, 16).padding(.bottom, 9).background(Ink.studio)
    }
}

private struct WaveGrid: View, Equatable {
    let grid: BeatGrid
    let length: Double

    var body: some View {
        Canvas { context, size in
            guard size.width > 0 else { return }
            let spacing = size.width * grid.beat / length
            let step = spacing >= 10 ? 1 : 4 * max(1, Int(ceil(10 / (4 * spacing))))
            let first = Int(ceil(grid.beatIndex(at: 0) / Double(step))) * step
            let last = Int(floor(grid.beatIndex(at: length)))
            var ticks = Path()
            for index in stride(from: first, through: last, by: step) where index != 0 {
                let column = grid.time(at: Double(index)) / length * size.width
                ticks.addRect(CGRect(x: column.rounded(), y: 0, width: 1, height: index.isMultiple(of: 4) ? 6 : 3))
            }
            context.fill(ticks, with: .color(Ink.muted.opacity(0.65)))
            guard (0...length).contains(grid.origin) else { return }
            let column = grid.origin / length * size.width
            let tint = NoteKind.drag.tint
            var line = Path()
            line.move(to: CGPoint(x: column, y: 0))
            line.addLine(to: CGPoint(x: column, y: size.height))
            context.stroke(line, with: .color(tint), style: StrokeStyle(lineWidth: 1.5, dash: [3, 2]))
            var flag = Path()
            flag.addLines([CGPoint(x: max(0, column - 5), y: 0), CGPoint(x: min(size.width, column + 5), y: 0),
                           CGPoint(x: column, y: 8)])
            flag.closeSubpath()
            context.fill(flag, with: .color(tint))
        }
    }
}

private struct WaveEnvelope: View, Equatable {
    let peaks: [Float]

    var body: some View {
        Canvas { context, size in
            let columns = max(1, Int(size.width / 2))
            var envelope = Path()
            for index in 0..<columns {
                let first = index * peaks.count / columns
                let last = min(peaks.count, max(first + 1, (index + 1) * peaks.count / columns))
                let peak = CGFloat(peaks[first..<last].max() ?? 0)
                let height = max(1, size.height * peak)
                envelope.addRect(CGRect(x: CGFloat(index) * size.width / CGFloat(columns),
                                        y: (size.height - height) * 0.5, width: 1.4, height: height))
            }
            context.fill(envelope, with: .color(.white))
        }
    }
}
