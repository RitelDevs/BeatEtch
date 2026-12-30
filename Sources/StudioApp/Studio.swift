import AppKit
import AVFoundation
import Combine
import StudioCore
import UniformTypeIdentifiers

@MainActor
final class Studio: NSObject, ObservableObject, AVAudioPlayerDelegate {
    // Publish a lightweight revision. Publishing the entire value forces a copy
    // of the note array at every contact, even within a single undoable take.
    private var chart = IndexedChart(ChartProject())
    private var previewChart: IndexedChart?
    private(set) var draftIDs: Set<UUID> = []
    @Published private(set) var notesRevision: UInt64 = 0
    private(set) var project: ChartProject {
        get { chart.project }
        set { chartChanged(notesChanged: chart.setProject(newValue)) }
    }
    private func chartChanged(notesChanged: Bool = true) {
        notesRevision &+= 1
        if notesChanged && !isRecording { clearLatencySamples() }
        if notesChanged && isPlaying && !isRecording { refreshMonitor() }
    }

    @Published var selected: UUID?
    @Published private(set) var currentTime = 0.0
    @Published private(set) var duration = 0.0
    @Published private(set) var isPlaying = false
    @Published private(set) var isRecording = false
    @Published private(set) var deviceLatencyMS = 0
    @Published private(set) var latencySamples: [Double] = []
    private var lastSampled = [Int: UUID]()
    private var recordingLatency: Double { Double(deviceLatencyMS) / 1_000 }
    @Published private(set) var audioName = ""
    @Published var subdivision = 4 {
        didSet { if isDrafting { previewPhrase() } }
    }
    @Published var status = "就绪"
    @Published private(set) var activeTouches: [Int: CGPoint] = [:]
    @Published private(set) var dirty = false
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false
    @Published private(set) var isDemo = false
    @Published private(set) var isPreparingDemo = false
    @Published private(set) var isAnalyzing = false
    @Published private(set) var analysis: AudioAnalysis?
    @Published private(set) var analysisError: String?
    @Published private(set) var loopRange: Range<Double>?
    @Published private(set) var draft: RhythmDraft? {
        didSet {
            draftIDs = Set(draftNotes.map(\.id))
            previewChart = draft.map { draft in
                var copy = project
                copy.notes = draft.remaining + draft.notes
                return IndexedChart(copy)
            }
            chartChanged()
        }
    }
    @Published var monitorEnabled = true {
        didSet { if isPlaying { refreshMonitor() } }
    }
    @Published var shape = PhraseShape.alternate {
        didSet { if isDrafting { previewPhrase() } }
    }
    @Published var density = PhraseDensity.regular {
        didSet { if isDrafting { previewPhrase() } }
    }
    @Published private(set) var timing: (time: Double, error: Double)?

    var projectName: String { projectURL?.deletingPathExtension().lastPathComponent ?? project.title }
    var hasAudio: Bool { player != nil }
    var isDrafting: Bool { draft != nil }
    var draftNotes: [ChartNote] { draft?.notes ?? [] }
    var visibleNotes: [ChartNote] { draft?.remaining ?? project.notes }
    private var timeline: IndexedChart { previewChart ?? chart }
    var noteCount: Int { timeline.project.notes.count }
    var lastNoteEnd: Double { timeline.lastEnd }
    func notes(in window: ClosedRange<Double>) -> [ChartNote] { timeline.overlapping(window) }
    func hit(at point: CGPoint, on page: RollGeometry) -> RollGeometry.Hit? {
        page.hit(at: point, querying: chart.overlapping)
    }
    func note(id: UUID) -> ChartNote? { chart.note(id: id) }
    func playbackNotes(in range: Range<Double>) -> IndexedChart.Cursor { timeline.starting(in: range) }

    func selectAdjacent(_ direction: Int) {
        guard canEdit, let next = chart.adjacent(to: selected, direction: direction) else { return }
        selected = next.id
        seek(next.start)
    }

