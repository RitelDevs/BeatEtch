import StudioCore
import XCTest
@testable import StudioApp

final class IntegratedTimelineTests: XCTestCase {
    @MainActor func testPEZReconstructsTheAuditionedTimelineIncludingPickups() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let audio = folder.appendingPathComponent("demo.wav")
        try StudioDemo.writeAudio(to: audio)
        let studio = Studio()
        studio.setDeviceLatencyMS(95)
        for (offset, bpm) in [(125, 128.0), (-210, 137.25), (1_125, 120.0), (800, 1.0)] {
            studio.updateMetadata { project in
                project = StudioDemo.project
                project.firstBeatMS = offset
                project.bpm = bpm
                project.notes.append(ChartNote(kind: .hold, start: 0.15, duration: 1.333, x: 0.2))
            }
            let archive = folder.appendingPathComponent("demo.pez")
            try PEZExporter.export(project: studio.project, audioURL: audio, destination: archive)
            let unzip = Process()
            unzip.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
            unzip.arguments = ["-oq", archive.path, "chart.json", "-d", folder.path]
            try unzip.run()
            unzip.waitUntilExit()
            XCTAssertEqual(unzip.terminationStatus, 0)
            let data = try Data(contentsOf: folder.appendingPathComponent("chart.json"))
            let chart = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            let meta = try XCTUnwrap(chart["META"] as? [String: Any])
            let origin = try XCTUnwrap(meta["offset"] as? Int)
            let tempo = try XCTUnwrap((chart["BPMList"] as? [[String: Any]])?.first?["bpm"] as? Double)
            let line = try XCTUnwrap((chart["judgeLineList"] as? [[String: Any]])?.first)
            let exported = try XCTUnwrap(line["notes"] as? [[String: Any]])
            let playback = Array(IteratorSequence(studio.playbackNotes(in: 0..<30)))
            XCTAssertEqual(exported.count, playback.count)
            if offset <= 150 { XCTAssertEqual(origin, offset) }
            else { XCTAssertLessThanOrEqual(origin, 150) }
            for (note, expected) in zip(exported, playback) {
                func seconds(_ key: String) throws -> Double {
                    let triple = try XCTUnwrap(note[key] as? [Int])
                    XCTAssertGreaterThanOrEqual(triple[0], 0)
                    let beats = Double(triple[0]) + Double(triple[1]) / Double(triple[2])
                    return Double(origin) / 1000 + beats * 60 / tempo
                }
                XCTAssertEqual(try seconds("startTime"), expected.start, accuracy: 0.00027)
                XCTAssertEqual(try seconds("endTime"), expected.start + expected.duration, accuracy: 0.00027)
                XCTAssertEqual(try XCTUnwrap(note["positionX"] as? Double), (expected.x - 0.5) * 1350, accuracy: 1e-9)
            }
        }
    }

    private let plot = CGRect(x: 32, y: 20, width: 800, height: 100)

    @MainActor func testTripletAtBarLineAndPencilAcrossPage() async throws {
        let s = Studio()
        s.subdivision = 3
        s.setDeviceLatencyMS(80)
        s.updateMetadata { $0.firstBeatSeconds = 0.125; $0.bpm = 100 }
        let bar = s.project.grid.time(20)
        s.addNote(at: bar, x: 0.6)
        var cursor = s.playbackNotes(in: bar..<s.project.grid.time(24))
        XCTAssertEqual(cursor.next()?.start, bar)
        XCTAssertNil(cursor.next())
        let page = RollGeometry(plot: plot, bpm: 100, bars: 1, playhead: 0, duration: 8, firstBeat: 0.125)
        s.subdivision = 1
        s.addNote(at: 2.39, x: 0.5, on: page)
        let placed = try XCTUnwrap(s.selected.flatMap { s.note(id: $0) })
        XCTAssertEqual(placed.start, 2.525, accuracy: 1e-10)
        XCTAssertEqual(s.currentTime, placed.start)
        XCTAssertFalse(page.contains(placed))
        s.undo()
        XCTAssertNil(s.note(id: placed.id))
        s.redo()
        XCTAssertEqual(s.note(id: placed.id), placed)
    }

    func testLoopBoundariesAgreeAcrossPencilDragDraftAndPlayback() throws {
        let loop = 0.2..<1.2
        var project = ChartProject()
        project.firstBeatSeconds = 0.7
        let grid = project.grid
        let pen = ChartNote(kind: .tap, start: 0.205, x: 0.1875)
        let painted = grid.drawing(pen, subdivision: 4, duration: 4, loop: loop)
        let outside = ChartNote(kind: .tap, start: loop.lowerBound.nextDown, x: 0.25)
        let right = ChartNote(kind: .tap, start: loop.upperBound, x: 0.5)
        project.notes = [outside, painted, right]
        XCTAssertEqual(painted.start, loop.lowerBound)
        let page = RollGeometry(plot: plot, bpm: 120, bars: 1, playhead: 0, duration: 4, firstBeat: 0.7)
        let hit = try XCTUnwrap(page.hit(at: CGPoint(x: page.column(right.start), y: page.row(right.x)), notes: [right]))
        let moved = page.dragging(hit, by: CGSize(width: -400, height: 0), subdivision: 4, loop: loop)
        XCTAssertEqual(moved.start, painted.start)
        XCTAssertEqual(Array(IteratorSequence(IndexedChart(project).starting(in: loop))), [painted])
        let draft = RhythmDraft(project: project, onsets: [.init(time: pen.start, strength: 0.1)],
                                range: loop, subdivision: 4, shape: .alternate, density: .regular)
        XCTAssertEqual(draft.remaining, [outside, right])
        XCTAssertEqual(draft.notes.map(\.start), [painted.start])
        let tail = ChartNote(kind: .tap, start: 0.89, x: 0.25)
        XCTAssertEqual(BeatGrid(bpm: 100, firstBeat: 0.3).drawing(tail, subdivision: 1, duration: 0.9), tail)
    }

    @MainActor func testSpanningHoldResizesOnOffsetLastPage() async throws {
        let s = Studio()
        let held = ChartNote(kind: .hold, start: 0.5, duration: 62.5, x: 0.9)
        let taps = (0..<600).map { ChartNote(kind: .tap, start: Double($0) / 12, x: 0.1) }
        s.updateMetadata { $0.notes = [held] + taps; $0.bpm = 135; $0.firstBeatSeconds = -0.125 }
        let last = RollGeometry(plot: plot, bpm: 135, bars: 4, playhead: 64, duration: 64, firstBeat: -0.125)
        XCTAssertEqual(last.window.upperBound, 64)
        XCTAssertNotEqual(last, RollGeometry(plot: plot, bpm: 135, bars: 4, playhead: 64, duration: 64))
        XCTAssertEqual(s.notes(in: last.window), [held])
        XCTAssertTrue(Array(IteratorSequence(s.playbackNotes(in: last.origin..<64))).isEmpty)
        let tail = try XCTUnwrap(s.hit(at: CGPoint(x: last.column(63), y: last.row(held.x)), on: last))
        XCTAssertTrue(tail.isTail)
        let resized = last.dragging(tail, by: CGSize(width: -90, height: 0), subdivision: 3)
        s.updateNote(resized)
        XCTAssertEqual(resized.start, held.start)
        XCTAssertEqual(s.lastNoteEnd, -0.125 + 421 * (60.0 / 135 / 3), accuracy: 1e-10)
        XCTAssertEqual(s.notes(in: 63...64), [])
        s.undo(); XCTAssertEqual(s.notes(in: 63...64), [held])
        s.redo(); XCTAssertEqual(s.note(id: held.id), resized)
    }
}
