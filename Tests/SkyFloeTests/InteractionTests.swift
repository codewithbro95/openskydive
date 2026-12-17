import AVFoundation
import XCTest
import SwiftUI
@testable import SkyFloe

final class InteractionTests: XCTestCase {
    private func point(_ x: CGFloat, _ y: CGFloat = 0) -> CGPoint { CGPoint(x: x, y: y) }

    @MainActor
    func testPointerRendersWithRoomForGlow() async throws {
        let view = AgentCursor(pressed: false)
            .frame(width: 155, height: 110)
            .background(Color(red: 0.05, green: 0.07, blue: 0.09))
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        let image = try XCTUnwrap(renderer.cgImage)
        XCTAssertEqual(image.width, 310)
        XCTAssertEqual(image.height, 220)
        if let file = ProcessInfo.processInfo.environment["SKYFLOE_CURSOR_PREVIEW"] {
            let png = try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
            try png.write(to: URL(fileURLWithPath: file))
        }
    }

    func testSmallMotionStraightSweepAndSlowTurnsAreNotWiggles() {
        var pointer = PointerGesture(at: .zero, time: 0)
        XCTAssertEqual(pointer.move(to: point(3, 4), time: 0.02), .ignore)
        XCTAssertEqual(pointer.move(to: point(14), time: 0.04), .ignore)
        XCTAssertEqual(pointer.move(to: point(290), time: 0.06), .ignore)
        XCTAssertEqual(pointer.move(to: point(520), time: 0.1), .ignore)
        XCTAssertEqual(pointer.move(to: point(380), time: 0.6), .ignore)
        XCTAssertEqual(pointer.move(to: point(510), time: 1.2), .ignore)
    }

    func testQuickReversalsTakeOverInAnyDirection() {
        for delta in [point(60), point(0, -55), point(-30, 40)] {
            var pointer = PointerGesture(at: .zero, time: 0)
            XCTAssertEqual(pointer.move(to: delta, time: 0.05), .ignore)
            XCTAssertEqual(pointer.move(to: .zero, time: 0.11), .ignore)
            XCTAssertEqual(pointer.move(to: delta, time: 0.17), .takeOver)
        }
    }

    func testShakeRequiresFastTravelNotJitterOrNormalCorrections() {
        var slow = PointerGesture(at: .zero, time: 0)
        for (index, x) in [60, 0, 60, 0, 60].enumerated() {
            XCTAssertEqual(slow.move(to: point(CGFloat(x)), time: Double(index + 1) * 0.12), .ignore)
        }
        var jitter = PointerGesture(at: .zero, time: 0)
        for index in 1...100 {
            XCTAssertEqual(jitter.move(to: point(index.isMultiple(of: 2) ? 5 : -5), time: Double(index) * 0.002), .ignore)
        }
        var fast = PointerGesture(at: .zero, time: 0)
        let travel = Array(stride(from: 6, through: 60, by: 6)) + Array(stride(from: 54, through: 0, by: -6)) + Array(stride(from: 6, through: 60, by: 6))
        var result = PointerGesture.Result.ignore
        for (index, x) in travel.enumerated() {
            result = fast.move(to: point(CGFloat(x)), time: Double(index + 1) * 0.005)
            if result == .takeOver { break }
        }
        XCTAssertEqual(result, .takeOver, "High polling rate must not dilute an intentional shake")
    }

    @MainActor
    func testSmallTalkRepliesWithoutModelOrDesktopAccess() async throws {
        let session = Session()
        defer { session.stop() }
        session.debug.enabled = true
        for phrase in ["Hey, how you doing?", "Hello!", "Thanks!"] {
            session.receive(phrase)
            try await Task.sleep(for: .milliseconds(35))
            XCTAssertNotNil(session.note)
            XCTAssertEqual(session.phase, .idle)
            XCTAssertFalse(session.takeover.pending)
        }
        XCTAssertFalse(session.debug.entries.contains { [.request, .screen, .action, .model].contains($0.kind) })
    }

    @MainActor
    func testPromptHoldsInputAndNoResumesTheSameTask() async throws {
        let session = Session()
        session.beginActing()
        XCTAssertEqual(session.phase.rawValue, "Acting")
        session.takeover.pause()
        XCTAssertEqual(session.phase, .takeover)
        var actions = [Int]()
        let work = Task { @MainActor in
            try await session.takeover.checkpoint()
            actions.append(1)
        }
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertTrue(actions.isEmpty)
        session.receive("Maybe")
        XCTAssertTrue(session.takeover.pending)
        session.receive("No, keep going.")
        try await work.value
        XCTAssertEqual(session.phase, .acting)
        XCTAssertEqual(actions, [1])
        session.takeover.pause()
        session.receive("Yes")
        XCTAssertFalse(session.takeover.pending)
        XCTAssertEqual(session.phase, .idle)
        session.stop()
    }

