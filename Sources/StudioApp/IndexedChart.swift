import Foundation
import StudioCore

/// The project stays in edit order. Time-ordered blocks hold only offsets into it.
/// A long Hold keeps its own block alive, without forcing a scan of every later block.
struct IndexedChart {
    private struct Block {
        var offsets: [Int]
        var end: Double
        var subtreeEnd: Double

        init(_ offsets: [Int], in notes: [ChartNote]) {
            self.offsets = offsets
            end = offsets.reduce(0) { max($0, notes[$1].start + notes[$1].duration) }
            subtreeEnd = end
        }
    }

    private static let size = 128
    private(set) var project: ChartProject
    private var positions: [UUID: Int]
    private var blocks: [Block] = []
    var lastEnd: Double { blocks.isEmpty ? 0 : blocks[blocks.count / 2].subtreeEnd }

    init(_ project: ChartProject) {
        self.project = project
        let notes = project.notes
        positions = Dictionary(uniqueKeysWithValues: notes.indices.lazy.map { (notes[$0].id, $0) })
        let order = notes.indices.sorted { notes[$0].start < notes[$1].start }
        for i in stride(from: 0, to: order.count, by: Self.size) {
            let block = Block(Array(order[i...].prefix(Self.size)), in: notes)
            blocks.append(block)
        }
        refreshEnds(blocks.indices)
    }

    @discardableResult
    private mutating func refreshEnds(_ bounds: Range<Int>, changed: Int? = nil) -> Double {
        guard !bounds.isEmpty else { return 0 }
        let middle = bounds.lowerBound + bounds.count / 2
        if let changed, !bounds.contains(changed) { return blocks[middle].subtreeEnd }
        let left = refreshEnds(bounds.lowerBound..<middle, changed: changed)
        let right = refreshEnds((middle + 1)..<bounds.upperBound, changed: changed)
        let latest = max(blocks[middle].end, left, right)
        blocks[middle].subtreeEnd = latest
        return latest
    }

    /// Returns whether playback needs a new cursor. Editor metadata never retimes notes.
    mutating func setProject(_ next: ChartProject) -> Bool {
        if project.notes == next.notes { project = next; return false }
        self = IndexedChart(next)
        return true
    }

    func note(id: UUID) -> ChartNote? { positions[id].map { project.notes[$0] } }

    mutating func append(_ note: ChartNote) {
        let i = project.notes.count
        positions[note.id] = i
        project.notes.append(note)
        insertOffset(i)
    }

    mutating func replace(_ note: ChartNote) {
        guard let i = positions[note.id] else { return }
        removeOffset(i)
        project.notes[i] = note
        insertOffset(i)
    }

    mutating func remove(id: UUID) {
        guard let i = positions.removeValue(forKey: id) else { return }
        removeOffset(i)
        project.notes.remove(at: i)
        // Keep file order intact. Deleting an element shifts all subsequent offsets.
        for j in i..<project.notes.count { positions[project.notes[j].id] = j }
        for b in blocks.indices {
            for j in blocks[b].offsets.indices where blocks[b].offsets[j] > i { blocks[b].offsets[j] -= 1 }
        }
    }

    private mutating func removeOffset(_ i: Int) {
        let (b, slot) = lowerBound(project.notes[i].start, offset: i)
        blocks[b].offsets.remove(at: slot)
        if blocks[b].offsets.isEmpty {
            blocks.remove(at: b)
            refreshEnds(blocks.indices)
        } else {
            blocks[b] = Block(blocks[b].offsets, in: project.notes)
            refreshEnds(blocks.indices, changed: b)
        }
    }

    private mutating func insertOffset(_ i: Int) {
        let note = project.notes[i]
        let end = note.start + note.duration
        guard !blocks.isEmpty else {
            blocks.append(Block([i], in: project.notes))
            return
        }
        let point = lowerBound(note.start, offset: i)
        let b = min(point.block, blocks.count - 1)
        let slot = point.block == blocks.count ? blocks[b].offsets.count : point.slot
        blocks[b].offsets.insert(i, at: slot)
        blocks[b].end = max(blocks[b].end, end)
        if blocks[b].offsets.count > 2 * Self.size {
            let offsets = blocks[b].offsets
            blocks[b] = Block(Array(offsets.prefix(Self.size)), in: project.notes)
            blocks.insert(Block(Array(offsets.dropFirst(Self.size)), in: project.notes), at: b + 1)
            refreshEnds(blocks.indices)
        } else {
            refreshEnds(blocks.indices, changed: b)
        }
    }