    var canEdit: Bool { !isRecording && !isDrafting }
    private var analysisTask: Task<AudioAnalysis, Error>?
    private var demoTrack: DemoTrack?
    private var mediaID = UUID()
    private var history: [ChartProject] = [], future: [ChartProject] = []
    private var takeStart: ChartProject?
    private var recorder = GestureRecorder()
    private let monitor = NoteMonitor()
    private var player: AVAudioPlayer?
    private var audioURL: URL?, projectURL: URL?
    private var timer: Timer?
    private var savedProject = ChartProject()
    private var audioChanged = false
    // Device and event timestamps advance independently. Keep an anchor in each domain.
    private var deviceStart = 0.0, songStart = 0.0, uptimeStart = 0.0

    private func updateFlags() {
        dirty = audioChanged || project != savedProject
        canUndo = !history.isEmpty && canEdit
        canRedo = !future.isEmpty && canEdit
    }

    private func remember(_ old: ChartProject) {
        history.append(old)
        if history.count > 64 { history.removeFirst() }
        future.removeAll()
    }

    func updateMetadata(_ change: (inout ChartProject) -> Void) {
        guard canEdit else { return }
        var next = project
        change(&next)
        guard next != project else { return }
        do { try next.validate() } catch { status = error.localizedDescription; return }
        remember(project); project = next; updateFlags()
    }

    func setFirstBeatMS(_ value: Int) {
        updateMetadata { $0.firstBeatMS = value }
    }

    func setDeviceLatencyMS(_ value: Int) {
        guard canEdit else { return }
        guard (-500...500).contains(value) else { status = "设备延迟必须在 ±500 ms 内"; return }
        deviceLatencyMS = value
        timing = nil
    }

    var suggestedLatencyMS: Int? {
        guard latencySamples.count >= 4 else { return nil }
        let ordered = latencySamples.sorted()
        let middle = ordered.count / 2
        let median = (ordered[middle] + ordered[(ordered.count - 1) / 2]) / 2
        return min(500, max(-500, Int(median.rounded())))
    }

    func clearLatencySamples() {
        if !latencySamples.isEmpty { latencySamples.removeAll() }
        lastSampled.removeAll(keepingCapacity: true)
        timing = nil
    }

    func updateNote(_ note: ChartNote) {
        guard canEdit, let old = chart.note(id: note.id), old != note else { return }
        // The rest of the project is already valid and this edit keeps its ID.
        do { try note.validate() } catch { status = error.localizedDescription; return }
        remember(project)
        chart.replace(note)
        chartChanged()
        updateFlags()
    }

    func addNote(at time: Double, x: Double, kind: NoteKind = .tap, on page: RollGeometry? = nil) {
        guard canEdit, time.isFinite, x.isFinite else { return }
        let raw = ChartNote(kind: kind, start: max(0, time), duration: kind == .hold ? 60 / project.bpm : 0,
                            x: min(1, max(0, x)))
        let note = project.grid.drawing(raw, subdivision: subdivision, duration: duration, loop: loopRange)
        do { try note.validate() } catch { status = error.localizedDescription; return }
        remember(project)
        chart.append(note)
        chartChanged()
        updateFlags(); selected = note.id
        if let page, !isPlaying, !page.contains(note) { seek(note.start) }
    }

    func deleteSelected() {
        guard canEdit, let id = selected else { return }
        if chart.note(id: id) != nil {
            remember(project)
            chart.remove(id: id)
            chartChanged()
            updateFlags()
        }
        selected = nil
    }

    func undo() {
        guard canEdit, let previous = history.popLast() else { return }
        future.append(project); project = previous; selected = nil; updateFlags()
    }
    func redo() {
        guard canEdit, let next = future.popLast() else { return }
        history.append(project); project = next; selected = nil; updateFlags()
    }

    private func install(_ next: AVAudioPlayer?, url: URL?, name: String?) {
        player?.delegate = nil; player?.stop()
        player = next; next?.delegate = self
        audioURL = url; audioName = name ?? ""; duration = next?.duration ?? 0; currentTime = 0
        mediaID = UUID()
        isDemo = false; loopRange = nil; draft = nil; selected = nil
        analyzeAudio()
    }

