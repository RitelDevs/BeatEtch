import XCTest
import StudioCore
@testable import StudioApp

final class TimelineTests: XCTestCase {
    @MainActor
    func testOverlapsAcrossManyBlocksAndHalfOpenPlayback() async {
        let end = ChartNote(kind: .hold, start: 1, duration: 399, x: 0)
        let spanning = ChartNote(kind: .hold, start: 0, duration: 999, x: 1)
        let left = ChartNote(kind: .drag, start: 400, x: 0)
        let right = ChartNote(kind: .tap, start: 408, x: 0)
        let chord = ChartNote(kind: .flick, start: 400, x: 0.5)
        let before = ChartNote(kind: .hold, start: 0, duration: 400.0.nextDown, x: 0)
        let after = ChartNote(kind: .tap, start: 408.0.nextUp, x: 0)
        let gap = (0..<1000).map { ChartNote(kind: .tap, start: Double($0) / 4, x: 0.1) }
        let studio = Studio()
        studio.updateMetadata { $0.notes = [right, left, spanning] + gap + [before, end, chord, after] }
        XCTAssertEqual(studio.notes(in: 400...408), [right, left, spanning, end, chord])
        XCTAssertEqual(studio.notes(in: 400...400), [left, spanning, end, chord])
        XCTAssertEqual(studio.notes(in: 998...999), [spanning])
        XCTAssertEqual(studio.lastNoteEnd, 999)
        var cursor = studio.playbackNotes(in: 400..<408)
        XCTAssertEqual(cursor.next(), left)
        XCTAssertEqual(cursor.next(), chord)
        XCTAssertNil(cursor.next())
        var empty = studio.playbackNotes(in: 408..<408)
        XCTAssertNil(empty.next())
    }

    @MainActor
    func testEditsMoveAcrossBlocksAndUpdateHistoryAndExtents() async throws {
        let studio = Studio()
        studio.subdivision = 0
        let input = (0..<600).map { ChartNote(kind: .tap, start: Double(599 - $0), x: 0.5) }
        studio.updateMetadata { $0.notes = input }
        var held = input[400]
        held.kind = .hold
        held.duration = 1000
        studio.updateNote(held)
        XCTAssertEqual(studio.notes(in: 600...601), [held])
        XCTAssertEqual(studio.lastNoteEnd, 1199)
        held.start = 599; held.duration = 0; held.kind = .tap
        studio.updateNote(held)
        XCTAssertEqual(studio.notes(in: 599...600), [input[0], held])
        XCTAssertEqual(studio.lastNoteEnd, 599)
        var invalid = held
        invalid.x = .nan
        studio.updateNote(invalid)
        studio.updateMetadata { $0.notes.append(held) }
        XCTAssertEqual(studio.note(id: held.id), held)
        studio.selected = input[0].id
        studio.selectAdjacent(1)
        XCTAssertEqual(studio.selected, held.id)
        studio.selectAdjacent(1)
        XCTAssertEqual(studio.selected, input.last?.id)
        studio.selectAdjacent(-1)
        studio.deleteSelected()
        XCTAssertNil(studio.note(id: held.id))
        XCTAssertEqual(studio.notes(in: 599...600), [input[0]])
        studio.undo()
        XCTAssertEqual(studio.note(id: held.id), held)
        studio.redo()
        XCTAssertNil(studio.note(id: held.id))
        for i in 0..<300 { studio.addNote(at: Double(i % 3), x: 0) }
        let result = studio.project.notes
        try studio.project.validate()
        XCTAssertEqual(studio.notes(in: 0...2), result.filter { $0.start <= 2 })
        XCTAssertEqual(Array(IteratorSequence(studio.playbackNotes(in: 0..<600))), result.sorted { $0.start < $1.start })
        studio.updateMetadata { $0.notes.reverse() }
        XCTAssertEqual(studio.notes(in: 0...2), result.reversed().filter { $0.start <= 2 })
    }

    @MainActor
    func testOppositeTieRulesAndExactHitRadiusBeyondAudio() async throws {
        let studio = Studio()
        let later = ChartNote(kind: .tap, start: 5.03125, x: 0.5)
        let earlier = ChartNote(kind: .tap, start: 4.96875, x: 0.5)
        let held = ChartNote(kind: .hold, start: 0, duration: 8, x: 0)
        studio.updateMetadata { $0.notes = [later, earlier, held] }
        let plot = CGRect(x: 0, y: 0, width: 1600, height: 100)
        let page = RollGeometry(plot: plot, bpm: 120, bars: 0, playhead: 0, duration: 2, lastNoteEnd: studio.lastNoteEnd)
        XCTAssertEqual(studio.hit(at: CGPoint(x: 1000, y: 50), on: page)?.note, earlier)
        XCTAssertEqual(studio.hit(at: CGPoint(x: 1016.25, y: 50), on: page)?.note, later)
        XCTAssertNil(studio.hit(at: CGPoint(x: 1016.26, y: 50), on: page))
        XCTAssertEqual(studio.hit(at: CGPoint(x: 800, y: 100), on: page)?.isTail, false)
        XCTAssertEqual(studio.hit(at: CGPoint(x: 1593, y: 100), on: page)?.isTail, true)
        XCTAssertEqual(studio.timingError(at: 5, lane: 4), -0.03125)
        XCTAssertNil(studio.timingError(at: 5, lane: 3))
        XCTAssertNil(studio.timingError(at: 0.18, lane: 0))
    }
}
