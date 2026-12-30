import AVFoundation
import StudioCore

@MainActor
final class NoteMonitor {
    private struct Voice {
        let player: AVAudioPlayer
        var busyUntil = 0.0
    }

    private var voices: [NoteKind: [Voice]] = [:]
    // Cursors share the indexed snapshot. A waiting Tap never blocks another kind.
    private var upcoming: [NoteKind: IndexedChart.Cursor] = [:]

    func prepare() throws {
        guard voices.isEmpty else { return }
        var pool: [NoteKind: [Voice]] = [:]
        for kind in NoteKind.allCases {
            let sound = Self.sound(kind)
            for _ in 0..<2 {
                let player = try AVAudioPlayer(data: sound)
                guard player.prepareToPlay() else { throw CocoaError(.fileReadUnknown) }
                pool[kind, default: []].append(Voice(player: player))
            }
        }
        voices = pool
    }

    func reset(notes: IndexedChart.Cursor? = nil) {
        for kind in NoteKind.allCases {
            for index in voices[kind]?.indices ?? 0..<0 {
                guard let voice = voices[kind]?[index], voice.busyUntil > 0 else { continue }
                voice.player.pause()
                voices[kind]?[index].busyUntil = 0
            }
        }
        upcoming.removeAll(keepingCapacity: true)
        if let notes {
            for kind in NoteKind.allCases { upcoming[kind] = notes }
        }
    }

    func schedule(now: Double, songStart: Double, deviceStart: Double) {
        guard !upcoming.isEmpty else { return }
        for kind in NoteKind.allCases {
            guard var cursor = upcoming[kind] else { continue }
            let deviceEnd = deviceStart + (cursor.limit - songStart)
            while let note = cursor.first {
                let instant = deviceStart + (note.start - songStart)
                // Check the horizon before filtering by kind, even for a single-kind chart.
                guard instant <= now + 0.1 else { break }
                guard note.kind == kind, instant >= now - 0.035 - songTimeTolerance else {
                    _ = cursor.next()
                    continue
                }
                let index = voices[kind]?.firstIndex { $0.busyUntil <= now + songTimeTolerance }
                // Retry only if a voice can become free by this head's target time.
                if index == nil, voices[kind]?.contains(where: { $0.busyUntil <= instant + songTimeTolerance }) == true {
                    break
                }
                _ = cursor.next()
                guard let index, let player = voices[kind]?[index].player else { continue }
                let start = max(instant, player.deviceCurrentTime + 0.003)
                guard start < deviceEnd else { continue }
                player.pan = Float(note.x - 0.5)
                player.currentTime = 0
                if player.play(atTime: start) { voices[kind]?[index].busyUntil = start + player.duration }
            }
            upcoming[kind] = cursor.first == nil ? nil : cursor
        }
    }

    private static func sound(_ kind: NoteKind) -> Data {
        let frequency: Double
        switch kind {
        case .tap: frequency = 1320
        case .hold: frequency = 880
        case .flick: frequency = 1760
        case .drag: frequency = 1100
        }
        let rate = 24_000, frames = 1200
        var wave = Data("RIFF".utf8)
        func append<Value: FixedWidthInteger>(_ value: Value) {
            withUnsafeBytes(of: value.littleEndian) { wave.append(contentsOf: $0) }
        }
        append(UInt32(36 + frames * 2)); wave.append(contentsOf: "WAVEfmt ".utf8)
        append(UInt32(16)); append(UInt16(1)); append(UInt16(1))
        append(UInt32(rate)); append(UInt32(rate * 2)); append(UInt16(2)); append(UInt16(16))
        wave.append(contentsOf: "data".utf8); append(UInt32(frames * 2))
        for frame in 0..<frames {
            let time = Double(frame) / Double(rate)
            let phase = 2 * Double.pi * frequency * time
            let attack = min(1, time * 1600)
            let tone = sin(phase) + 0.36 * sin(phase * 2.15)
            append(Int16(6800 * tone * attack * exp(-125 * time)))
        }
        return wave
    }
}
