import CoreGraphics
import Foundation

public struct RollGeometry: Sendable {
    public struct Hit: Sendable {
        public let note: ChartNote
        public let isTail: Bool
    }

    public let plot: CGRect
    public let beat: Double
    public let origin: Double
    public let span: Double
    private let limit: Double

    public init(plot: CGRect, bpm: Double, bars: Int, playhead: Double, duration: Double, lastNoteEnd: Double = 0) {
        self.plot = plot
        beat = 60 / (ChartProject.supportedTempo.contains(bpm) ? bpm : 120)
        limit = duration > 0 ? min(duration, ChartProject.maximumTime) : ChartProject.maximumTime
        if bars > 0 {
            span = beat * 4 * Double(bars)
            let anchor = min(max(0, playhead), limit.nextDown)
            origin = floor(anchor / span) * span
        } else {
            span = max(beat * 4, duration, lastNoteEnd)
            origin = 0
        }
    }

    public func column(_ time: Double) -> CGFloat {
        plot.minX + CGFloat((time - origin) / span) * plot.width
    }

    public func row(_ position: Double) -> CGFloat {
        plot.maxY - CGFloat(position) * plot.height
    }

    public func time(at column: CGFloat) -> Double {
        let progress = Double((column - plot.minX) / max(1, plot.width))
        return min(limit, origin + min(1, max(0, progress)) * span)
    }

    public func position(at row: CGFloat) -> Double {
        min(1, max(0, Double((plot.maxY - row) / max(1, plot.height))))
    }

    public func contains(_ note: ChartNote) -> Bool {
        note.start <= origin + span && note.start + note.duration >= origin
    }

    public func hit(at point: CGPoint, notes: [ChartNote]) -> Hit? {
        var best: Hit?
        var distance = 10.0
        for note in notes where contains(note) {
            let head = column(note.start), tail = column(note.start + note.duration)
            let horizontal = max(0, head - point.x, point.x - tail)
            let gap = hypot(Double(horizontal), Double(row(note.x) - point.y))
            guard gap <= distance else { continue }
            distance = gap
            let isTail = note.kind == .hold && tail <= plot.maxX && abs(point.x - tail) <= 7
                && abs(point.x - tail) < abs(point.x - head)
            best = Hit(note: note, isTail: isTail)
        }
        return best
    }

    public func dragging(_ hit: Hit, by offset: CGSize, subdivision: Int) -> ChartNote {
        var note = hit.note
        let seconds = span * Double(offset.width / max(1, plot.width))
        let step = subdivision > 0 ? beat / Double(subdivision) : 0
        func snapped(_ value: Double) -> Double {
            step > 0 ? (value / step).rounded() * step : value
        }
        if hit.isTail {
            guard abs(offset.width) >= 2, note.start < limit else { return note }
            let end = snapped(note.start + note.duration + seconds)
            let earliest = note.start + 0.001
            let minimum = step > 0 ? ceil(earliest / step) * step : earliest
            note.duration = min(limit, max(minimum, end)) - note.start
        } else {
            if abs(offset.width) >= 2 {
                note.start = snapped(note.start + seconds)
                note = fitToSong(note, duration: limit)
            }
            if abs(offset.height) >= 2 {
                note.x = position(at: row(note.x) + offset.height)
            }
        }
        return note
    }
}
