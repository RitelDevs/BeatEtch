import SwiftUI
import StudioCore

struct InspectorPane: View {
    @ObservedObject var studio: Studio
    let compact: Bool
    @State private var inspectingNote = false

    var body: some View {
        let note = inspectingNote ? studio.selected.flatMap(studio.note(id:)) : nil
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                rhythmTools
                    .padding(.horizontal, 16).padding(.vertical, compact ? 10 : 16)
                Divider()
                VStack(alignment: .leading, spacing: compact ? 8 : 14) {
                    HStack(spacing: 17) {
                        tab("工程信息", false)
                        tab("音符", true)
                        Spacer()
                        if inspectingNote {
                            HStack(spacing: 0) {
                                ToolIcon("上一个音符", "chevron.left") { studio.selectAdjacent(-1) }
                                ToolIcon("下一个音符", "chevron.right") { studio.selectAdjacent(1) }
                                ToolIcon("删除音符", "trash", action: studio.deleteSelected).disabled(note == nil)
                            }.disabled(studio.noteCount == 0 || !studio.canEdit)
                        }
                    }.frame(height: 27)
                    if inspectingNote { noteFields(note) } else { metadata }
                }.padding(.horizontal, 16).padding(.vertical, compact ? 10 : 16)
            }
            .font(.system(size: 12)).frame(maxWidth: .infinity, alignment: .leading)
        }
        .onChange(of: studio.selected) { _, selected in
            if selected != nil { inspectingNote = true }
        }
        .onChange(of: studio.audioName) { _, _ in inspectingNote = false }
    }

    private var rhythmTools: some View {
        VStack(alignment: .leading, spacing: compact ? 9 : 13) {
            HStack(spacing: 7) {
                Image(systemName: "waveform.path.ecg").foregroundStyle(Ink.mint).font(.system(size: 16))
                Text("节奏工坊").font(.system(size: 15, weight: .semibold))
                Spacer()
                if let analysis = studio.analysis {
                    Text("\(analysis.onsets.count) 个节奏点").font(.system(size: 11)).foregroundStyle(Ink.muted)
                }
            }
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("BPM").foregroundStyle(Ink.muted)
                    CommitField(display(studio.project.bpm), label: "BPM") { text in
                        guard let bpm = Double(text) else { studio.status = "请输入有效的 BPM"; return }
                        studio.updateMetadata { $0.bpm = bpm }
                    }.disabled(!studio.canEdit)
                }.frame(width: 83)
                VStack(alignment: .leading, spacing: 6) {
                    Text("吸附").foregroundStyle(Ink.muted)
                    Picker("每拍细分", selection: $studio.subdivision) {
                        Text("关闭").tag(0)
                        ForEach([1, 2, 3, 4, 8], id: \.self) { Text("每拍 \($0) 格").tag($0) }
                    }.labelsHidden().frame(maxWidth: .infinity).frame(height: 28)
                }
            }
            analysisInfo
            CalibrationPane(studio: studio, compact: compact)
            Divider()
            HStack {
                Text("走位").foregroundStyle(Ink.muted)
                Spacer()
                Text(studio.loopRange == nil ? "范围：全曲" : "范围：循环片段")
                    .font(.system(size: 11)).foregroundStyle(studio.loopRange == nil ? Ink.muted : Ink.mint)
            }
            HStack(spacing: 6) {
                ForEach(PhraseShape.allCases, id: \.self) { shape in
                    ShapeChoice(shape: shape, selected: studio.shape == shape) { studio.shape = shape }
                }
            }
            HStack(spacing: 10) {
                Text("密度").foregroundStyle(Ink.muted)
                Picker("密度", selection: $studio.density) {
                    Text("疏").tag(PhraseDensity.sparse)
                    Text("中").tag(PhraseDensity.regular)
                    Text("密").tag(PhraseDensity.dense)
                }.pickerStyle(.segmented).labelsHidden().controlSize(.small).frame(maxWidth: .infinity, alignment: .trailing)
            }
            if let draft = studio.draft {
                let replaced = studio.project.notes.count - draft.remaining.count
                Text(replaced > 0 ? "写入会替换范围内的 \(replaced) 个音符，可撤销。" : "草稿还没写入，可以先按空格试听。")
                    .font(.system(size: 11)).foregroundStyle(replaced > 0 ? NoteKind.drag.tint : Ink.muted)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Button("取消", action: studio.discardPhrase).buttonStyle(StudioButton(height: 33))
                    Button(action: studio.applyPhrase) {
                        Label("写入 \(draft.notes.count) 个音符", systemImage: "checkmark").frame(maxWidth: .infinity)
                    }.buttonStyle(StudioButton(accent: Ink.mint, height: 33))
                }
            } else {
                Button(action: studio.previewPhrase) {
                    Label("预览节奏草稿", systemImage: "wand.and.stars").frame(maxWidth: .infinity)
                }
                .buttonStyle(StudioButton(accent: Ink.mint, height: 33))
                .disabled(studio.analysis?.onsets.isEmpty != false)
                .help("根据音乐重音生成候选音符，试听后再决定是否写入。")
            }
        }.disabled(studio.isRecording)
    }

    @ViewBuilder private var analysisInfo: some View {
        if let suggestion = studio.analysis?.suggestedBPM {
            let matches = abs(studio.project.bpm - suggestion) < 0.001
            HStack(spacing: 5) {
                Image(systemName: matches ? "checkmark.circle" : "metronome")
                    .foregroundStyle(matches ? Ink.mint : Ink.muted)
                Text("检测到 \(display(suggestion)) BPM").foregroundStyle(Ink.muted)
                Spacer()
                if !matches {
                    Button("采用") { studio.updateMetadata { $0.bpm = suggestion } }
                        .buttonStyle(.plain).foregroundStyle(Ink.mint).disabled(!studio.canEdit)
                }
            }.font(.system(size: 11))
        } else {
            Text(analysisMessage).font(.system(size: 11)).foregroundStyle(Ink.muted)
                .help(studio.analysisError ?? analysisMessage)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var analysisMessage: String {
        if !studio.hasAudio { return "导入音乐后可检测节奏。" }
        if studio.isAnalyzing { return "正在本机分析节奏…" }
        if studio.analysisError != nil { return "无法分析此音频，仍可手动制谱。" }
        if studio.analysis?.onsets.isEmpty == true { return "未发现明显节奏点，仍可手动制谱。" }
        return "节拍不稳定，请手动设置 BPM。"
    }

    private func tab(_ label: String, _ isNote: Bool) -> some View {
        let active = isNote == inspectingNote
        return Button(label) { inspectingNote = isNote }
            .buttonStyle(.plain).font(.system(size: 13, weight: .semibold))
            .foregroundStyle(active ? .white : Ink.muted)
            .padding(.vertical, 6)
            .overlay(alignment: .bottom) { if active { Capsule().fill(Ink.mint).frame(height: 2) } }
            .accessibilityAddTraits(active ? .isSelected : [])
    }

    private var metadata: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
            metadataRow("曲名", \.title)
            metadataRow("作曲", \.composer)
            metadataRow("谱师", \.charter)
            metadataRow("难度", \.difficulty)
        }.disabled(!studio.canEdit)
    }

    @ViewBuilder private func noteFields(_ note: ChartNote?) -> some View {
        if let note {
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                GridRow {
                    Text("类型").foregroundStyle(Ink.muted)
                    Picker("音符类型", selection: Binding(get: { note.kind }, set: { kind in
                        amend(note) { value in
                            value.kind = kind
                            value.duration = kind == .hold ? max(value.duration, 60 / studio.project.bpm) : 0
                        }
                    })) {
                        ForEach(NoteKind.allCases, id: \.self) { Text($0.label).tag($0) }
                    }.labelsHidden()
                }
                numberRow("时间", unit: "秒", value: note.start) { value in amend(note) { $0.start = max(0, value) } }
                numberRow("横向", unit: "%", value: note.x * 100) { value in amend(note) { $0.x = min(1, max(0, value / 100)) } }
                if note.kind == .hold {
                    numberRow("时长", unit: "秒", value: note.duration) { value in
                        if value > 0 { amend(note) { $0.duration = value } }
                    }
                }
            }.id(note.id).disabled(!studio.canEdit)
        } else {
            Text(studio.isDrafting ? "写入或取消草稿后可编辑音符。" : "在轨道上选择音符，或点画笔添加。")
                .foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func metadataRow(_ name: String, _ key: WritableKeyPath<ChartProject, String>) -> some View {
        GridRow {
            Text(name).foregroundStyle(Ink.muted)
            CommitField(studio.project[keyPath: key], label: name) { text in
                studio.updateMetadata { $0[keyPath: key] = text }
            }
        }
    }

    private func numberRow(_ name: String, unit: String, value: Double, change: @escaping (Double) -> Void) -> some View {
        GridRow {
            Text(name).foregroundStyle(Ink.muted)
            HStack(spacing: 6) {
                CommitField(display(value), label: name) { text in
                    if let number = Double(text), number.isFinite { change(number) }
                }
                Text(unit).font(.caption).foregroundStyle(Ink.muted)
            }
        }
    }

    private func display(_ value: Double) -> String {
        value.formatted(.number.locale(Locale(identifier: "en_US_POSIX")).grouping(.never).precision(.fractionLength(0...4)))
    }

    private func amend(_ original: ChartNote, change: (inout ChartNote) -> Void) {
        guard var current = studio.note(id: original.id) else { return }
        change(&current)
        studio.updateNote(fitToSong(current, duration: studio.duration))
    }

}

