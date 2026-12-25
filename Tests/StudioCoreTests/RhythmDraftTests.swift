import Foundation
import Testing
import StudioCore

struct RhythmDraftTests {
    @Test func onlyReplacesNoteHeadsInsideTheHalfOpenRange() throws {
        var project = ChartProject()
        let lead = ChartNote(kind: .hold, start: 0.5, duration: 1, x: 0.75)
        let tail = ChartNote(kind: .tap, start: 3, x: 0.5)
        project.notes = [lead, ChartNote(kind: .tap, start: 1, x: 0.1), tail]
        let hits = [0.99, 1.04, 1.26, 2.10, 2.99, 3.0].map { AudioAnalysis.Onset(time: $0, strength: 1) }
        let draft = RhythmDraft(project: project, onsets: hits, range: 1..<3,
                                subdivision: 4, shape: .alternate, density: .regular)
        #expect(draft.remaining == [lead, tail])
        #expect(draft.notes.map(\.start) == [1, 1.25, 2.125])
        #expect(draft.notes.allSatisfy { $0.start + $0.duration <= 3 })
        #expect(draft.notes[1].kind == .hold)
        project.notes = draft.remaining + draft.notes
        try project.validate()
    }

    @Test func favorsStrongAttacksAndSeparatesTimingFromLanePatterns() {
        let hits = [AudioAnalysis.Onset(time: 0.06, strength: 0.1), .init(time: 0.11, strength: 0.9),
                    .init(time: 0.26, strength: 0.75), .init(time: 0.52, strength: 0.4), .init(time: 0.75, strength: 0.8)]
        func make(_ shape: PhraseShape, _ density: PhraseDensity) -> [ChartNote] {
            RhythmDraft(project: ChartProject(), onsets: hits, range: 0..<1,
                        subdivision: 0, shape: shape, density: density).notes
        }
        let sparse = make(.alternate, .sparse), dense = make(.alternate, .dense), wave = make(.wave, .dense)
        #expect(sparse.map(\.start) == [0.11, 0.75])
        #expect(dense.count > sparse.count)
        #expect(dense.map(\.start) == wave.map(\.start))
        #expect(dense.map(\.x) != wave.map(\.x))
        #expect(wave.contains { $0.kind == .drag })
        #expect(dense.last?.kind == .flick)
    }

    @Test func recordingPreservesTheBeatWhileDrawingPreservesLength() {
        let hold = ChartNote(kind: .hold, start: 0.84, duration: 0.35, x: 0.4)
        let recorded = recordedNote(hold, bpm: 120, subdivision: 1, in: 0..<1.2)
        #expect(recorded.start == 1)
        #expect(recorded.start + recorded.duration == 1.2)
        let moved = fitToSong(ChartNote(kind: .hold, start: 1, duration: 0.5, x: 0.2), duration: 1.2)
        #expect(moved.start == 0.7 && moved.duration == 0.5)
        let tap = ChartNote(kind: .tap, start: 1.19, x: 0.6)
        #expect(recordedNote(tap, bpm: 120, subdivision: 4, in: 1..<1.2).start == 1.19)
    }
}
