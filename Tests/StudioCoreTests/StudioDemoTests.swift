import AVFoundation
import Foundation
import Testing
@testable import StudioCore

struct StudioDemoTests {
    @Test func scoreFitsTwoHandsAndDemonstratesEveryGesture() throws {
        let chart = StudioDemo.project
        try chart.validate()
        #expect(chart.title == "夜航")
        #expect(chart.bpm == 128)
        #expect(Set(chart.notes.prefix { $0.start < 4 }.map(\.kind)) == Set(NoteKind.allCases))
        var active: [ChartNote] = []
        for note in chart.notes {
            #expect(note.start >= (active.last?.start ?? 0))
            #expect(quantize(note, bpm: chart.bpm, subdivision: 4) == note)
            active.removeAll { $0.start < note.start && $0.start + $0.duration <= note.start }
            #expect(active.count < 2)
            #expect(!active.contains { $0.x == note.x })
            active.append(note)
        }
    }

    @Test func renderedSongIsAudibleAndEndsAfterTheLastHold() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        defer { try? FileManager.default.removeItem(at: url) }
        try StudioDemo.writeAudio(to: url)
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        let duration = Double(file.length) / format.sampleRate
        let chart = StudioDemo.project
        #expect(duration == 16 * 4 * 60 / chart.bpm)
        #expect(chart.notes.allSatisfy { $0.start + $0.duration < duration })
        let audio = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: audio)
        #expect(format.channelCount == 2)
        let channels = try #require(audio.floatChannelData)
        withExtendedLifetime(audio) {
            for channel in 0..<Int(format.channelCount) {
                let samples = UnsafeBufferPointer(start: channels[channel], count: Int(audio.frameLength))
                let peak = samples.reduce(Float.zero) { max($0, abs($1)) }
                #expect(peak > 0.2 && peak < 0.98)
                #expect(samples.suffix(100).allSatisfy { abs($0) < 0.01 })
            }
        }
    }
}