private struct CalibrationPane: View {
    @ObservedObject var studio: Studio
    let compact: Bool
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 4 : 8) {
            Button { expanded.toggle() } label: {
                HStack(spacing: 6) {
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .semibold)).frame(width: 10).foregroundStyle(Ink.mint)
                    Text("校准").font(.system(size: 12, weight: .medium))
                    Spacer(minLength: 0)
                    Text("首拍 \(signed(studio.project.firstBeatMS)) ms")
                    Text("延迟 \(signed(studio.deviceLatencyMS)) ms")
                }
                .font(.system(size: 11)).monospacedDigit().lineLimit(1)
                .frame(height: 22).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(expanded ? "收起校准" : "展开校准")
            .accessibilityValue("首拍偏移 \(studio.project.firstBeatMS) 毫秒，设备延迟 \(studio.deviceLatencyMS) 毫秒")

            if expanded {
                VStack(alignment: .leading, spacing: compact ? 5 : 7) {
                    milliseconds("首拍偏移", value: studio.project.firstBeatMS,
                                 range: ChartProject.supportedFirstBeatMS, set: studio.setFirstBeatMS)
                    Text("首拍晚于歌曲起点填正数，早于起点填负数。")
                    Button {
                        studio.setFirstBeatMS(Int((studio.currentTime * 1_000).rounded()))
                    } label: {
                        Label("用播放头设首拍", systemImage: "playhead").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(StudioButton(height: 27))
                    .disabled(!studio.hasAudio && studio.noteCount == 0)
                    Divider()
                    milliseconds("设备延迟", value: studio.deviceLatencyMS,
                                 range: -500...500, set: studio.setDeviceLatencyMS)
                    Text("按键偏晚填正数，偏早填负数（±500 ms）。")
                    Text("跟同轨音符按至少 4 次，取中位数。")
                    samples
                }
                .font(.system(size: 11)).foregroundStyle(Ink.muted)
                .fixedSize(horizontal: false, vertical: true).disabled(!studio.canEdit)
            }
        }
    }

    private func milliseconds(_ name: String, value: Int, range: ClosedRange<Int>, set: @escaping (Int) -> Void) -> some View {
        HStack(spacing: 6) {
            Text(name).font(.system(size: 12))
            CommitField(String(value), label: "\(name)（毫秒）") { text in
                guard let number = Int(text), range.contains(number) else {
                    studio.status = "\(name)请输入 \(range.lowerBound) 到 \(range.upperBound) 之间的整数毫秒"
                    return
                }
                set(number)
            }.font(Ink.mono).foregroundStyle(.primary)
            Text("ms")
            ToolIcon("重置\(name)", "arrow.counterclockwise") { set(0) }.disabled(value == 0)
        }
    }

    private var samples: some View {
        let count = studio.latencySamples.count
        let suggestion = studio.suggestedLatencyMS
        return HStack(spacing: 6) {
            Text(count < 4 ? "采样 \(count)/4" : "采样 \(count) 次").monospacedDigit()
            Button("清空", action: studio.clearLatencySamples)
                .buttonStyle(.plain).disabled(count == 0).accessibilityLabel("清空延迟采样")
            Spacer(minLength: 0)
            Button(suggestion.map { "应用 \(signed($0)) ms" } ?? "应用建议") {
                if let suggestion { studio.setDeviceLatencyMS(suggestion) }
            }
            .buttonStyle(StudioButton(accent: Ink.mint, height: 27))
            .disabled(suggestion == nil || suggestion == studio.deviceLatencyMS)
            .help("仅本次会话有效。换设备后请清空采样，重新测量。")
        }
    }

    private func signed(_ value: Int) -> String {
        value > 0 ? "+\(value)" : String(value)
    }
}