    private func analyzeAudio() {
        analysisTask?.cancel()
        analysis = nil; analysisError = nil; isAnalyzing = false
        guard let audioURL else { return }
        isAnalyzing = true
        let source = mediaID
        let work = Task.detached(priority: .utility) { try AudioAnalysis.analyze(audioURL) }
        analysisTask = work
        Task { [weak self] in
            let result = await work.result
            guard let self, source == self.mediaID, !work.isCancelled else { return }
            self.isAnalyzing = false
            self.analysisTask = nil
            switch result {
            case .success(let analysis): self.analysis = analysis
            case .failure(let error): self.analysisError = error.localizedDescription
            }
        }
    }

    func closeSession() {
        stop()
        analysisTask?.cancel()
        demoTrack = nil
    }

    func openDemo() async {
        guard !isPreparingDemo, canEdit else { return }
        isPreparingDemo = true
        defer { isPreparingDemo = false }
        let source = mediaID
        do {
            if demoTrack == nil {
                demoTrack = try await Task.detached(priority: .userInitiated) { try DemoTrack() }.value
            }
            guard source == mediaID, canEdit, let url = demoTrack?.url else { return }
            let next = try Self.prepare(url)
            stop()
            guard permitDiscard() else { return }
            install(next, url: url, name: "夜航.wav")
            project = StudioDemo.project; projectURL = nil; isDemo = true
            resetEdits(); status = "示例已就绪，按空格播放"
        } catch { status = "无法载入示例：" + error.localizedDescription }
    }

    func previewPhrase() {
        guard !isRecording, let analysis, duration > 0 else { return }
        let range = loopRange ?? 0..<duration
        let proposal = RhythmDraft(project: project, onsets: analysis.onsets, range: range,
                                   subdivision: subdivision, shape: shape, density: density)
        guard !proposal.notes.isEmpty else {
            draft = nil; updateFlags(); status = "这段没有可用的节奏点，请扩大范围或关闭吸附"
            return
        }
        draft = proposal; selected = nil; updateFlags()
        status = "正在预览草稿，原谱未改动"
    }

    func discardPhrase() {
        guard isDrafting else { return }
        draft = nil; updateFlags(); status = "已取消草稿"
    }

    func applyPhrase() {
        guard let draft, let previewChart, !isRecording else { return }
        do { try previewChart.project.validate() } catch { status = error.localizedDescription; return }
        remember(project)
        chart = previewChart
        self.draft = nil
        updateFlags()
        selected = draft.notes.first?.id
        status = "已写入 \(draft.notes.count) 个音符，可按 ⌘Z 撤销"
    }

    @discardableResult
    func loadAudio(_ url: URL) throws -> Bool {
        guard !isDrafting else { status = "请先写入或取消草稿"; return false }
        let next = try Self.prepare(url)
        stop()
        if isDemo {
            guard permitDiscard() else { return false }
            project = ChartProject(); projectURL = nil; resetEdits()
        }
        if project == ChartProject(), projectURL == nil {
            let title = url.deletingPathExtension().lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
            if !title.isEmpty { project.title = title }
        }
        install(next, url: url, name: url.lastPathComponent)
        audioChanged = true; updateFlags(); status = "已导入音乐"
        return true
    }

    private static func prepare(_ url: URL) throws -> AVAudioPlayer {
        let next = try AVAudioPlayer(contentsOf: url)
        guard next.duration.isFinite, next.duration > 0, next.duration <= ChartProject.maximumTime,
              next.prepareToPlay() else {
            throw NSError(domain: "Studio", code: 1, userInfo: [NSLocalizedDescriptionKey: "无法播放此音频。"])
        }
        return next
    }