    func overlapping(_ window: ClosedRange<Double>) -> [ChartNote] {
        guard let first = blocks.first?.offsets.first, let last = blocks.last?.offsets.last,
              lastEnd >= window.lowerBound, project.notes[first].start <= window.upperBound else { return [] }
        if window.lowerBound <= project.notes[first].start && window.upperBound >= project.notes[last].start { return project.notes }
        // One bit per source offset restores paint order (also hit tie order)
        // without sorting the matches again in dense windows.
        var matches = [UInt64](repeating: 0, count: (project.notes.count + 63) / 64)
        var count = 0
        func visit(_ bounds: Range<Int>) {
            guard !bounds.isEmpty else { return }
            let middle = bounds.lowerBound + bounds.count / 2
            let block = blocks[middle]
            guard block.subtreeEnd >= window.lowerBound,
                  project.notes[blocks[bounds.lowerBound].offsets[0]].start <= window.upperBound else { return }
            visit(bounds.lowerBound..<middle)
            guard project.notes[block.offsets[0]].start <= window.upperBound else { return }
            if block.end >= window.lowerBound {
                for offset in block.offsets {
                    let note = project.notes[offset]
                    if note.start > window.upperBound { break }
                    if note.start + note.duration >= window.lowerBound {
                        matches[offset / 64] |= 1 << (offset % 64)
                        count += 1
                    }
                }
            }
            visit((middle + 1)..<bounds.upperBound)
        }
        visit(blocks.indices)
        var result = [ChartNote]()
        result.reserveCapacity(count)
        for (word, var mask) in matches.enumerated() where mask != 0 {
            while mask != 0 {
                result.append(project.notes[word * 64 + mask.trailingZeroBitCount])
                mask &= mask - 1
            }
        }
        return result
    }

    // The source offset breaks ties exactly as a stable sort by start would.
    private func lowerBound(_ time: Double, offset: Int = 0) -> (block: Int, slot: Int) {
        func before(_ i: Int) -> Bool {
            let start = project.notes[i].start
            return start < time || (start == time && i < offset)
        }
        let block = blocks.partitionPoint { before($0.offsets.last!) }
        let slot = block < blocks.count ? blocks[block].offsets.partitionPoint(before) : 0
        return (block, slot)
    }

    /// Playback snapshots are cheap to seek, and never retrigger an earlier Hold.
    struct Cursor: IteratorProtocol {
        fileprivate let chart: IndexedChart
        let limit: Double
        fileprivate var block, slot: Int

        var offset: Int? {
            guard block < chart.blocks.count else { return nil }
            let i = chart.blocks[block].offsets[slot]
            return chart.project.notes[i].start < limit ? i : nil
        }
        var first: ChartNote? { offset.map { chart.project.notes[$0] } }

        mutating func next() -> ChartNote? {
            guard let note = first else { return nil }
            slot += 1
            if slot == chart.blocks[block].offsets.count { block += 1; slot = 0 }
            return note
        }
    }

    func starting(in range: Range<Double>) -> Cursor {
        let point = lowerBound(range.lowerBound)
        return Cursor(chart: self, limit: range.upperBound, block: point.block, slot: point.slot)
    }

    func adjacent(to id: UUID?, direction: Int) -> ChartNote? {
        guard !blocks.isEmpty else { return nil }
        var block = 0, slot = 0
        if let id, let i = positions[id] {
            (block, slot) = lowerBound(project.notes[i].start, offset: i)
            if direction > 0 { slot += 1 }
        }
        if direction < 0 { slot -= 1 }
        if slot < 0 {
            block = (block + blocks.count - 1) % blocks.count
            slot = blocks[block].offsets.count - 1
        } else if slot == blocks[block].offsets.count {
            block = (block + 1) % blocks.count
            slot = 0
        }
        return project.notes[blocks[block].offsets[slot]]
    }
}

private extension Array {
    /// First index after a prefix satisfying the predicate, or endIndex.
    func partitionPoint(_ before: (Element) -> Bool) -> Int {
        var low = 0, high = count
        while low < high {
            let mid = (low + high) / 2
            if before(self[mid]) { low = mid + 1 } else { high = mid }
        }
        return low
    }
}
