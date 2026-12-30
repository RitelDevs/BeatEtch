import AVFoundation
import Foundation
import Testing
import StudioCore

struct AudioAnalysisTests {
    private func analyze(duration: Double, rate: Double = 22_050, clicks: [Double], tone: Double? = nil) throws -> AudioAnalysis {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".caf")
        defer { try? FileManager.default.removeItem(at: url) }
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2))
        let frames = Int((duration * rate).rounded())
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)))
        buffer.frameLength = buffer.frameCapacity
        let data = try #require(buffer.floatChannelData)
        for channel in 0..<2 {
            if let tone {
                for frame in 0..<frames {
                    data[channel][frame] = Float(0.7 * sin(Double(frame) / rate * 2 * .pi * tone))
                }
            } else {
                data[channel].update(repeating: 0, count: frames)
            }
            for (index, time) in clicks.enumerated() {
                let amplitude: Float = index.isMultiple(of: 2) ? 0.5 : 1
                data[channel][Int((time * rate).rounded())] = channel == 0 ? amplitude : -amplitude
            }
        }
        do {
            var settings = format.settings
            settings[AVLinearPCMIsNonInterleaved] = false
            let file = try AVAudioFile(forWriting: url, settings: settings)
            try file.write(from: buffer)
        }
        return try AudioAnalysis.analyze(url)
    }

    @Test func oppositePhaseChannelsProduceNormalizedPeaksAtTheirOriginalTimes() throws {
        let result = try analyze(duration: 1, clicks: [0.1, 0.8])
        try #require(result.peaks.count == 200)
        #expect(result.peaks[20] == 0.5)
        #expect(result.peaks[160] == 1)
        #expect(result.peaks.filter { $0 != 0 }.count == 2)
        #expect(result.onsets.count == 2)
        #expect(result.suggestedBPM == nil)
    }

    @Test(arguments: [80.0, 120.0, 128.0, 150.0, 180.0])
    func periodicAttacksSurviveBufferBoundaries(bpm: Double) throws {
        let clicks = (0..<16).map { 0.117 + Double($0) * 60 / bpm }
        let result = try analyze(duration: 16 * 60 / bpm, clicks: clicks)
        try #require(result.onsets.count == clicks.count)
        for (attack, expected) in zip(result.onsets, clicks) {
            #expect(abs(attack.time - expected) <= 0.011)
            #expect((0...1).contains(attack.strength))
        }
        let estimate = try #require(result.suggestedBPM)
        #expect(abs(estimate - bpm) <= 0.5)
    }

    @Test func silenceAndUnrelatedClicksDoNotSuggestATempo() throws {
        let silence = try analyze(duration: 1.231, clicks: [])
        #expect(!silence.peaks.isEmpty && silence.peaks.allSatisfy { $0 == 0 })
        #expect(silence.onsets.isEmpty)
        #expect(silence.suggestedBPM == nil)
        let uneven = try analyze(duration: 6.1, clicks: [0.1, 0.32, 1.27, 1.77, 2.91, 3.58, 3.91, 4.67, 5.57])
        #expect(uneven.suggestedBPM == nil)
    }

    @Test func longRecordingKeepsTheLastPeakWithinABoundedWaveform() throws {
        let result = try analyze(duration: 330, rate: 8000, clicks: [0, 329.999])
        #expect(result.peaks.count <= 65_536)
        #expect(result.peaks.first == 0.5)
        #expect(result.peaks.last == 1)
    }

    @Test func sustainedBassDoesNotGeneratePhantomBeats() throws {
        let result = try analyze(duration: 6, clicks: [], tone: 65.4)
        #expect(result.onsets.count <= 1)
        #expect(result.suggestedBPM == nil)
    }

    @Test func cancellationIsCheckedBeforeOpeningTheFile() async {
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try AudioAnalysis.analyze(FileManager.default.temporaryDirectory)
        }
        await #expect(throws: CancellationError.self) { _ = try await task.value }
    }
}
