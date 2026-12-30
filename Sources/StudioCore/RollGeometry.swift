import CoreGraphics
import Foundation

public struct RollGeometry: Sendable, Equatable {
    public struct Hit: Sendable {
        public let note: ChartNote
        public let isTail: Bool
    }

    public struct Segment: Sendable {
        public let head: CGFloat?
        public let tail: CGFloat?
    }

    public struct GridLine: Sendable {
        public let time: Double
        public let isSubdivision: Bool
        public let isMajor: Bool
        public let label: String?
    }

    private static let hitRadius = 10.0
    public let plot: CGRect
    public let grid: BeatGrid
    public var beat: Double { grid.beat }
    public let window: ClosedRange<Double>
    public var origin: Double { window.lowerBound }
    public let span: Double
    private let limit: Double

    public init(plot: CGRect, bpm: Double, bars: Int, playhead: Double, duration: Double, lastNoteEnd: Double = 0,
                firstBeatMS: Int = 0) {
        self.init(plot: plot, bpm: bpm, bars: bars, playhead: playhead, duration: duration, lastNoteEnd: lastNoteEnd,
                  firstBeat: Double(firstBeatMS) / 1_000)
    }

    public init(plot: CGRect, bpm: Double, bars: Int, playhead: Double, duration: Double, lastNoteEnd: Double = 0,
                firstBeat: Double) {
        self.plot = plot
        grid = BeatGrid(bpm: bpm, firstBeat: firstBeat)
        limit = duration > 0 ? min(duration, ChartProject.maximumTime) : ChartProject.maximumTime
        if bars > 0 {
            span = grid.beat * 4 * Double(bars)
            let anchor = min(max(0, playhead), limit.nextDown)
            var page = floor(anchor / span)
            if page * span > anchor { page -= 1 }
            else if (page + 1) * span <= anchor { page += 1 }
            window = (page * span)...((page + 1) * span)
        } else {
            span = max(grid.beat * 4, duration, lastNoteEnd)
            window = 0...span
        }
    }

    public func gridLines(subdivision: Int) -> [GridLine] {
        let beatWidth = Double(max(1, plot.width)) * beat / span
        let strideBeats = beatWidth >= 10 ? 1 : 4 * max(1, Int(ceil(12 / (4 * beatWidth))))
        let labelStride = max(4, strideBeats)
        let labelInterval = labelStride * max(1, Int(ceil(54 / (beatWidth * Double(labelStride)))))
        let divisions = subdivision > 1 && beatWidth / Double(subdivision) >= 9 ? subdivision : 1
        let first = Int(floor(grid.beatIndex(at: origin) / Double(strideBeats))) * strideBeats
        let last = Int(ceil(grid.beatIndex(at: window.upperBound)))
        var lines: [GridLine] = []
        for index in stride(from: first, through: last, by: strideBeats) {
            let major = index.isMultiple(of: 4)
            for division in 0..<divisions {
                let time = grid.time(at: Double(index) + Double(division) / Double(divisions))
                guard time >= origin - BeatGrid.tolerance, time <= window.upperBound + BeatGrid.tolerance else { continue }
                var label: String?
                if division == 0 && (beatWidth >= 54 || index.isMultiple(of: labelInterval)) {
                    label = "\(BeatGrid.barNumber(index)).\(BeatGrid.beatNumber(index))"
                }
                lines.append(GridLine(time: min(window.upperBound, max(origin, time)), isSubdivision: division > 0,
                                      isMajor: division == 0 && major, label: label))
            }
        }
        return lines
    }

    public func column(_ time: Double) -> CGFloat {
        time == window.upperBound ? plot.maxX : plot.minX + CGFloat((time - origin) / span) * plot.width
    }

    public func row(_ position: Double) -> CGFloat {
        plot.maxY - CGFloat(position) * plot.height
    }

    public func time(at column: CGFloat) -> Double {
        min(limit, projectedTime(at: column))
    }

    private func projectedTime(at column: CGFloat) -> Double {
        if column <= plot.minX { return origin }
        if column >= plot.maxX { return window.upperBound }
        return origin + Double((column - plot.minX) / max(1, plot.width)) * span
    }

    public func position(at row: CGFloat) -> Double {
        min(1, max(0, Double((plot.maxY - row) / max(1, plot.height))))
    }

    public func contains(_ note: ChartNote) -> Bool {
        note.start <= window.upperBound && note.start + note.duration >= origin
    }

    public func segment(of note: ChartNote) -> Segment? {
        guard contains(note) else { return nil }
        let end = note.start + note.duration
        return Segment(head: note.start >= origin ? column(note.start) : nil,
                       tail: end <= window.upperBound ? column(end) : nil)
    }

    public func hitWindow(at point: CGPoint) -> ClosedRange<Double> {
        guard point.x.isFinite else { return window }
        let lower = projectedTime(at: point.x - Self.hitRadius)
        let upper = projectedTime(at: point.x + Self.hitRadius)
        return max(origin, lower - BeatGrid.tolerance)...min(window.upperBound, upper + BeatGrid.tolerance)
    }

    public func hit(at point: CGPoint, querying notes: (ClosedRange<Double>) -> [ChartNote]) -> Hit? {
        let bounds = plot.insetBy(dx: -Self.hitRadius, dy: -Self.hitRadius)
        guard point.x >= bounds.minX, point.x <= bounds.maxX, point.y >= bounds.minY, point.y <= bounds.maxY else { return nil }
        return hit(at: point, notes: notes(hitWindow(at: point)))
    }

    public func hit(at point: CGPoint, notes: [ChartNote]) -> Hit? {
        var best: Hit?
        var distance = Self.hitRadius * Self.hitRadius
        for note in notes {
            guard let segment = segment(of: note) else { continue }
            let head = segment.head ?? plot.minX, tail = segment.tail ?? plot.maxX
            let horizontal = max(0, head - point.x, point.x - tail)
            let vertical = row(note.x) - point.y
            let gap = Double(horizontal * horizontal + vertical * vertical)
            guard gap <= distance else { continue }
            distance = gap
            let isTail = note.kind == .hold && segment.tail != nil && abs(point.x - tail) <= 7
                && (segment.head == nil || abs(point.x - tail) < abs(point.x - head))
            best = Hit(note: note, isTail: isTail)
        }
        return best
    }

    public func dragging(_ hit: Hit, by offset: CGSize, subdivision: Int, loop: Range<Double>? = nil) -> ChartNote {
        var note = hit.note
        let seconds = span * Double(offset.width / max(1, plot.width))
        if hit.isTail {
            guard abs(offset.width) >= 2, note.start < limit else { return note }
            let end = grid.snapped(note.start + note.duration + seconds, subdivision: subdivision)
            let earliest = note.start + 0.001
            let minimum = grid.firstLine(atOrAfter: earliest, subdivision: subdivision)
            note.duration = ChartNote.boundedDuration(from: note.start, to: min(limit, max(minimum, end)))
        } else {
            if abs(offset.width) >= 2 {
                let target = note.start + seconds
                note.start = grid.snapped(target, subdivision: subdivision)
                note = grid.placed(note, rawStart: target, duration: limit, loop: subdivision > 0 ? loop : nil)
            }
            if abs(offset.height) >= 2 {
                note.x = position(at: row(note.x) + offset.height)
            }
        }
        return note
    }
}
