import AppKit
import AVFoundation
import StudioCore
import SwiftUI

@main @MainActor
enum StudioBenchmark {
    static func main() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.appearance = NSAppearance(named: .darkAqua)
        let audio = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("silent.wav")
        let format = AVAudioFormat(standardFormatWithSampleRate: 22050, channels: 1)!
        let frameCount = AVAudioFrameCount(format.sampleRate * 12)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount)!
        buffer.frameLength = frameCount
        buffer.floatChannelData![0].update(repeating: 0, count: Int(frameCount))
        try AVAudioFile(forWriting: audio, settings: format.settings).write(from: buffer)
        for count in [10_000, 50_000] {
            try measure(count: count, audio: audio)
        }
    }

    static func sample(_ label: String, repetitions: Int, operation: (Int) -> Int) {
        var elapsed = [Double]()
        var checksum = 0
        for index in 0..<(repetitions + 5) {
            let start = DispatchTime.now().uptimeNanoseconds
            checksum &+= operation(index)
            let end = DispatchTime.now().uptimeNanoseconds
            if index >= 5 { elapsed.append(Double(end - start) / 1_000) }
        }
        elapsed.sort()
        let p95 = Int(ceil(Double(repetitions) * 0.95)) - 1
        print(label, String(format: "median=%.3f us p95=%.3f us", elapsed[repetitions / 2], elapsed[p95]), "check=\(checksum)")
    }

    static func measure(count: Int, audio: URL) throws {
        print("notes=\(count)")
        let studio = Studio()
        defer { studio.closeSession() }
        let extent = Double(count) / 24
        studio.updateMetadata { project in
            project.notes = (0..<count).map { index in
                let order = (index * 7919) % count
                let length = order == 0 ? extent : (order.isMultiple(of: 37) ? 8.0 : 0.0)
                return ChartNote(kind: length > 0 ? .hold : .tap, start: Double(order) / 24,
                                 duration: length, x: (Double(order % 8) + 0.5) / 8)
            }
        }
        let plot = CGRect(x: 32, y: 34, width: 880, height: 148)
        let page = RollGeometry(plot: plot, bpm: 120, bars: 4, playhead: extent / 2, duration: extent)
        sample("viewport", repetitions: 1500) { index in
            let start = Double(index * 113 % (count - 192)) / 24
            let range = start...(start + 8)
            #if LINEAR
            return studio.visibleNotes.filter { $0.start <= range.upperBound && $0.start + $0.duration >= start }.count
            #else
            return studio.notes(in: range).count
            #endif
        }
        sample("hit+drag", repetitions: 1000) { index in
            let position = index % 190
            let point = CGPoint(x: page.column(page.origin + Double(position) / 24),
                                y: page.row((Double(position % 8) + 0.5) / 8))
            #if LINEAR
            let target = page.hit(at: point, notes: studio.project.notes)
            #else
            let target = studio.hit(at: point, on: page)
            #endif
            let note = page.dragging(target!, by: CGSize(width: 18, height: -6), subdivision: 4)
            return Int(note.start * 1000)
        }
        let original = studio.project.notes[count / 2]
        sample("commit drag", repetitions: 35) { index in
            var moved = original
            moved.start += Double(1 + index % 5) * 0.125
            studio.updateNote(moved)
            return Int(studio.project.notes[count / 2].start * 1000)
        }
        studio.updateNote(original)
        let bounds = CGRect(x: 0, y: 0, width: 928, height: 240)
        let view = NSHostingView(rootView: NoteRoll(studio: studio).environment(\.colorScheme, .dark))
        let window = NSWindow(contentRect: bounds, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = view
        view.frame = bounds
        window.alphaValue = 0
        window.orderFront(nil)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
        let bitmap = view.bitmapImageRepForCachingDisplay(in: bounds)!
        func render(_ time: Double) -> Int {
            autoreleasepool {
                studio.seek(time)
                view.layoutSubtreeIfNeeded()
                view.cacheDisplay(in: bounds, to: bitmap)
                return Int(studio.currentTime * 1000)
            }
        }
        _ = render(0)
        let initial = bitmap.representation(using: .png, properties: [:])
        sample("roll raster", repetitions: 60) { index in render(Double(index) / 30) }
        precondition(initial != bitmap.representation(using: .png, properties: [:]), "Static playhead")
        studio.updateMetadata { chart in
            for position in chart.notes.indices {
                chart.notes[position].start *= 7.9 / extent
                chart.notes[position].duration *= 7.9 / extent
            }
        }
        sample("dense raster", repetitions: 15) { index in render(Double(index) / 30) }
        window.orderOut(nil)
        studio.undo()
        try studio.loadAudio(audio)
        studio.toggleRecording()
        precondition(studio.isRecording)
        let anchor = ProcessInfo.processInfo.systemUptime + 0.2
        let point = CGPoint(x: 0.35, y: 0.5)
        sample("contact", repetitions: 400) { index in
            let instant = anchor + Double(index) * 0.02
            studio.touchBegan(index, point, instant)
            studio.touchEnded(index, point, instant + 0.01)
            return studio.project.notes.count
        }
        studio.stop()
        precondition(studio.project.notes.count == count + 405)
        studio.undo()
        precondition(studio.project.notes.count == count)
    }
}
