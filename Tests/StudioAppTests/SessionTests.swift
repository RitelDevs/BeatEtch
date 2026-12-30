import AVFoundation
import Foundation
import XCTest
import StudioCore
@testable import StudioApp

final class SessionTests: XCTestCase {
    @MainActor
    func testPreviewIsNonDestructiveAndWritesOneUndoStep() async throws {
        let studio = Studio()
        await studio.openDemo()
        defer { studio.closeSession() }
        for _ in 0..<500 where studio.isAnalyzing { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(studio.analysis?.suggestedBPM, 128)
        let original = studio.project
        studio.setLoop(from: 4, to: 2)
        XCTAssertEqual(studio.loopRange, 2..<4)
        studio.previewPhrase()
        XCTAssertFalse(studio.draftNotes.isEmpty)
        XCTAssertTrue(studio.visibleNotes.allSatisfy { !(2..<4).contains($0.start) })
        studio.addNote(at: 3, x: 0.6)
        studio.updateMetadata { $0.title = "Blocked" }
        studio.toggleRecording()
        XCTAssertFalse(studio.isRecording)
        studio.shape = .wave
        studio.density = .dense
        XCTAssertEqual(studio.project, original)
        let preview = studio.visibleNotes + studio.draftNotes
        XCTAssertEqual(studio.notes(in: 2...4), preview.filter { $0.start <= 4 && $0.start + $0.duration >= 2 })
        XCTAssertEqual(Array(IteratorSequence(studio.playbackNotes(in: 2..<4))), studio.draftNotes)
        XCTAssertEqual(studio.draftIDs, Set(studio.draftNotes.map(\.id)))
        XCTAssertFalse(studio.dirty)
        studio.discardPhrase()
        XCTAssertEqual(studio.visibleNotes, original.notes)
        XCTAssertEqual(studio.notes(in: 0...studio.duration), original.notes)
        XCTAssertTrue(studio.draftIDs.isEmpty)
        XCTAssertFalse(studio.canUndo)
        studio.previewPhrase()
        let expected = studio.visibleNotes + studio.draftNotes
        studio.applyPhrase()
        XCTAssertEqual(studio.project.notes, expected)
        XCTAssertEqual(studio.notes(in: 0...studio.duration), expected)
        XCTAssertTrue(studio.draftIDs.isEmpty)
        XCTAssertTrue(studio.dirty)
        studio.undo()
        XCTAssertEqual(studio.project, original)
        XCTAssertEqual(studio.notes(in: 0...studio.duration), original.notes)
        XCTAssertFalse(studio.dirty)
        studio.redo()
        XCTAssertEqual(studio.project.notes, expected)
    }

    @MainActor
    func testDemoAndAsyncAnalysisDoNotLeakAcrossProjects() async throws {
        let studio = Studio()
        await studio.openDemo()
        XCTAssertTrue(studio.isDemo)
        studio.toggleLoop()
        studio.newProject()
        try await Task.sleep(nanoseconds: 80_000_000)
        XCTAssertNil(studio.analysis)
        XCTAssertNil(studio.loopRange)
        XCTAssertFalse(studio.isAnalyzing || studio.isDemo || studio.hasAudio)
        XCTAssertEqual(studio.project, ChartProject())
    }

    @MainActor
    func testEditingValidationAndHistory() async throws {
        let studio = Studio()
        studio.subdivision = 4
        studio.addNote(at: 0.26, x: 0.7)
        XCTAssertEqual(studio.project.notes.first?.start, 0.25)
        studio.updateMetadata { $0.bpm = 0 }
        XCTAssertEqual(studio.project.bpm, 120)
        studio.deleteSelected(); XCTAssertTrue(studio.project.notes.isEmpty)
        studio.undo(); XCTAssertEqual(studio.project.notes.count, 1)
        studio.undo(); XCTAssertFalse(studio.dirty)
        studio.redo(); XCTAssertEqual(studio.project.notes.count, 1)
    }

    @MainActor
    func testAudioSessionRecordUndoAndPortableReopen() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        let audio = root.appendingPathComponent("source.wav")
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1))
        do {
            let f = try AVAudioFile(forWriting: audio, settings: format.settings)
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 88200))
            buffer.frameLength = buffer.frameCapacity
            memset(buffer.floatChannelData![0], 0, Int(buffer.frameLength) * MemoryLayout<Float>.stride)
            try f.write(from: buffer)
        }
        let studio = Studio()
        try studio.loadAudio(audio); studio.subdivision = 0
        XCTAssertEqual(studio.duration, 2, accuracy: 0.02)
        studio.seek(0.5); studio.toggleRecording()
        guard studio.isRecording else { XCTFail(studio.status); return }
        defer { studio.stop() }
        try await Task.sleep(nanoseconds: 180_000_000)
        let t = ProcessInfo.processInfo.systemUptime
        let point = CGPoint(x: 0.3, y: 0.6)
        studio.touchBegan(43, point, t); studio.touchBegan(42, point, t + 0.02)
        studio.touchEnded(42, point, t + 0.05); studio.touchEnded(43, point, t + 0.4)
        XCTAssertEqual(studio.notes(in: 0...2).map(\.kind), [.tap, .hold])
        XCTAssertEqual(Array(IteratorSequence(studio.playbackNotes(in: 0..<2))).map(\.kind), [.hold, .tap])
        studio.touchBegan(80, point, t); studio.cancelTouches(); studio.touchEnded(80, point, t + 0.3)
        studio.stop()
        XCTAssertEqual(studio.project.notes.map(\.kind), [.tap, .hold])
        let start = try XCTUnwrap(studio.project.notes.first?.start)
        XCTAssertGreaterThan(start, 0.5)
        let take = studio.project
        studio.undo(); XCTAssertTrue(studio.project.notes.isEmpty)
        studio.redo(); XCTAssertEqual(studio.project, take)
        let doc = root.appendingPathComponent("demo.tbstudio")
        try ProjectStore.write(take, audioURL: audio, audioName: "source.wav", to: doc)
        try fm.removeItem(at: audio)
        let reopened = Studio()
        reopened.openURL(doc)
        XCTAssertTrue(reopened.hasAudio); XCTAssertEqual(reopened.project, take)
        XCTAssertEqual(reopened.notes(in: 0...2), take.notes)
        XCTAssertFalse(reopened.dirty)
        let loaded = try ProjectStore.read(from: doc)
        try PEZExporter.export(project: loaded.project, audioURL: XCTUnwrap(loaded.audioURL),
                               destination: root.appendingPathComponent("demo.pez"))
    }
}
