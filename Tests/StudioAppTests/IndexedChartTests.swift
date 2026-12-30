import StudioCore
import Testing
@testable import StudioApp

struct IndexedChartTests {
    @Test(arguments: [10_000, 50_000])
    func unorderedChartsMatchLinearQueriesAfterBlockChanges(count: Int) {
        let end = Double(count) / 24 + 10
        var project = ChartProject()
        project.notes = (0..<count).map { ordinal in
            let position = ordinal * 7_919 % count
            let start = Double(position / 3) / 8
            let duration = position == 0 ? end : (position.isMultiple(of: 37) ? 8.0 : 0)
            return ChartNote(kind: duration > 0 ? .hold : .tap, start: start, duration: duration, x: 0.5)
        }
        var chart = IndexedChart(project)
        #expect(chart.lastEnd == end)
        for ordinal in 0..<320 {
            chart.append(ChartNote(kind: .tap, start: 0.01 * Double(ordinal), x: 0.25))
        }
        var crossing = project.notes[0]
        crossing.start = 4
        chart.replace(crossing)
        #expect(chart.lastEnd == end + 4)
        let ordered = chart.project.notes.sorted { $0.start < $1.start }
        for time in [-1, 0, 8, 17.125, end / 2, end - 11, end, end + 1] {
            let window = time...(time + 0.5)
            let visible = chart.project.notes.filter { $0.start <= window.upperBound && $0.start + $0.duration >= time }
            let starts = ordered.filter { $0.start >= time && $0.start < window.upperBound }
            #expect(chart.overlapping(window) == visible)
            #expect(Array(IteratorSequence(chart.starting(in: time..<window.upperBound))) == starts)
        }
        chart.remove(id: crossing.id)
        #expect(chart.overlapping(end...(end + 4)).isEmpty)
        #expect(chart.lastEnd < end)
    }
}
