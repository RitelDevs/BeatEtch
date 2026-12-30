import Foundation
import StudioCore
import Testing

struct TimingTests {
    @Test func changingGridKeepsAbsoluteSongTimes() throws {
        var chart = StudioDemo.project
        let original = chart.notes
        chart.bpm = 120
        chart.firstBeatMS = 1_125
        let grid = chart.grid
        #expect(grid == BeatGrid(bpm: 120, firstBeatMS: 1_125))
        #expect(grid.origin == 1.125 && grid.beat == 0.5)
        #expect(grid.beatIndex(at: 0) == -2.25)
        #expect(grid.time(at: -1.5) == 0.375)
        #expect(grid.snapped(0.25, subdivision: 2) == 0.375)
        #expect(grid.snapped(0.249_999, subdivision: 2) == 0.125)
        #expect(grid.snapped(0.25, subdivision: 0) == 0.25)
        chart.firstBeatMS = -125
        #expect(chart.grid.beatIndex(at: 0) == 0.25)
        #expect(chart.grid.time(at: 1) == 0.375)
        #expect(chart.notes == original)
    }

    @Test func pickupHoldsSnapBothEndsAndClipAtSongBoundaries() throws {
        let pickup = ChartNote(kind: .hold, start: 0.35, duration: 0.43, x: 0.4)
        let snapped = quantize(pickup, bpm: 120, subdivision: 2, firstBeatMS: 1_125)
        #expect(snapped.id == pickup.id && snapped.x == pickup.x)
        #expect(snapped.start == 0.375 && snapped.duration == 0.5)
        #expect(quantize(pickup, bpm: 120, subdivision: 0, firstBeatMS: 1_125) == pickup)
        let early = ChartNote(kind: .hold, start: 0.01, duration: 0.02, x: 0.2)
        let head = quantize(early, bpm: 120, subdivision: 1, firstBeatMS: -100)
        #expect(head.start == 0 && head.duration == 0.4)
        let limit = ChartProject.maximumTime
        let late = ChartNote(kind: .hold, start: limit - 0.04, duration: 0.02, x: 0.8)
        let tail = quantize(late, bpm: 120, subdivision: 1, firstBeatMS: 100)
        #expect(abs(tail.start - (limit - 0.4)) < 1e-9)
        #expect(tail.start + tail.duration == limit)
        var chart = ChartProject()
        chart.notes = [snapped, head, tail]
        try chart.validate()
    }

    @Test func recordingClipsHoldsAndKeepsHeadsInsideTheLoop() {
        let loop = 0.4..<1.125
        let pickup = ChartNote(kind: .hold, start: 0.42, duration: 0.46, x: 0.2)
        let left = recordedNote(pickup, bpm: 120, subdivision: 2, firstBeatMS: 1_125, in: loop)
        #expect(left.start == loop.lowerBound && left.start + left.duration == 0.875)
        let end = ChartNote(kind: .hold, start: 1.1, duration: 0.33, x: 0.3)
        let right = recordedNote(end, bpm: 120, subdivision: 2, firstBeatMS: -125, in: loop)
        #expect(right.start == end.start && right.start + right.duration == loop.upperBound)
        #expect(recordedNote(pickup, bpm: 120, subdivision: 0, firstBeatMS: -125, in: loop) == pickup)
        let tap = ChartNote(kind: .tap, start: 0.19, x: 0.5)
        #expect(recordedNote(tap, bpm: 120, subdivision: 1, firstBeatMS: 1_200, in: 0..<0.2) == tap)
        let limit = ChartProject.maximumTime
        let late = ChartNote(kind: .hold, start: limit - 0.04, duration: 0.02, x: 0.5)
        let last = recordedNote(late, bpm: 120, subdivision: 1, firstBeatMS: 100, in: 0..<limit)
        #expect(last.start == late.start && last.start + last.duration == limit)
    }

    @Test func draftUsesThePickupGridAndHalfOpenRange() throws {
        var chart = ChartProject()
        chart.firstBeatMS = 1_200
        let crossing = ChartNote(kind: .hold, start: 0.1, duration: 0.6, x: 0.1)
        let outside = ChartNote(kind: .tap, start: 1.2, x: 0.9)
        chart.notes = [crossing, ChartNote(kind: .tap, start: 0.2, x: 0.5), outside]
        let hits = [0.22, 1.19].map { AudioAnalysis.Onset(time: $0, strength: 1) }
        let draft = RhythmDraft(project: chart, onsets: hits, range: 0.2..<1.2,
                                subdivision: 3, shape: .wave, density: .regular)
        #expect(draft.remaining == [crossing, outside])
        #expect(draft.notes.map(\.start) == [0.2])
        let hold = try #require(draft.notes.first)
        #expect(hold.kind == .hold && hold.start + hold.duration == 1.2)
        chart.firstBeatMS = -125
        let shifted = RhythmDraft(project: chart, onsets: hits, range: 0..<1.2,
                                  subdivision: 1, shape: .alternate, density: .dense)
        #expect(shifted.notes.map(\.start) == [0.375])
    }

    @Test func decimalHoldEndsStayWithinTheSelectionAfterRounding() throws {
        let range = 0.1..<30.7
        let note = ChartNote(kind: .hold, start: 1.234, duration: 31, x: 0.5)
        var chart = ChartProject()
        chart.firstBeatMS = 1_234
        chart.bpm = 120 / (range.upperBound - note.start)
        let draft = RhythmDraft(project: chart, onsets: [.init(time: note.start, strength: 1)],
                                range: range, subdivision: 1, shape: .wave, density: .regular)
        let hold = try #require(draft.notes.first)
        let snapped = recordedNote(note, bpm: 1, subdivision: 1, firstBeatMS: 1_234, in: range)
        let free = recordedNote(note, bpm: 1, subdivision: 0, firstBeatMS: 1_234, in: range)
        for result in [hold, snapped, free] {
            let end = result.start + result.duration
            #expect(end <= range.upperBound && range.upperBound - end < 1e-9)
        }
    }
}
