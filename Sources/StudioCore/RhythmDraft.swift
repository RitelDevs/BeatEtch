import Foundation

public func fitToSong(_ note: ChartNote, duration: Double) -> ChartNote {
    guard duration.isFinite, duration > 0 else { return note }
    let limit = min(duration, ChartProject.maximumTime)
    var result = note
    result.duration = min(note.duration, limit)
    result.start = min(max(0, note.start), max(0, limit - result.duration))
    if result.kind != .hold, result.start == limit { result.start = max(0, limit - 0.001) }
    return result
}

public func recordedNote(_ note: ChartNote, bpm: Double, subdivision: Int, firstBeatMS: Int = 0,
                         in range: Range<Double>) -> ChartNote {
    let bounds = range.clamped(to: 0..<ChartProject.maximumTime)
    guard bounds.contains(note.start), ChartProject.supportedTempo.contains(bpm),
          ChartProject.supportedFirstBeatMS.contains(firstBeatMS) else { return note }
    return BeatGrid(bpm: bpm, firstBeatMS: firstBeatMS)
        .recording(note, latency: 0, subdivision: subdivision, in: bounds) ?? note
}

public enum PhraseShape: CaseIterable, Sendable {
    case alternate, wave, fold

    fileprivate var lanes: [Int] {
        switch self {
        case .alternate: return [1, 5, 2, 6, 3, 7, 2, 4, 0, 6, 2, 5, 3, 6, 1, 4]
        case .wave: return [0, 1, 2, 3, 5, 6, 7, 6, 5, 4, 3, 1]
        case .fold: return [0, 7, 1, 6, 2, 5, 3, 4, 2, 5, 1, 6]
        }
    }
}

public enum PhraseDensity: CaseIterable, Sendable {
    case sparse, regular, dense

    fileprivate var spacing: Double {
        switch self {
        case .sparse: return 0.93
        case .regular: return 0.46
        case .dense: return 0.22
        }
    }
}

public struct RhythmDraft: Sendable {
    public let range: Range<Double>
    public let notes: [ChartNote]
    public let remaining: [ChartNote]

    public init(project: ChartProject, onsets: [AudioAnalysis.Onset], range: Range<Double>,
                subdivision: Int, shape: PhraseShape, density: PhraseDensity) {
        self.range = range
        let grid = project.grid, beat = grid.beat
        let spacing = max(0.085, beat * density.spacing)
        let limit = min(range.upperBound, ChartProject.maximumTime)
        var hits: [AudioAnalysis.Onset] = []
        for onset in onsets where range.contains(onset.time) && onset.strength > 0 {
            let time = grid.snapped(onset.time, subdivision: subdivision, in: range)
            guard time >= 0, time >= range.lowerBound, time < limit else { continue }
            if let previous = hits.last, time - previous.time < spacing {
                guard onset.strength > previous.strength else { continue }
                hits.removeLast()
            }
            hits.append(.init(time: time, strength: onset.strength))
        }
        let lanes = shape.lanes
        var phrase: [ChartNote] = []
        for (index, hit) in hits.enumerated() {
            let lane = lanes[index % lanes.count]
            let next = index + 1 < hits.count ? hits[index + 1].time : limit
            let gap = ChartNote.boundedDuration(from: hit.time, to: next)
            let kind: NoteKind
            let length: Double
            if gap >= beat * 1.45, hit.strength >= 0.22 {
                kind = .hold
                length = min(gap, gap + BeatGrid.tolerance >= 2 * beat ? 2 * beat : beat)
            } else {
                let accent = hit.strength >= 0.6 && index % 4 == 3
                let run = shape == .wave && gap <= 0.55 * beat && index % 4 != 0
                kind = accent ? .flick : (run ? .drag : .tap)
                length = 0
            }
            phrase.append(ChartNote(kind: kind, start: hit.time, duration: length, x: (Double(lane) + 0.5) / 8))
        }
        notes = phrase
        remaining = project.notes.filter { !range.contains($0.start) }
    }
}