private struct ShapeChoice: View {
    let shape: PhraseShape
    let selected: Bool
    let action: () -> Void

    private var motif: (String, [Double]) {
        switch shape {
        case .alternate: return ("交替", [0.8, 0.2, 0.8, 0.2, 0.8, 0.2])
        case .wave: return ("波浪", [0.9, 0.6, 0.25, 0.05, 0.38, 0.75])
        case .fold: return ("收拢", [0.98, 0.02, 0.78, 0.22, 0.6, 0.4])
        }
    }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Canvas { context, size in
                    let points = motif.1.enumerated().map { index, value in
                        CGPoint(x: CGFloat(index) / 5 * size.width, y: value * size.height)
                    }
                    var route = Path(); route.addLines(points)
                    context.stroke(route, with: .color((selected ? Ink.mint : Ink.muted).opacity(0.55)), lineWidth: 1)
                    for point in points {
                        context.fill(Path(ellipseIn: CGRect(x: point.x - 1.8, y: point.y - 1.8, width: 3.6, height: 3.6)), with: .foreground)
                    }
                }.frame(width: 42, height: 14).accessibilityHidden(true)
                Text(motif.0).font(.system(size: 11, weight: .medium))
            }
            .frame(maxWidth: .infinity).frame(height: 58)
            .foregroundStyle(selected ? Ink.mint : Ink.muted)
            .background(selected ? Ink.mint.opacity(0.09) : Ink.studio, in: RoundedRectangle(cornerRadius: 7))
            .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(selected ? Ink.mint.opacity(0.65) : Ink.line) }
            .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct CommitField: View {
    let value: String, label: String
    let commit: (String) -> Void
    @State private var draft: String
    @FocusState private var focused: Bool

    init(_ value: String, label: String, commit: @escaping (String) -> Void) {
        self.value = value; self.label = label; self.commit = commit
        _draft = State(initialValue: value)
    }

    var body: some View {
        TextField(label, text: $draft).labelsHidden().accessibilityLabel(label).focused($focused)
            .textFieldStyle(.plain).padding(.horizontal, 8).frame(height: 28)
            .background(Ink.pad.opacity(0.65), in: RoundedRectangle(cornerRadius: 5))
            .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(focused ? Ink.mint : Ink.line).allowsHitTesting(false) }
            .onSubmit { focused = false }
            .onChange(of: focused) { _, now in
                if !now {
                    let submitted = draft.trimmingCharacters(in: .whitespacesAndNewlines)
                    draft = value
                    if submitted != value { commit(submitted) }
                }
            }
            .onChange(of: value) { _, newValue in draft = newValue }
    }
}
