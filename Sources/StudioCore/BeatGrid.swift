import Foundation

/// A phase on the song timeline. Stored notes always use absolute song seconds.
public struct BeatGrid: Sendable, Equatable {
    static let tolerance = songTimeTolerance
    static func aligned(_ time: Double, to range: Range<Double>) -> Double {
        if abs(time - range.lowerBound) < songTimeTolerance { return range.lowerBound }
        if abs(time - range.upperBound) < songTimeTolerance { return range.upperBound }
        return time
    }

    public let beat: Double
    public let origin: Double

    public init(bpm: Double, firstBeat: Double = 0) {
        beat = 60 / (ChartProject.supportedTempo.contains(bpm) ? bpm : 120)
        origin = abs(firstBeat) <= ChartProject.maximumTime ? firstBeat : 0
    }

    public init(bpm: Double, firstBeatMS: Int) {
        self.init(bpm: bpm, firstBeat: Double(firstBeatMS) / 1_000)
    }

    public func time(at beatIndex: Double) -> Double {
        origin + beatIndex * beat
    }

    public func beatIndex(at time: Double) -> Double {
        (time - origin) / beat
    }

    public func time(_ index: Int) -> Double {
        time(at: Double(index))
    }

    public func index(at time: Double) -> Int {
        // Absorb cancellation around exact beat boundaries (e.g. 0.7 - 0.2).
        Int(exactly: floor(beatIndex(at: time + songTimeTolerance))) ?? 0
    }

    public static func barNumber(_ index: Int) -> Int { Int(floor(Double(index) / 4)) + 1 }
    public static func beatNumber(_ index: Int) -> Int { (index % 4 + 4) % 4 + 1 }

    public func snapped(_ value: Double, subdivision: Int) -> Double {
        guard subdivision > 0 else { return value }
        let step = beat / Double(subdivision)
        // Halfway ties go to the later line, including the pickup before beat 1.
        let line = floor((value - origin + songTimeTolerance) / step + 0.5)
        // Convert to beats first. A triplet on a bar line must equal time(bar) exactly.
        return time(at: line / Double(subdivision))
    }

    func snapped(_ value: Double, subdivision: Int, in range: Range<Double>) -> Double {
        guard subdivision > 0 else { return value }
        return Self.aligned(snapped(value, subdivision: subdivision), to: range)
    }

    func firstLine(atOrAfter time: Double, subdivision: Int) -> Double {
        guard subdivision > 0 else { return time }
        let step = beat / Double(subdivision)
        let line = ceil((time - origin - songTimeTolerance) / step)
        return self.time(at: line / Double(subdivision))
    }

    public func quantized(_ note: ChartNote, subdivision: Int) -> ChartNote {
        let limit = ChartProject.maximumTime
        guard subdivision > 0, (0...limit).contains(note.start), (0...limit).contains(note.duration) else { return note }
        let step = beat / Double(subdivision)
        var result = note
        let head = snapped(note.start, subdivision: subdivision)
        result.start = min(limit, max(0, head))
        if note.kind == .hold {
            let tail = snapped(note.start + note.duration, subdivision: subdivision)
            let end = min(limit, tail > head ? tail : head + step)
            if result.start >= end { result.start = max(0, min(end.nextDown, head - step)) }
            result.duration = ChartNote.boundedDuration(from: result.start, to: end)
        }
        return result
    }

    public func drawing(_ note: ChartNote, subdivision: Int, duration: Double,
                        loop: Range<Double>? = nil) -> ChartNote {
        let result = quantized(note, subdivision: subdivision)
        return placed(result, rawStart: note.start, duration: duration, loop: subdivision > 0 ? loop : nil)
    }

    // Only normalize freshly snapped heads. Existing notes and index comparisons stay exact.
    func placed(_ note: ChartNote, rawStart: Double, duration: Double, loop: Range<Double>?) -> ChartNote {
        var result = note
        if let loop { result.start = Self.aligned(result.start, to: loop) }
        if duration > 0, result.kind != .hold,
           rawStart >= duration || result.start >= duration - songTimeTolerance {
            result.start = rawStart
        }
        return fitToSong(result, duration: duration)
    }

    /// Only completed gestures enter here. Positive latency means the event arrived late.
    public func recording(_ note: ChartNote, latency: Double, subdivision: Int, in range: Range<Double>) -> ChartNote? {
        guard range.contains(Self.aligned(note.start, to: range)), range.lowerBound >= 0,
              range.upperBound <= ChartProject.maximumTime, abs(latency) <= ChartProject.maximumTime,
              note.duration.isFinite, note.kind == .hold ? note.duration > 0 : note.duration == 0 else { return nil }
        let start = Self.aligned(note.start - latency, to: range)
        let end = Self.aligned(note.start + note.duration - latency, to: range)
        let lo = range.lowerBound, hi = range.upperBound
        guard start < hi, note.kind == .hold ? end > lo : start >= lo else { return nil }
        let head = Self.aligned(snapped(start, subdivision: subdivision), to: range)
        var result = note
        result.start = max(lo, head < hi ? head : start)
        if note.kind == .hold {
            let step = subdivision > 0 ? beat / Double(subdivision) : 0
            let tail = Self.aligned(max(head + step, snapped(end, subdivision: subdivision)), to: range)
            let clipped = min(hi, tail > result.start ? tail : end)
            guard clipped > result.start else { return nil }
            result.duration = ChartNote.boundedDuration(from: result.start, to: clipped)
        }
        return result
    }
}
