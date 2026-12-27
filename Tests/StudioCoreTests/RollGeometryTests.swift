import CoreGraphics
import Foundation
import Testing
import StudioCore

struct RollGeometryTests {
    let plot = CGRect(x: 30, y: 30, width: 800, height: 100)

    @Test func lastBeatAndCoordinatesRemainReachable() {
        let page = RollGeometry(plot: plot, bpm: 120, bars: 2, playhead: 8, duration: 8)
        #expect(page.origin == 4)
        #expect(page.span == 4)
        #expect(page.time(at: page.column(6.5)) == 6.5)
        #expect(page.position(at: page.row(0.25)) == 0.25)
        #expect(page.time(at: 1000) == 8)
        #expect(page.position(at: 0) == 1)
        let full = RollGeometry(plot: plot, bpm: 120, bars: 0, playhead: 6, duration: 8, lastNoteEnd: 12)
        #expect(full.origin == 0 && full.span == 12)
    }

    @Test func exactPageEdgesSurviveNonBinaryBeatLengths() {
        // At 135 BPM, 64.nextDown / span rounds to 9, past the last playable page.
        let last = RollGeometry(plot: plot, bpm: 135, bars: 4, playhead: 64, duration: 64)
        #expect(last.origin == 8 * last.span)
        #expect(last.contains(ChartNote(kind: .tap, start: 63, x: 0)))
        #expect(last.contains(ChartNote(kind: .tap, start: 64, x: 0)))
        let next = RollGeometry(plot: plot, bpm: 135, bars: 4, playhead: 64, duration: 72)
        #expect(next.origin == 64)
    }

    @Test func draggingHoldBodyPreservesGrabOffsetAndLength() throws {
        let page = RollGeometry(plot: plot, bpm: 120, bars: 2, playhead: 4.2, duration: 8)
        let note = ChartNote(kind: .hold, start: 3.9, duration: 1.2, x: 0.3)
        let hit = try #require(page.hit(at: CGPoint(x: 120, y: 101), notes: [note]))
        #expect(!hit.isTail)
        let moved = page.dragging(hit, by: CGSize(width: 60, height: -20), subdivision: 4)
        #expect(moved.id == note.id && moved.duration == note.duration)
        #expect(moved.start == 4.25 && moved.x == 0.5)
        let vertical = page.dragging(hit, by: CGSize(width: 0, height: 120), subdivision: 4)
        #expect(vertical.start == 3.9 && vertical.x == 0)
        let edge = page.dragging(hit, by: CGSize(width: 800, height: 0), subdivision: 0)
        #expect(edge.start + edge.duration == 8)
    }

    @Test func resizingTailKeepsHeadAndNeverCollapsesHold() throws {
        let page = RollGeometry(plot: plot, bpm: 120, bars: 2, playhead: 0, duration: 3.5)
        let note = ChartNote(kind: .hold, start: 1, duration: 1, x: 0.5)
        let tail = try #require(page.hit(at: CGPoint(x: 433, y: 80), notes: [note]))
        #expect(tail.isTail)
        #expect(page.hit(at: CGPoint(x: 433, y: 95), notes: [note]) == nil)
        let shorter = page.dragging(tail, by: CGSize(width: -300, height: 32), subdivision: 4)
        #expect(shorter.start == 1 && shorter.x == 0.5 && shorter.duration == 0.125)
        let longer = page.dragging(tail, by: CGSize(width: 600, height: 0), subdivision: 0)
        #expect(longer.duration == 2.5)
        let unaligned = ChartNote(kind: .hold, start: 1.04, duration: 0.96, x: 0.5)
        let handle = try #require(page.hit(at: CGPoint(x: 430, y: 80), notes: [unaligned]))
        let resized = page.dragging(handle, by: CGSize(width: -300, height: 0), subdivision: 4)
        #expect(resized.start == unaligned.start && resized.start + resized.duration == 1.125)
    }
}
