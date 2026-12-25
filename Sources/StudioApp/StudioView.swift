import SwiftUI
import StudioCore

enum Ink {
    static let studio = Color(red: 0.071, green: 0.078, blue: 0.098)
    static let panel = Color(red: 0.094, green: 0.105, blue: 0.125)
    static let pad = Color(red: 0.048, green: 0.057, blue: 0.068)
    static let line = Color.white.opacity(0.105)
    static let muted = Color(red: 0.65, green: 0.69, blue: 0.73)
    static let mint = Color(red: 0.753, green: 0.988, blue: 0.439)
    static let coral = Color(red: 1, green: 0.45, blue: 0.43)
    static let mono = Font.system(size: 11, weight: .medium, design: .monospaced)
}

extension NoteKind {
    var label: String { rawValue.capitalized }
    var tint: Color {
        switch self {
        case .tap: return Color(red: 0.39, green: 0.79, blue: 1)
        case .hold: return Ink.mint
        case .flick: return Ink.coral
        case .drag: return Color(red: 1, green: 0.81, blue: 0.36)
        }
    }
}

func clockText(_ time: Double, precise: Bool = false) -> String {
    let milliseconds = Int(max(0, min(time.isFinite ? time : 0, 1e9)) * 1000)
    let base = String(format: "%02d:%02d", milliseconds / 60000, milliseconds / 1000 % 60)
    return precise ? base + String(format: ".%03d", milliseconds % 1000) : base
}

struct StudioView: View {
    @ObservedObject var studio: Studio
    @State private var dropping = false

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            HStack(spacing: 0) {
                GeometryReader { space in
                    VStack(spacing: 0) {
                        PerformanceStage(studio: studio)
                        Divider()
                        WaveformStrip(studio: studio).frame(height: 91)
                        Divider()
                        NoteRoll(studio: studio).frame(height: min(345, max(178, space.size.height * 0.35)))
                    }
                }
                Divider()
                GeometryReader { space in
                    InspectorPane(studio: studio, compact: space.size.height < 581)
                }.frame(width: 262).background(Ink.panel)
            }
            Divider()
            footer
        }
        .background(Ink.studio)
        .preferredColorScheme(.dark)
        .tint(Ink.mint)
        .frame(minWidth: 900, minHeight: 620)
        .overlay {
            if dropping && studio.canEdit {
                Rectangle().strokeBorder(Ink.mint, lineWidth: 3).allowsHitTesting(false)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard studio.canEdit, let url = urls.first, url.isFileURL else { return false }
            if url.pathExtension.lowercased() == "tbstudio" { studio.openURL(url); return true }
            do { return try studio.loadAudio(url) }
            catch { studio.status = "导入失败：" + error.localizedDescription; return false }
        } isTargeted: { dropping = $0 }
    }

    private var header: some View {
        HStack(spacing: 14) {
            HStack(spacing: 10) {
                EtchLogo().frame(width: 31, height: 31).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(StudioBrand.name).font(.system(size: 17, weight: .bold))
                        Text(StudioBrand.chineseName).font(.system(size: 12, weight: .semibold)).foregroundStyle(Ink.mint)
                    }.fixedSize().accessibilityElement(children: .combine)
                    HStack(spacing: 5) {
                        if studio.isDemo { Text("示例").foregroundStyle(Ink.mint) }
                        Text(studio.projectName).lineLimit(1).truncationMode(.middle)
                        if studio.dirty { Circle().frame(width: 5, height: 5).accessibilityLabel("未保存") }
                    }.font(.system(size: 11)).foregroundStyle(Ink.muted)
                }
            }.frame(minWidth: 150, maxWidth: 210, alignment: .leading)
            Spacer(minLength: 0)
            transport
            Spacer(minLength: 0)
            HStack(spacing: 5) {
                ToolIcon("新建工程  ⌘N", "doc.badge.plus", action: studio.newProject)
                ToolIcon("打开工程  ⌘O", "folder", action: studio.openProject)
                ToolIcon("保存工程  ⌘S", "square.and.arrow.down", action: studio.saveProject)
                Divider().frame(height: 18).padding(.horizontal, 5)
                Button(action: studio.importAudio) { Label("导入", systemImage: "waveform.badge.plus") }
                    .buttonStyle(StudioButton()).help("导入音乐  ⌘I")
                Button(action: studio.exportPEZ) { Label("导出 PEZ", systemImage: "square.and.arrow.up") }
                    .buttonStyle(StudioButton()).help("导出 PEZ 谱包  ⌘E")
                    .disabled(!studio.hasAudio || studio.project.notes.isEmpty)
            }.fixedSize().disabled(!studio.canEdit)
        }
        .lineLimit(1).padding(.horizontal, 16).frame(height: 64).background(Ink.panel)
    }

    private var transport: some View {
        HStack(spacing: 7) {
            ToolIcon("回到开头", "backward.end.fill") { studio.seek(studio.loopRange?.lowerBound ?? 0) }
                .disabled(studio.isRecording)
            Button(action: studio.togglePlayback) {
                Image(systemName: studio.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 15, weight: .bold)).frame(width: 23)
            }
            .buttonStyle(StudioButton(accent: Ink.mint, height: 34))
            .disabled(studio.isRecording)
            .accessibilityLabel(studio.isPlaying ? "暂停" : "播放").help("播放或暂停  空格")
            Button(action: studio.toggleRecording) {
                HStack(spacing: 6) {
                    Image(systemName: studio.isRecording ? "stop.fill" : "circle.fill")
                        .foregroundStyle(studio.isRecording ? Color.black : Ink.coral).font(.system(size: 11))
                    Text(studio.isRecording ? "停止" : "录制")
                }
            }
            .buttonStyle(StudioButton(accent: studio.isRecording ? Ink.coral : nil, height: 34))
            .disabled(studio.isDrafting).help("开始或停止录制  R")
            ToolIcon("切换循环  C", "repeat", active: studio.loopRange != nil, action: studio.toggleLoop)
                .disabled(!studio.canEdit)
            Divider().frame(height: 23).padding(.horizontal, 4)
            Text(clockText(studio.currentTime, precise: true)).font(.system(size: 19, weight: .medium, design: .monospaced))
                .accessibilityLabel("播放时间 \(clockText(studio.currentTime, precise: true))")
            Text("/ " + clockText(studio.duration)).font(Ink.mono).foregroundStyle(Ink.muted)
        }.fixedSize().disabled(!studio.hasAudio)
    }

    private var footer: some View {
        HStack(spacing: 7) {
            ToolIcon("撤销  ⌘Z", "arrow.uturn.backward", action: studio.undo).disabled(!studio.canUndo)
            ToolIcon("重做  ⇧⌘Z", "arrow.uturn.forward", action: studio.redo).disabled(!studio.canRedo)
            Divider().frame(height: 13).padding(.trailing, 5)
            Circle().fill(studio.isRecording ? Ink.coral : Ink.mint).frame(width: 6, height: 6)
            Text(studio.status).lineLimit(1).truncationMode(.middle).help(studio.status)
            Spacer(minLength: 8)
            Text(studio.isDrafting ? "空格  试听     Esc  取消草稿" : "空格  播放     R  录制     C  循环     ⌘Z  撤销").fixedSize()
        }
        .font(.system(size: 11)).foregroundStyle(Ink.muted)
        .padding(.horizontal, 12).frame(height: 31).background(Ink.panel)
    }
}

