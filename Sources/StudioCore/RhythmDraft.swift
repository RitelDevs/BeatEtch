import Foundation

public func fitToSong(_ note: ChartNote, duration: Double) -> ChartNote {
    guard duration.isFinite, duration > 0 else { return note }
    let limit = min(duration, ChartProject.maximumTime)
    var result = note
    result.duration = min(note.duration, limit)
    result.start = min(max(0, note.start), max(0, limit - result.duration))
    return result
}

public func recordedNote(_ note: ChartNote, bpm: Double, subdivision: Int, in range: Range<Double>) -> ChartNote {
    guard range.contains(note.start) else { return note }
    var result = quantize(note, bpm: bpm, subdivision: subdivision)
    let end = min(range.upperBound, result.start + result.duration)
    result.start = result.start < range.upperBound ? max(range.lowerBound, result.start) : note.start
    if note.kind == .hold {
        let fallback = min(range.upperBound, note.start + note.duration)
        result.duration = (end > result.start ? end : fallback) - result.start
    }
    return result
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
        let beat = 60 / project.bpm
        let spacing = max(0.085, beat * density.spacing)
        let step = subdivision > 0 ? beat / Double(subdivision) : 0
        var hits: [AudioAnalysis.Onset] = []
        for onset in onsets where range.contains(onset.time) && onset.strength > 0 {
            let time = step > 0 ? (onset.time / step).rounded() * step : onset.time
            guard range.contains(time), (0..<ChartProject.maximumTime).contains(time) else { continue }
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
            let gap = (index + 1 < hits.count ? hits[index + 1].time : range.upperBound) - hit.time
            let kind: NoteKind
            let length: Double
            if gap >= beat * 1.45, hit.strength >= 0.22 {
                kind = .hold
                length = min(2, (gap / beat).rounded(.down)) * beat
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
