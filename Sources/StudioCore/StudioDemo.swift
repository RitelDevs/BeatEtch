import AVFoundation
import Foundation

public enum StudioDemo {
    private static let bpm = 128.0
    private static let rate = 32_000.0
    private static let sixteenth = 15 / bpm

    private struct Hit {
        let step, pitch, lane: Int
        let kind: NoteKind
        let length: Int

        init(_ step: Int, _ pitch: Int, _ lane: Int, _ kind: NoteKind = .tap, _ length: Int = 0) {
            self.step = step; self.pitch = pitch; self.lane = lane
            self.kind = kind; self.length = length
        }
    }

    private static let score: [(chord: [Int], melody: [Hit])] = {
        let sunrise = [45, 52, 56, 61, 64], horizon = [47, 54, 59, 63, 66]
        let home = [49, 56, 59, 64, 68], open = [40, 52, 56, 59, 63]
        let call = [Hit(2, 76, 3), Hit(4, 73, 1, .hold, 6), Hit(6, 68, 5), Hit(8, 71, 6, .drag),
                    Hit(10, 73, 7, .drag), Hit(12, 76, 5, .flick)]
        let reply = [Hit(0, 75, 6), Hit(2, 73, 4), Hit(4, 71, 2), Hit(8, 66, 0, .flick),
                     Hit(10, 71, 3), Hit(12, 73, 5, .hold, 3)]
        let climb = [Hit(0, 76, 2), Hit(0, 68, 6), Hit(3, 75, 4), Hit(6, 73, 3),
                     Hit(8, 68, 1), Hit(10, 71, 2, .drag), Hit(12, 73, 3, .drag), Hit(14, 76, 5, .flick)]
        return [
            (sunrise, call), (horizon, reply), (home, climb),
            (open, [Hit(0, 71, 6, .hold, 7), Hit(4, 64, 1), Hit(8, 68, 3), Hit(12, 71, 5), Hit(14, 75, 7)]),
            (sunrise, [Hit(0, 76, 1), Hit(2, 73, 5), Hit(4, 76, 2), Hit(6, 78, 6),
                       Hit(8, 80, 3, .hold, 5), Hit(10, 76, 7), Hit(12, 73, 5), Hit(14, 71, 4)]),
            (horizon, [Hit(0, 75, 2, .flick), Hit(0, 78, 6, .flick), Hit(4, 71, 1), Hit(6, 73, 2, .drag),
                       Hit(8, 75, 3, .drag), Hit(10, 78, 4, .drag), Hit(12, 75, 6), Hit(14, 71, 1)]),
            (home, climb),
            ([44, 51, 54, 59, 63], [Hit(0, 75, 6, .hold, 6), Hit(4, 68, 2), Hit(8, 71, 4),
                                     Hit(10, 68, 3), Hit(12, 66, 2), Hit(14, 63, 0, .flick)]),
            ([42, 49, 52, 57, 61], [Hit(0, 69, 1, .hold, 12), Hit(4, 73, 5), Hit(8, 76, 6), Hit(12, 73, 4)]),
            (open, [Hit(0, 68, 6, .hold, 12), Hit(4, 71, 2), Hit(8, 75, 1), Hit(12, 71, 3)]),
            (sunrise, [Hit(0, 69, 1, .hold, 8), Hit(0, 76, 6, .hold, 8), Hit(10, 73, 2),
                       Hit(12, 76, 4, .drag), Hit(14, 80, 6, .drag)]),
            (horizon, [Hit(0, 78, 7, .flick), Hit(4, 75, 4), Hit(6, 73, 3), Hit(8, 71, 2),
                       Hit(10, 66, 0), Hit(12, 71, 2), Hit(13, 73, 4), Hit(14, 75, 6)]),
            (sunrise, [Hit(0, 69, 0)] + call), (horizon, reply), (home, climb),
            (home, [Hit(0, 80, 6, .flick), Hit(2, 76, 4), Hit(4, 75, 3),
                    Hit(6, 61, 1, .hold, 7), Hit(6, 73, 6, .hold, 7)])
        ]
    }()

    public static let project: ChartProject = {
        var chart = ChartProject()
        chart.title = "夜航"; chart.composer = StudioBrand.name; chart.charter = StudioBrand.chineseName
        chart.difficulty = "IN 08"; chart.bpm = bpm
        for (bar, phrase) in score.enumerated() {
            for hit in phrase.melody {
                chart.notes.append(ChartNote(kind: hit.kind, start: Double(bar * 16 + hit.step) * sixteenth,
                                             duration: Double(hit.length) * sixteenth, x: (Double(hit.lane) + 0.5) / 8))
            }
        }
        return chart
    }()

