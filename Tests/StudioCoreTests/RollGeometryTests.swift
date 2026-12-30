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

    @Test func adjacentPagesShareTheirExactBoundaryAtSongEnd() {
        let last = RollGeometry(plot: plot, bpm: 135, bars: 4, playhead: 64, duration: 64)
        let next = RollGeometry(plot: plot, bpm: 135, bars: 4, playhead: 64, duration: 72)
        #expect(last.origin == 8 * last.span)
        #expect(last.window.upperBound == next.origin && next.origin == 64)
        #expect(last.column(64) == plot.maxX)
        #expect(last.time(at: plot.maxX) == 64)
        #expect(last.contains(ChartNote(kind: .tap, start: 63, x: 0)))
    }

    @Test func clippedHoldsExposeOnlyRealEndpoints() throws {
        let page = RollGeometry(plot: plot, bpm: 120, bars: 2, playhead: 6, duration: 20)
        let across = ChartNote(kind: .hold, start: 1, duration: 12, x: 0.5)
        let segment = try #require(page.segment(of: across))
        #expect(segment.head == nil && segment.tail == nil)
        for column in [plot.minX, plot.midX, plot.maxX] {
            let point = CGPoint(x: column, y: plot.midY)
            let hit = try #require(page.hit(at: point, notes: [across]))
            #expect(!hit.isTail)
            let moved = page.dragging(hit, by: CGSize(width: 100, height: 0), subdivision: 4)
            #expect(moved.start == 1.5 && moved.duration == 12)
        }

        let entering = ChartNote(kind: .hold, start: 1, duration: 3, x: 0.5)
        let leaving = ChartNote(kind: .hold, start: 8, duration: 3, x: 0.5)
        let left = try #require(page.segment(of: entering))
        let right = try #require(page.segment(of: leaving))
        #expect(left.head == nil && left.tail == plot.minX)
        #expect(right.head == plot.maxX && right.tail == nil)
        #expect(page.hit(at: CGPoint(x: plot.minX, y: plot.midY), notes: [entering])?.isTail == true)
        #expect(page.hit(at: CGPoint(x: plot.maxX, y: plot.midY), notes: [leaving])?.isTail == false)
        #expect(page.segment(of: ChartNote(kind: .tap, start: 4.nextDown, x: 0.5)) == nil)
        #expect(page.segment(of: ChartNote(kind: .tap, start: 8.nextUp, x: 0.5)) == nil)
    }

    @Test func narrowHitWindowIncludesCrossingHoldsAndNotesPastAudio() throws {
        let page = RollGeometry(plot: plot, bpm: 120, bars: 0, playhead: 0, duration: 5, lastNoteEnd: 20)
        let hold = ChartNote(kind: .hold, start: 1, duration: 16, x: 0.25)
        let tap = ChartNote(kind: .tap, start: 20, x: 0)
        for point in [CGPoint(x: page.column(12), y: page.row(0.25)), CGPoint(x: page.column(17), y: page.row(0.25)),
                      CGPoint(x: plot.maxX - 10, y: plot.maxY), CGPoint(x: plot.maxX + 10, y: plot.maxY)] {
            let window = page.hitWindow(at: point)
            #expect(window.upperBound - window.lowerBound < 0.51)
            #expect(window.lowerBound >= page.origin && window.upperBound <= page.window.upperBound)
            let reference = try #require(page.hit(at: point, notes: [hold, tap]))
            let hit = try #require(page.hit(at: point, querying: { bounds in
                [hold, tap].filter { $0.start <= bounds.upperBound && $0.start + $0.duration >= bounds.lowerBound }
            }))
            #expect(hit.note == reference.note && hit.isTail == reference.isTail)
        }
    }

    @Test func pickupUsesPreviousBarAndIncludesPartialBeats() {
        let page = RollGeometry(plot: plot, bpm: 120, bars: 1, playhead: 0, duration: 8, firstBeatMS: 625)
        let lines = page.gridLines(subdivision: 4)
        #expect(page.origin == 0 && page.window.upperBound == 2)
        #expect(lines.map(\.time) == (0...16).map { Double($0) / 8 })
        #expect(lines.first?.isSubdivision == true)
        #expect(lines.compactMap(\.label) == ["0.4", "1.1", "1.2", "1.3"])
        #expect(lines.filter(\.isMajor).map(\.time) == [0.625])
        let earlier = RollGeometry(plot: plot, bpm: 120, bars: 1, playhead: 0, duration: 8, firstBeatMS: -125)
        #expect(page != earlier)
        #expect(earlier.gridLines(subdivision: 0).compactMap(\.label) == ["1.2", "1.3", "1.4", "2.1"])
    }

    @Test func denseRulerAlignsToFirstBeatWithoutWalkingEveryBeat() {
        let page = RollGeometry(plot: plot, bpm: 1_000, bars: 0, playhead: 0, duration: 86_400, firstBeatMS: 375)
        let lines = page.gridLines(subdivision: 16)
        #expect(lines.count < 80)
        #expect(lines.first?.time == 0.375 && lines.first?.label == "1.1")
        #expect(lines.allSatisfy { $0.isMajor && !$0.isSubdivision && page.window.contains($0.time) })
    }

    @Test func bodyAndTailSnapToShiftedGridBeforeFirstBeat() throws {
        let page = RollGeometry(plot: plot, bpm: 120, bars: 1, playhead: 0, duration: 8, firstBeatMS: 875)
        let note = ChartNote(kind: .hold, start: 0.16, duration: 0.965, x: 0.5)
        let body = try #require(page.hit(at: CGPoint(x: page.column(0.5), y: plot.midY), notes: [note]))
        let moved = page.dragging(body, by: CGSize(width: 80, height: 0), subdivision: 2)
        #expect(moved.start == 0.375 && moved.duration == note.duration)
        let tail = try #require(page.hit(at: CGPoint(x: page.column(1.125), y: plot.midY), notes: [note]))
        let shorter = page.dragging(tail, by: CGSize(width: -500, height: 16), subdivision: 2)
        #expect(shorter.start == note.start && shorter.x == note.x)
        #expect(shorter.start + shorter.duration == 0.375)
        let free = page.dragging(tail, by: CGSize(width: -500, height: 16), subdivision: 0)
        #expect(abs(free.duration - 0.001) < 1e-9)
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
