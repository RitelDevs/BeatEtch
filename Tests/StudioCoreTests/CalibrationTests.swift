import Foundation
import XCTest
@testable import StudioCore

final class CalibrationTests: XCTestCase {
    func testInputOnlyCorrectionAndRangeEdges() throws {
        let grid = BeatGrid(bpm: 120, firstBeat: 0.05)
        let raw = ChartNote(kind: .hold, start: 2.25, duration: 0.4, x: 0.4)
        let take = try XCTUnwrap(grid.recording(raw, latency: 0.075, subdivision: 4, in: 2..<4))
        XCTAssertEqual(take.id, raw.id)
        XCTAssertEqual(take.start, 2.175, accuracy: 1e-10)
        XCTAssertEqual(take.duration, 0.375, accuracy: 1e-10)
        XCTAssertEqual(grid.quantized(raw, subdivision: 4).start, 2.3, accuracy: 1e-10)
        XCTAssertEqual(grid.quantized(raw, subdivision: 0), raw)
        let left = try XCTUnwrap(grid.recording(raw, latency: 0.35, subdivision: 0, in: 2..<4))
        XCTAssertEqual(left.start, 2)
        XCTAssertEqual(left.duration, 0.30, accuracy: 1e-10)
        XCTAssertNil(grid.recording(raw, latency: 0.7, subdivision: 4, in: 2..<4))
        let right = try XCTUnwrap(grid.recording(raw, latency: -0.1, subdivision: 0, in: 2..<2.7))
        XCTAssertEqual(right.start + right.duration, 2.7, accuracy: 1e-10)
        let tap = ChartNote(kind: .tap, start: 3.9375, x: 0.3)
        XCTAssertNil(grid.recording(tap, latency: -0.0625, subdivision: 4, in: 2..<4))
        XCTAssertNil(grid.recording(tap, latency: .nan, subdivision: 4, in: 2..<4))
        let fallback = try XCTUnwrap(BeatGrid(bpm: 120).recording(tap, latency: -0.02, subdivision: 4, in: 2..<4))
        XCTAssertEqual(fallback.start, 3.9575, accuracy: 1e-10)
    }

    func testTranslatedClockPreservesHalfOpenEdges() throws {
        func tap(_ delta: Double, latency: Double) -> Double? {
            let raw = 2 + ((100.08 + delta) - 100.08)
            return BeatGrid(bpm: 120).recording(.init(kind: .tap, start: raw, x: 0.5), latency: latency,
                                               subdivision: 0, in: 2..<4)?.start
        }
        XCTAssertEqual(tap(0.08, latency: 0.08), 2)
        XCTAssertNil(tap(0.079999, latency: 0.08))
        XCTAssertNotNil(tap(1.919999, latency: -0.08))
        XCTAssertNil(tap(1.92, latency: -0.08))
        var recorder = GestureRecorder()
        for delta in [0.319999, 0.32] {
            recorder.begin(id: 1, x: 0.5, y: 0.5, time: 2)
            let end = 2 + ((100.08 + delta) - 100.08)
            let note = recorder.end(id: 1, x: 0.5, y: 0.5, time: end)
            XCTAssertEqual(note?.kind, delta < 0.32 ? .tap : .hold)
        }
    }

    func testSignedGridLabelsDraftAndDrag() throws {
        var project = ChartProject()
        project.firstBeatSeconds = 0.125
        let intro = project.grid.index(at: 0)
        XCTAssertEqual(intro, -1)
        XCTAssertEqual(BeatGrid.barNumber(intro), 0)
        XCTAssertEqual(BeatGrid.beatNumber(intro), 4)
        XCTAssertEqual(project.grid.index(at: 0.125), 0)
        XCTAssertEqual(project.grid.snapped(0.0625, subdivision: 4), 0.125)
        project.firstBeatSeconds = -0.125
        let hits = [AudioAnalysis.Onset(time: 1.08, strength: 1)]
        let notes = RhythmDraft(project: project, onsets: hits, range: 0..<2, subdivision: 1, shape: .wave, density: .regular).notes
        XCTAssertEqual(notes.first?.start, 0.875)
        let page = RollGeometry(plot: CGRect(x: 0, y: 0, width: 400, height: 80), bpm: 120, bars: 1,
                                playhead: 0, duration: 4, firstBeat: project.firstBeatSeconds)
        let hold = ChartNote(kind: .hold, start: 0.4, duration: 0.6, x: 0.5)
        let head = try XCTUnwrap(page.hit(at: CGPoint(x: 80, y: 40), notes: [hold]))
        let move = page.dragging(head, by: CGSize(width: 136, height: 0), subdivision: 1)
        XCTAssertEqual(move.start, 0.875); XCTAssertEqual(move.duration, 0.6)
        let tail = try XCTUnwrap(page.hit(at: CGPoint(x: 200, y: 40), notes: [hold]))
        let resize = page.dragging(tail, by: CGSize(width: -190, height: 0), subdivision: 1)
        XCTAssertEqual(resize.start, hold.start); XCTAssertEqual(resize.start + resize.duration, 0.875)
    }

    func testGridSidecarKeepsV1ManifestStable() throws {
        let fm = FileManager.default
        let url = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".tbstudio")
        defer { try? fm.removeItem(at: url) }
        var p = ChartProject()
        p.notes = [.init(kind: .tap, start: 1.15, x: 0.2)]
        func save() throws { try ProjectStore.write(p, audioURL: nil, audioName: nil, to: url) }
        try save()
        let manifest = url.appendingPathComponent("project.json"), grid = url.appendingPathComponent("beatetch-grid.json")
        let original = try Data(contentsOf: manifest)
        for value in [-0.075, 1.2395, 0] {
            p.firstBeatSeconds = value; try save()
            XCTAssertEqual(try Data(contentsOf: manifest), original)
            XCTAssertEqual(try ProjectStore.read(from: url).project, p)
            XCTAssertEqual(fm.fileExists(atPath: grid.path), value != 0)
        }
        for value in [Double.infinity, .nan, -86401, 86401] {
            p.firstBeatSeconds = value; XCTAssertThrowsError(try save())
            XCTAssertEqual(try ProjectStore.read(from: url).project.firstBeatSeconds, 0)
        }
        try fm.createSymbolicLink(at: grid, withDestinationURL: manifest)
        XCTAssertThrowsError(try ProjectStore.read(from: url))
        try fm.removeItem(at: grid)
        try Data(#"{"firstBeatSeconds":1e8}"#.utf8).write(to: grid)
        XCTAssertThrowsError(try ProjectStore.read(from: url))
    }
}