private struct EtchLogo: View {
    private static let mark = EtchMark()

    var body: some View {
        Canvas { context, size in
            let scale = min(size.width, size.height) / 700
            context.translateBy(x: size.width / 2, y: size.height / 2)
            context.scaleBy(x: scale, y: -scale)
            context.translateBy(x: -512, y: -512)
            context.fill(Path(Self.mark.grooves), with: .color(Ink.mint))
            context.fill(Path(Self.mark.accent), with: .color(NoteKind.tap.tint))
        }
    }
}

struct StudioButton: ButtonStyle {
    var accent: Color?
    var height: CGFloat = 29
    @Environment(\.isEnabled) private var enabled
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 12, weight: .semibold))
            .foregroundStyle(accent == nil ? Color.white : Ink.pad)
            .padding(.horizontal, 10).frame(height: height)
            .background(accent ?? .white.opacity(hovering ? 0.15 : 0.075), in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle()).opacity(enabled ? (configuration.isPressed ? 0.66 : 1) : 0.4)
            .onHover { hovering = $0 }
    }
}

struct ToolIcon: View {
    let name: String, symbol: String
    var active: Bool
    let action: () -> Void
    @State private var hovering = false

    init(_ name: String, _ symbol: String, active: Bool = false, action: @escaping () -> Void) {
        self.name = name; self.symbol = symbol; self.active = active; self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 14, weight: .medium))
                .foregroundStyle(active ? Ink.mint : Color.primary)
                .frame(width: 27, height: 26)
                .background(active ? Ink.mint.opacity(0.12) : Color.white.opacity(hovering ? 0.09 : 0),
                            in: RoundedRectangle(cornerRadius: 5))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(name).accessibilityLabel(name)
        .onHover { hovering = $0 }
    }
}