    @MainActor
    func testVoiceAnswersReleaseOrCancelPendingSessionWithoutRedispatch() async throws {
        let session = Session()
        defer { session.stop() }
        session.receive("Can you hear me?")
        session.takeover.pause()
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertNil(session.note)
        session.receive("No.")
        try await Task.sleep(for: .milliseconds(70))
        XCTAssertEqual(session.note, "Yes, I can hear you.")
        session.receive("Can you hear me?")
        session.takeover.pause()
        try await Task.sleep(for: .milliseconds(50))
        session.receive("Yes, please.")
        try await Task.sleep(for: .milliseconds(70))
        XCTAssertEqual(session.note, "You’re in control.")
        XCTAssertEqual(session.phase, .idle)
    }

    @MainActor
    func testCancelledWaitCannotPostAnAction() async throws {
        let gate = Takeover()
        gate.pause()
        let work = Task { @MainActor in try await gate.checkpoint() }
        try await Task.sleep(for: .milliseconds(15))
        work.cancel()
        gate.end()
        do { try await work.value; XCTFail("Cancelled work continued") }
        catch is CancellationError {}
        gate.resume(at: .zero, time: 1)
        XCTAssertEqual(gate.move(to: point(60), time: 1.05), .ignore)
        XCTAssertEqual(gate.move(to: point(0), time: 1.11), .ignore)
        XCTAssertEqual(gate.move(to: point(60), time: 1.17), .takeOver)
    }

    @MainActor
    func testLogPayloadAndPrivacyControls() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let log = DebugLog(defaults: defaults)
        #if DEBUG
        XCTAssertTrue(log.enabled)
        #endif
        log.enabled = true
        let payload: [String: Any] = [
            "model": "qwen3-vl:2b-instruct",
            "messages": [["content": "Find the button. password=hunter2", "images": ["never-print-this"]]]
        ]
        let id = log.begin("POST /api/chat", payload: payload, imageBytes: 123)
        XCTAssertNotNil(log.waitingSince)
        XCTAssertTrue(log.text.contains("Find the button."))
        XCTAssertTrue(log.text.contains("123 bytes"))
        XCTAssertFalse(log.text.contains("never-print-this"))
        XCTAssertFalse(log.text.contains("hunter2"))
        log.finish(id, summary: "Found", detail: nil)
        XCTAssertTrue(log.text.contains("Found"))
        XCTAssertNil(log.waitingSince)
        for i in 0..<130 { log.record(.action, "click \(i)") }
        XCTAssertEqual(log.entries.count, 100)
        XCTAssertEqual(log.entries.first?.summary, "click 30")
        let outstanding = log.begin("POST", payload: payload, imageBytes: 123)
        log.enabled = false
        log.finish(outstanding, summary: "Hidden", detail: nil)
        log.record(.command, "Ignored")
        XCTAssertTrue(log.entries.isEmpty)
        XCTAssertNil(log.waitingSince)
        XCTAssertFalse(DebugLog(defaults: defaults).enabled)
    }

    func testNoiseIsRemovedBeforeRecognitionAndQuietModeIsAdjustable() throws {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1))
        func filtered(_ levels: [Float], pickup: VoicePickup) throws -> [Float] {
            var received = [Float]()
            let gate = SpeechGate(pickup)
            for level in levels {
                let audio = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 320))
                audio.frameLength = 320
                let samples = try XCTUnwrap(audio.floatChannelData?[0])
                samples.initialize(repeating: level, count: 320)
                gate.append(audio, rms: level) { received.append($0.floatChannelData![0][0]) }
            }
            return received
        }
        let far = [Float](repeating: 0.006, count: 50)
        let singleTap = far + [0.12] + far
        let muted = try filtered(singleTap, pickup: .nearby)
        XCTAssertTrue(muted.count > 80)
        XCTAssertTrue(muted.allSatisfy { $0 == 0 })
        let nearby = far + [Float](repeating: 0.021, count: 20) + far
        let normal = try filtered(nearby, pickup: .nearby)
        XCTAssertTrue(normal.contains(0.021))
        XCTAssertEqual(normal.last, 0)
        XCTAssertTrue(try filtered(nearby, pickup: .close).allSatisfy { $0 == 0 })
        XCTAssertTrue(try filtered(far, pickup: .quiet).contains(0.006))
    }
}
