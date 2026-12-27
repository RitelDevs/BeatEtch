import XCTest
import StudioCore
@testable import StudioApp

final class CalibrationSessionTests: XCTestCase {
    @MainActor func testLatencyDoesNotMoveManualNotesOrFollowUndo() async throws {
        let s = Studio()
        s.setRecordingLatency(0.08)
        XCTAssertFalse(s.dirty || s.canUndo)
        s.seek(0.125); s.markFirstBeat()
        XCTAssertTrue(s.dirty)
        s.subdivision = 1; s.addNote(at: 1.425, x: 0.5)
        var n = try XCTUnwrap(s.project.notes.first)
        XCTAssertEqual(n.start, 1.625)
        n.start = 1.409; s.updateNote(n)
        s.updateMetadata { $0.firstBeatSeconds = -0.3 }
        XCTAssertEqual(s.project.notes.first, n)
        s.setRecordingLatency(-0.09); s.setRecordingLatency(.infinity)
        s.undo(); XCTAssertEqual(s.project.firstBeatSeconds, 0.125)
        XCTAssertEqual(s.project.notes.first, n)
        s.undo(); s.undo(); s.undo()
        XCTAssertFalse(s.dirty)
        XCTAssertEqual(s.recordingLatency, -0.09)
        XCTAssertEqual(Studio().recordingLatency, 0)
    }
}
