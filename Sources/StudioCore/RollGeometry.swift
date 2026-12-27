import CoreGraphics
import Foundation

public struct RollGeometry: Sendable, Equatable {
    public struct Hit: Sendable {
        public let note: ChartNote
        public let isTail: Bool
    }

    public let plot: CGRect
    public let grid: BeatGrid
    public var beat: Double { grid.beat }
    public let window: ClosedRange<Double>
    public var origin: Double { window.lowerBound }
    public let span: Double
    private let limit: Double

    public init(plot: CGRect, bpm: Double, bars: Int, playhead: Double, duration: Double, lastNoteEnd: Double = 0,
                firstBeat: Double = 0) {
        self.plot = plot
        grid = BeatGrid(bpm: bpm, firstBeat: firstBeat)
        let beat = grid.beat
        limit = duration > 0 ? min(duration, ChartProject.maximumTime) : ChartProject.maximumTime
        if bars > 0 {
            span = beat * 4 * Double(bars)
            let anchor = min(max(0, playhead), limit.nextDown)
            // Division can round nextDown back onto the following page. Compare
            // against the actual boundaries shared by both adjacent pages.
            var page = floor(anchor / span)
            if page * span > anchor { page -= 1 }
            else if (page + 1) * span <= anchor { page += 1 }
            window = (page * span)...((page + 1) * span)
        } else {
            span = max(beat * 4, duration, lastNoteEnd)
            window = 0...span
        }
    }

    public func column(_ time: Double) -> CGFloat {
        time == window.upperBound ? plot.maxX : plot.minX + CGFloat((time - origin) / span) * plot.width
    }

    public func row(_ position: Double) -> CGFloat {
        plot.maxY - CGFloat(position) * plot.height
    }

    public func time(at column: CGFloat) -> Double {
        let progress = Double((column - plot.minX) / max(1, plot.width))
        if progress >= 1 { return min(limit, window.upperBound) }
        return min(limit, origin + max(0, progress) * span)
    }

    public func position(at row: CGFloat) -> Double {
        min(1, max(0, Double((plot.maxY - row) / max(1, plot.height))))
    }

    public func contains(_ note: ChartNote) -> Bool {
        note.start <= window.upperBound && note.start + note.duration >= origin
    }

    private static let hitRadius = 10.0

    /// Conservative horizontal coarse pass. Do not clamp to audio duration here:
    /// full-chart view may show notes after the end of the loaded audio.
    public func hitWindow(at point: CGPoint) -> ClosedRange<Double> {
        guard point.x.isFinite, plot.width >= 1 else { return window }
        let scale = span / Double(plot.width)
        let center = origin + Double(point.x - plot.minX) * scale
        let radius = (Self.hitRadius + 1) * scale // allow projection roundoff at exactly 10 pt
        return (center - radius)...(center + radius)
    }

    public func hit(at point: CGPoint, notes: [ChartNote]) -> Hit? {
        var best: Hit?
        var distance = Self.hitRadius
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

    public func dragging(_ hit: Hit, by offset: CGSize, subdivision: Int, loop: Range<Double>? = nil) -> ChartNote {
        var note = hit.note
        let seconds = span * Double(offset.width / max(1, plot.width))
        func snapped(_ value: Double) -> Double {
            grid.snapped(value, subdivision: subdivision)
        }
        if hit.isTail {
            guard abs(offset.width) >= 2, note.start < limit else { return note }
            let end = snapped(note.start + note.duration + seconds)
            let earliest = note.start + 0.001
            let minimum = grid.firstLine(atOrAfter: earliest, subdivision: subdivision)
            note.duration = min(limit, max(minimum, end)) - note.start
        } else {
            if abs(offset.width) >= 2 {
                let target = note.start + seconds
                note.start = snapped(target)
                note = grid.placed(note, rawStart: target, duration: limit, loop: subdivision > 0 ? loop : nil)
            }
            if abs(offset.height) >= 2 {
                note.x = position(at: row(note.x) + offset.height)
            }
        }
        return note
    }
}
