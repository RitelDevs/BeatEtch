import AVFoundation
import Foundation

public struct AudioAnalysis: Sendable {
    public struct Onset: Sendable, Equatable {
        public let time: Double
        public let strength: Double

        public init(time: Double, strength: Double) {
            self.time = time
            self.strength = strength
        }
    }

    public let peaks: [Float]
    public let onsets: [Onset]
    public let suggestedBPM: Double?

    public static func analyze(_ url: URL) throws -> AudioAnalysis {
        try Task.checkCancellation()
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        let format = file.processingFormat
        let rate = format.sampleRate, frames = Int(file.length), channels = Int(format.channelCount)
        guard frames > 0, (1...768_000).contains(rate), (1...64).contains(channels),
              Double(frames) / rate <= ChartProject.maximumTime,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16_384) else {
            throw CocoaError(.fileReadUnknown, userInfo: [NSLocalizedDescriptionKey: "音频长度或格式不适合分析。"])
        }
        let peakCount = min(frames, 65_536, Int(ceil(Double(frames) / rate * 200)))
        var peaks = [Float](repeating: 0, count: peakCount)
        let hop = max(1, rate / 100)
        var prior = [Double](repeating: 0, count: channels)
        var detector = AttackDetector()
        var energy = 0.0, brightness = 0.0
        var position = 0, windowStart = 0, windowNumber = 1
        while position < frames {
            try Task.checkCancellation()
            let requested = min(Int(buffer.frameCapacity), frames - position)
            try file.read(into: buffer, frameCount: AVAudioFrameCount(requested))
            guard buffer.frameLength > 0 else { break }
            guard let data = buffer.floatChannelData else { throw CocoaError(.fileReadCorruptFile) }
            let bufferStart = position, bufferEnd = position + Int(buffer.frameLength)
            while position < bufferEnd {
                let bucket = position * peakCount / frames
                let bucketEnd = ((bucket + 1) * frames + peakCount - 1) / peakCount
                let windowEnd = Int((Double(windowNumber) * hop).rounded())
                let end = min(bufferEnd, windowEnd, bucketEnd)
                var peak = peaks[bucket]
                for channel in 0..<channels {
                    let samples = UnsafeBufferPointer(start: data[channel], count: Int(buffer.frameLength))
                    var last = prior[channel]
                    for frame in (position - bufferStart)..<(end - bufferStart) {
                        let sample = samples[frame].isFinite ? samples[frame] : 0
                        peak = max(peak, abs(sample))
                        let value = Double(sample), difference = value - last
                        energy += value * value
                        brightness += difference * difference
                        last = value
                    }
                    prior[channel] = last
                }
                peaks[bucket] = peak
                position = end
                if end == windowEnd || end == frames {
                    let count = Double((end - windowStart) * channels)
                    detector.ingest(time: Double(windowStart) / rate, power: energy / count,
                                    treblePower: brightness / count)
                    energy = 0; brightness = 0; windowStart = end; windowNumber += 1
                }
            }
        }
        guard position > 0 else { throw CocoaError(.fileReadCorruptFile) }
        if let maximum = peaks.max(), maximum > 0 {
            for index in peaks.indices { peaks[index] /= maximum }
        }
        let onsets = detector.normalized()
        return try AudioAnalysis(peaks: peaks, onsets: onsets, suggestedBPM: tempo(of: onsets))
    }

    private static func tempo(of onsets: [Onset]) throws -> Double? {
        try Task.checkCancellation()
        guard onsets.count >= 7, let first = onsets.first, let last = onsets.last,
              last.time - first.time >= 2.5 else { return nil }
        var intervals = [Double](repeating: 0, count: 400)
        var total = 0.0
        for (index, onset) in onsets.enumerated() {
            if index.isMultiple(of: 1024) { try Task.checkCancellation() }
            total += onset.strength
            for earlier in onsets[..<index].reversed() {
                let distance = Int(((onset.time - earlier.time) * 100).rounded())
                if distance >= intervals.count { break }
                intervals[distance] += sqrt(onset.strength * earlier.strength)
            }
        }
        func correlation(_ lag: Double) -> Double {
            let center = Int(lag.rounded())
            var score = 0.0
            for index in (center - 3)...(center + 3) {
                let offset = Double(index) - lag
                score += intervals[index] * exp(-0.5 * offset * offset)
            }
            return score / total
        }
        var bestTempo = 0.0, bestScore = 0.0, bestPulse = 0.0, sum = 0.0
        let candidates = 260...760
        for quarterBPM in candidates {
            let bpm = Double(quarterBPM) / 4, period = 6000 / bpm
            let pulse = correlation(period)
            let score = pulse + correlation(period * 2) * 0.7 + correlation(period * 3) * 0.5 + correlation(period * 4) * 0.3
            sum += score
            if score > bestScore {
                bestScore = score; bestTempo = bpm; bestPulse = pulse
            }
        }
        guard bestPulse >= 0.25, bestScore >= 0.65, bestScore > sum / Double(candidates.count) * 1.8 else { return nil }
        return bestTempo
    }
}

private struct AttackDetector {
    private var priorPower = 0.0, priorTreblePower = 0.0
    private var levelEnvelope = 0.0, trebleEnvelope = 0.0, floor = 0.0
    private var events: [AudioAnalysis.Onset] = []

    mutating func ingest(time: Double, power: Double, treblePower: Double) {
        let loudness = sqrt(power + priorPower), highBand = sqrt(treblePower + priorTreblePower)
        priorPower = power; priorTreblePower = treblePower
        let flux = max(0, loudness - levelEnvelope * 1.15) + 1.5 * max(0, highBand - trebleEnvelope * 1.15)
        levelEnvelope = max(loudness, levelEnvelope * 0.94)
        trebleEnvelope = max(highBand, trebleEnvelope * 0.94)
        floor = floor * 0.94 + flux * 0.06
        guard flux > max(0.0002, floor * 2) else { return }
        if let previous = events.last, time - previous.time < 0.07 {
            guard flux > previous.strength else { return }
            events.removeLast()
        }
        events.append(.init(time: time, strength: flux))
    }

    func normalized() -> [AudioAnalysis.Onset] {
        guard let maximum = events.lazy.map(\.strength).max() else { return [] }
        return events.compactMap { onset in
            let strength = onset.strength / maximum
            return strength >= 0.035 ? .init(time: onset.time, strength: strength) : nil
        }
    }
}