    func importAudio() {
        guard !isDrafting else { return }
        stop()
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio]; panel.prompt = "导入音乐"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try loadAudio(url) } catch { status = "导入失败：" + error.localizedDescription }
    }
    func newProject() {
        guard !isDrafting else { return }
        stop()
        guard permitDiscard() else { return }
        install(nil, url: nil, name: nil); project = ChartProject(); projectURL = nil
        resetEdits(); status = "新工程"
    }
    private func resetEdits() {
        history.removeAll(); future.removeAll(); selected = nil; savedProject = project
        audioChanged = false; updateFlags()
    }
    func openProject() {
        guard !isDrafting else { return }
        stop()
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.studioProject]
        panel.treatsFilePackagesAsDirectories = false; panel.prompt = "打开工程"
        if panel.runModal() == .OK, let url = panel.url { openURL(url) }
    }
    func openURL(_ url: URL) {
        guard !isDrafting else { status = "请先写入或取消草稿"; return }
        stop()
        guard permitDiscard() else { return }
        do {
            let loaded = try ProjectStore.read(from: url)
            let next = try loaded.audioURL.map(Self.prepare)
            project = loaded.project; projectURL = url
            install(next, url: loaded.audioURL, name: loaded.audioName)
            resetEdits(); status = "已打开工程"
        } catch { status = "打开失败：" + error.localizedDescription }
    }
    func saveProject() { _ = persist() }
    private func persist() -> Bool {
        guard !isDrafting else { status = "请先写入或取消草稿"; return false }
        stop()
        let destination: URL
        if let url = projectURL { destination = url }
        else {
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.studioProject]
            panel.nameFieldStringValue = Self.suggestion(project.title) + ".tbstudio"
            guard panel.runModal() == .OK, let url = panel.url else { return false }
            destination = url
        }
        do {
            try ProjectStore.write(project, audioURL: audioURL, audioName: audioName, to: destination)
            let stored = try ProjectStore.read(from: destination)
            projectURL = destination; audioURL = stored.audioURL; isDemo = false
            if isAnalyzing { analyzeAudio() }
            savedProject = project; audioChanged = false; updateFlags(); status = "工程已保存"
            return true
        } catch { status = "保存失败：" + error.localizedDescription; return false }
    }
    private static func suggestion(_ value: String) -> String {
        let s = value.components(separatedBy: CharacterSet(charactersIn: "/:")).joined(separator: "-")
        return s.isEmpty ? "Untitled" : String(s.prefix(80))
    }
    func permitDiscard() -> Bool {
        if isDrafting {
            let alert = NSAlert()
            alert.messageText = "草稿尚未写入谱面"
            alert.informativeText = "继续编辑可以试听或写入草稿。"
            alert.addButton(withTitle: "继续编辑"); alert.addButton(withTitle: "丢弃草稿")
            guard alert.runModal() == .alertSecondButtonReturn else { return false }
            discardPhrase()
        }
        guard dirty else { return true }
        let alert = NSAlert()
        alert.messageText = "保存工程更改？"; alert.informativeText = projectName
        for label in ["保存", "取消", "不保存"] { alert.addButton(withTitle: label) }
        switch alert.runModal() {
        case .alertFirstButtonReturn: return persist()
        case .alertThirdButtonReturn: return true
        default: return false
        }
    }
    func exportPEZ() {
        guard !isDrafting else { status = "请先写入或取消草稿"; return }
        stop()
        guard let audioURL else { status = "请先导入音乐"; return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "pez") ?? .data]
        panel.nameFieldStringValue = Self.suggestion(project.title) + ".pez"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try PEZExporter.export(project: project, audioURL: audioURL, destination: url)
            status = "已导出 " + url.lastPathComponent
        } catch { status = "导出失败：" + error.localizedDescription }
    }

    func togglePlayback() { if isPlaying { stop() } else { play(record: false) } }
    func toggleRecording() {
        guard !isDrafting else { status = "请先写入或取消草稿"; return }
        if isRecording { stop() }
        else { if isPlaying { stop() }; play(record: true) }
    }

    func setLoop(from first: Double, to last: Double) {
        guard canEdit, hasAudio, first.isFinite, last.isFinite else { return }
        let start = max(0, min(first, last)), end = min(duration, max(first, last))
        guard end - start >= 0.2 - songTimeTolerance else { status = "循环区域至少需要 0.2 秒"; return }
        loopRange = start..<end
        seek(start)
    }

    func toggleLoop() {
        guard canEdit, hasAudio else { return }
        if loopRange != nil { loopRange = nil; refreshMonitor(); return }
        let grid = project.grid
        let index = grid.index(at: min(currentTime, max(0, duration - 0.2)))
        let bar = (BeatGrid.barNumber(index) - 1) * 4
        setLoop(from: max(0, grid.time(bar)), to: grid.time(bar + 16))
    }

    private func refreshMonitor(from start: Double? = nil) {
        guard isPlaying, !isRecording, monitorEnabled, let player else { monitor.reset(); return }
        do { try monitor.prepare() }
        catch { monitorEnabled = false; status = "音符提示音不可用"; return }
        let limit = loopRange?.upperBound ?? duration
        let now = player.deviceCurrentTime
        let position = start ?? (songStart + max(0, now - deviceStart))
        monitor.reset(notes: playbackNotes(in: min(position, limit)..<limit))
        monitor.schedule(now: now, songStart: songStart, deviceStart: deviceStart)
    }

    private func play(record: Bool) {
        guard let player else { status = "请先导入音乐"; return }
        if currentTime >= duration { currentTime = 0 }
        if let loopRange, !loopRange.contains(currentTime) { currentTime = loopRange.lowerBound }
        timing = nil
        lastSampled.removeAll(keepingCapacity: true)
        if monitorEnabled && !record {
            do { try monitor.prepare() } catch { monitorEnabled = false }
        }
        player.currentTime = currentTime
        let uptime = ProcessInfo.processInfo.systemUptime
        let device = player.deviceCurrentTime
        let preroll = 0.08
        guard player.play(atTime: device + preroll) else { status = "播放失败"; return }
        deviceStart = device + preroll; songStart = currentTime; uptimeStart = uptime + preroll
        isPlaying = true; isRecording = record
        takeStart = record ? project : nil; updateFlags()
        status = record ? "录制中" : "播放中"
        refreshMonitor()
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        self.timer = timer; RunLoop.main.add(timer, forMode: .common)
    }

    private func tick() {
        guard isPlaying, let player else { return }
        let device = player.deviceCurrentTime
        let time = songStart + max(0, device - deviceStart)
        if let loopRange, time >= loopRange.upperBound - songTimeTolerance {
            finishRegion(loopRange, player: player)
        } else if time >= duration { stop(atEnd: true) }
        else {
            currentTime = time
            monitor.schedule(now: device, songStart: songStart, deviceStart: deviceStart)
        }
    }

    private func finishRegion(_ range: Range<Double>, player: AVAudioPlayer) {
        if isRecording {
            stop(); currentTime = range.lowerBound
            status = "选区录制完成，可按空格循环试听"
            return
        }
        timing = nil
        lastSampled.removeAll(keepingCapacity: true)
        let deviceNow = player.deviceCurrentTime
        let overflow = max(0, songStart + (deviceNow - deviceStart) - range.upperBound)
        let period = range.upperBound - range.lowerBound
        let remainder = overflow.truncatingRemainder(dividingBy: period)
        // Exact laps can round down to almost a full extra lap.
        let atEdge = min(remainder, period - remainder) <= songTimeTolerance
        let target = range.lowerBound + (atEdge ? 0 : remainder)
        player.currentTime = target
        if !player.isPlaying && !player.play() { stop(); status = "无法继续循环播放"; return }
        currentTime = target; songStart = target
        deviceStart = deviceNow; uptimeStart = ProcessInfo.processInfo.systemUptime
        refreshMonitor(from: range.lowerBound)
    }
    func stop(atEnd: Bool = false) {
        cancelTouches()
        guard isPlaying else { return }
        if let player {
            let limit = loopRange?.upperBound ?? duration
            currentTime = atEnd ? limit : min(limit, songStart + max(0, player.deviceCurrentTime - deviceStart))
            player.pause()
        }
        timer?.invalidate(); timer = nil
        monitor.reset()
        let recorded = isRecording
        isRecording = false; isPlaying = false
        if let before = takeStart, before != project {
            remember(before)
            clearLatencySamples()
        }
        takeStart = nil; updateFlags()
        status = recorded ? "录制结束" : (atEnd ? "播放结束" : "已暂停")
    }
    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor [weak self] in
            guard let self, self.player === player, self.isPlaying,
                  !player.isPlaying, player.deviceCurrentTime >= self.deviceStart else { return }
            if flag, let loopRange = self.loopRange { self.finishRegion(loopRange, player: player); return }
            self.stop(atEnd: flag)
            if !flag { self.status = "音频播放中断" }
        }
    }
    func seek(_ time: Double) {
        guard time.isFinite, !isRecording else { return }
        let resume = isPlaying
        if resume { stop() }
        var target = min(hasAudio ? duration : ChartProject.maximumTime, max(0, time))
        if let range = loopRange, !range.contains(target) {
            if isDrafting { target = range.lowerBound } else { loopRange = nil }
        }
        timing = nil; currentTime = target
        player?.currentTime = currentTime
        if resume && currentTime < duration { play(record: false) }
    }
    func cancelTouch(_ id: Int) { recorder.cancel(id: id); activeTouches[id] = nil }
    func cancelTouches() { recorder.cancelAll(); activeTouches.removeAll() }
    private func songTime(_ uptime: Double) -> Double? {
        guard isRecording, uptime.isFinite, uptime >= uptimeStart else { return nil }
        // Classify the raw gesture before clipping its compensated time to the take.
        return min(ChartProject.maximumTime, songStart + (uptime - uptimeStart))
    }
    private func nearestHit(at time: Double, lane: Int) -> ChartNote? {
        guard time.isFinite else { return nil }
        var cursor = playbackNotes(in: (time - 0.18).nextDown..<(time + 0.18).nextUp)
        var best = 0.18, first = Int.max
        var nearest: ChartNote?
        while let offset = cursor.offset, let note = cursor.next() {
            let error = time - note.start
            guard abs(error) < 0.18, min(7, Int(note.x * 8)) == lane,
                  loopRange?.contains(note.start) != false else { continue }
            // Unlike pointer hits, equal timing errors prefer the first source note.
            if abs(error) < abs(best) || (abs(error) == abs(best) && offset < first) {
                best = error; first = offset; nearest = note
            }
        }
        return nearest
    }

    func timingError(at time: Double, lane: Int) -> Double? {
        let adjusted = time - recordingLatency
        return nearestHit(at: adjusted, lane: lane).map { adjusted - $0.start }
    }

    func measureHit(at time: Double, lane: Int) {
        guard let note = nearestHit(at: time - recordingLatency, lane: lane) else { timing = nil; return }
        let raw = time - note.start
        timing = (time, raw - recordingLatency)
        guard lastSampled[lane] != note.id else { return }
        lastSampled[lane] = note.id
        if latencySamples.count >= 32 { latencySamples.removeFirst() }
        latencySamples.append(raw * 1_000)
    }

    func touchBegan(_ id: Int, _ point: CGPoint, _ uptime: Double) {
        guard (0...1).contains(point.x), (0...1).contains(point.y) else { return }
        activeTouches[id] = point
        if isPlaying && !isRecording && uptime >= uptimeStart {
            let time = songStart + (uptime - uptimeStart)
            let lane = min(7, Int(point.x * 8))
            measureHit(at: time, lane: lane)
        }
        guard let t = songTime(uptime), t < (loopRange?.upperBound ?? duration) else { return }
        recorder.begin(id: id, x: point.x, y: point.y, time: t)
    }
    func touchMoved(_ id: Int, _ point: CGPoint, _ uptime: Double) {
        guard activeTouches[id] != nil, (0...1).contains(point.x), (0...1).contains(point.y) else { return }
        activeTouches[id] = point
        guard let t = songTime(uptime) else { return }
        recorder.move(id: id, x: point.x, y: point.y, time: t)
    }
    func touchEnded(_ id: Int, _ point: CGPoint, _ uptime: Double) {
        activeTouches[id] = nil
        guard let t = songTime(uptime),
              let note = recorder.end(id: id, x: point.x, y: point.y, time: t) else { return }
        let range = songStart..<(loopRange?.upperBound ?? duration)
        guard let recorded = project.grid.recording(note, latency: recordingLatency,
                                                    subdivision: subdivision, in: range) else { return }
        chart.append(recorded)
        chartChanged()
        selected = recorded.id; dirty = true
    }
}

private final class DemoTrack: Sendable {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(StudioBrand.name)-\(UUID().uuidString).wav")

    init() throws {
        do { try StudioDemo.writeAudio(to: url) }
        catch { try? FileManager.default.removeItem(at: url); throw error }
    }

    deinit { try? FileManager.default.removeItem(at: url) }
}

extension UTType {
    static let studioProject = UTType(exportedAs: "dev.ritel.touchbridge.project", conformingTo: .package)
}