    public static func writeAudio(to url: URL) throws {
        try Task.checkCancellation()
        let frames = Int(Double(score.count * 16) * sixteenth * rate)
        guard let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)),
              let channels = buffer.floatChannelData else { throw CocoaError(.fileWriteUnknown) }
        buffer.frameLength = buffer.frameCapacity
        for channel in 0..<2 { memset(channels[channel], 0, frames * MemoryLayout<Float>.stride) }

        func mix(_ step: Int, _ seconds: Double, pan: Double = 0, _ voice: (Double) -> Double) {
            let start = Int(Double(step) * sixteenth * rate)
            let count = min(frames - start, Int(seconds * rate))
            guard count > 0 else { return }
            for index in 0..<count {
                let time = Double(index) / rate
                let envelope = min(1, time * 800, (seconds - time) * 90)
                let sample = voice(time) * envelope
                channels[0][start + index] += Float(sample * (1 - pan))
                channels[1][start + index] += Float(sample * (1 + pan))
            }
        }

        func pitch(_ midi: Int) -> Double { 2 * .pi * 440 * exp2(Double(midi - 69) / 12) }
        var seed: UInt32 = 903
        func noise() -> Double {
            seed = 1_664_525 &* seed &+ 1_013_904_223
            return Double(seed) / Double(UInt32.max) * 2 - 1
        }
        for (bar, phrase) in score.enumerated() {
            try Task.checkCancellation()
            let start = bar * 16, bridge = (8...9).contains(bar), ending = bar == score.count - 1
            let drive = (4...7).contains(bar) || bar >= 11
            let chord = phrase.chord
            for beat in 0..<(ending ? 2 : 4) {
                let step = start + beat * 4
                if !bridge || beat.isMultiple(of: 2) {
                    mix(step, 0.36) { time in
                        let cycles = 51 * time + 2.3 * (1 - exp(-55 * time))
                        return 0.55 * sin(2 * .pi * cycles) * exp(-12 * time)
                    }
                }
                if !bridge && !beat.isMultiple(of: 2) {
                    mix(step, 0.23) { time in
                        (0.19 * noise() + 0.15 * sin(1140 * time)) * exp(-23 * time)
                    }
                }
                var last = 0.0
                mix(step + 2, drive ? 0.14 : 0.08, pan: beat.isMultiple(of: 2) ? -0.28 : 0.28) { time in
                    let next = noise()
                    defer { last = next }
                    return (next - last) * 0.065 * exp(-38 * time)
                }
                let bass = pitch(chord[0] - 12)
                mix(step, sixteenth * 3.8) { time in
                    let phase = time * bass
                    return (sin(phase) + 0.48 * sin(2 * phase) + 0.2 * sin(3 * phase))
                        * 0.21 * min(1, time * 12) * exp(-3.8 * time)
                }
            }
            for slot in 1...4 {
                let tone = pitch(chord[slot])
                mix(start, sixteenth * 17, pan: slot.isMultiple(of: 2) ? -0.45 : 0.45) { time in
                    let swell = min(1, time * 7, (sixteenth * 17 - time) * 3)
                    return (sin(tone * time) + sin(1.003 * tone * time)) * swell * (bridge ? 0.046 : 0.026)
                }
            }
            let pattern = [1, 2, 3, 4, 2, 3, 4, 3]
            for step in stride(from: 0, to: ending ? 7 : 16, by: drive ? 1 : 2) {
                let slot = pattern[(drive ? step : step / 2) % pattern.count]
                let tone = pitch(chord[slot] + 12)
                mix(start + step, 0.32, pan: slot.isMultiple(of: 2) ? 0.4 : -0.4) { time in
                    0.072 * sin(tone * time + 0.45 * sin(2 * tone * time)) * exp(-16 * time)
                }
            }
            for hit in phrase.melody {
                let tone = pitch(hit.pitch), sustain = Double(hit.length) * sixteenth
                let pan = (Double(hit.lane) - 3.5) / 18
                mix(start + hit.step, sustain + 0.47, pan: pan) { time in
                    let bend = hit.kind == .flick ? 0.13 * max(0, time - 0.04) : 0
                    let phase = tone * (time + bend) + 0.10 * sin(33 * time)
                    let bell = sin(phase) + 0.27 * sin(2 * phase) + 0.16 * sin(3 * phase)
                    return 0.19 * bell * (0.65 + 0.35 * exp(-12 * time)) * exp(-10 * max(0, time - sustain))
                }
                mix(start + hit.step + 3, 0.52, pan: -2 * pan) { time in
                    0.048 * sin(tone * time) * exp(-8 * time)
                }
            }
        }

        for channel in 0..<2 {
            for index in 0..<frames {
                let fade = min(1, Double(frames - index) / rate / 0.65)
                channels[channel][index] = Float(0.92 * fade * tanh(Double(channels[channel][index])))
            }
        }
        try Task.checkCancellation()
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate,
            AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false]
        let file = try AVAudioFile(forWriting: url, settings: settings)
        try file.write(from: buffer)
    }
}
