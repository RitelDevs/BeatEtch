import StudioCore
import SwiftUI

struct WaveformStrip: View {
    @ObservedObject var studio: Studio
    @GestureState private var region: Range<Double>?

    private var selection: Range<Double>? { region ?? studio.loopRange }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "waveform").foregroundStyle(Ink.muted)
                Text(studio.hasAudio ? studio.audioName : "未载入音乐")
                    .font(.system(size: 12, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                    .help(studio.audioName)
                Spacer(minLength: 8)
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
                    WaveEnvelope(peaks: peaks).equatable().foregroundStyle(Ink.muted.opacity(0.64))
                    WaveEnvelope(peaks: peaks).equatable().foregroundStyle(Ink.mint)
                        .mask(alignment: .leading) { Rectangle().frame(width: playhead) }
                    if let selection {
                        let lower = selection.lowerBound / length * width, upper = selection.upperBound / length * width
                        Rectangle().fill(Ink.mint.opacity(0.14)).frame(width: upper - lower)
                            .overlay(alignment: .leading) { Rectangle().fill(Ink.mint).frame(width: 2) }
                            .overlay(alignment: .trailing) { Rectangle().fill(Ink.mint).frame(width: 2) }
                            .offset(x: lower)
                    }
                    if studio.hasAudio {
                        Rectangle().fill(.white).frame(width: 1.5, height: height).offset(x: min(width - 1.5, playhead))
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
                .accessibilityValue(clockText(studio.currentTime, precise: true))
                .accessibilityAdjustableAction { direction in
                    guard studio.hasAudio else { return }
                    studio.seek(studio.currentTime + (direction == .increment ? 1 : -1) * 60 / studio.project.bpm)
                }
            }
        }
        .padding(.horizontal, 16).padding(.bottom, 9).background(Ink.studio)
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
            context.fill(envelope, with: .foreground)
        }
    }
}
