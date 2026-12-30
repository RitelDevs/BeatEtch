import XCTest
import StudioCore
@testable import StudioApp

final class CalibrationSessionTests: XCTestCase {
    @MainActor func testLatencyDoesNotMoveManualNotesOrFollowUndo() async throws {
        let s = Studio()
        s.setDeviceLatencyMS(80)
        XCTAssertFalse(s.dirty || s.canUndo)
        s.setFirstBeatMS(125)
        XCTAssertTrue(s.dirty)
        s.subdivision = 1; s.addNote(at: 1.425, x: 0.5)
        var n = try XCTUnwrap(s.project.notes.first)
        XCTAssertEqual(n.start, 1.625)
        n.start = 1.409; s.updateNote(n)
        s.updateMetadata { $0.firstBeatSeconds = -0.3 }
        XCTAssertEqual(s.project.notes.first, n)
        s.setDeviceLatencyMS(-90); s.setDeviceLatencyMS(501)
        s.undo(); XCTAssertEqual(s.project.firstBeatSeconds, 0.125)
        XCTAssertEqual(s.project.notes.first, n)
        s.undo(); s.undo(); s.undo()
        XCTAssertFalse(s.dirty)
        XCTAssertEqual(s.deviceLatencyMS, -90)
        XCTAssertEqual(Studio().deviceLatencyMS, 0)
    }

    @MainActor func testCalibrationUsesDistinctHeadsAndNeverCompensatesTwice() async {
        let studio = Studio()
        studio.updateMetadata { chart in
            chart.notes = (1...5).map { ChartNote(kind: .tap, start: Double($0), x: 0.2) }
        }
        let original = studio.project
        studio.setDeviceLatencyMS(40)
        studio.measureHit(at: 1.06, lane: 2)
        studio.measureHit(at: 1.06, lane: 1)
        studio.measureHit(at: 1.09, lane: 1)
        studio.measureHit(at: 2.09, lane: 1)
        studio.measureHit(at: 3.07, lane: 1)
        XCTAssertNil(studio.suggestedLatencyMS)
        studio.measureHit(at: 4.08, lane: 1)
        XCTAssertEqual(studio.suggestedLatencyMS, 75)
        studio.setDeviceLatencyMS(75)
        studio.measureHit(at: 5.075, lane: 1)
        XCTAssertEqual(studio.timing?.error ?? 1, 0, accuracy: 1e-9)
        XCTAssertEqual(studio.suggestedLatencyMS, 75)
        XCTAssertEqual(studio.project, original)
        studio.clearLatencySamples()
        XCTAssertTrue(studio.latencySamples.isEmpty)
        XCTAssertEqual(studio.deviceLatencyMS, 75)
    }
}
