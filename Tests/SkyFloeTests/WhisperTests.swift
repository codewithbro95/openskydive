import AVFoundation
import XCTest
@testable import SkyFloe

final class WhisperTests: XCTestCase {
    func testInstalledWhisperModels() async throws {
        guard let fixture = ProcessInfo.processInfo.environment["SKYFLOE_SPEECH_FIXTURE"],
              SpeechModel.turbo.installed, SpeechModel.base.installed else { throw XCTSkip("Set up Whisper models and speech fixture.") }
        var cases = [(fixture, ["5", "3"])]
        if let more = ProcessInfo.processInfo.environment["SKYFLOE_SPEECH_NAVIGATION"] {
            cases.append((more, ["safari", "youtube", "piano lessons"]))
        }
        if let more = ProcessInfo.processInfo.environment["SKYFLOE_SPEECH_SETTINGS"] {
            cases.append((more, ["system settings", "microphone permissions"]))
        }
        for model in [SpeechModel.base, .small, .turbo] where model.installed {
            let decoder = WhisperDecoder.shared
            try await decoder.load(model)
            for (file, required) in cases {
                let samples = try Self.audio(file)
                for _ in 0..<2 {
                    let start = ContinuousClock.now
                    let result = try await decoder.transcribe(samples, model: model, language: "en")
                    print("\(model.rawValue) · \(start.duration(to: .now)) · \(result)")
                    if file == fixture { XCTAssertTrue(SpokenIntent.mathRequest(result), result) }
                    else { for word in required { XCTAssertTrue(result.localizedCaseInsensitiveContains(word), result) } }
                }
            }
            await decoder.unload()
        }
    }

    @MainActor
    func testStreamingTurns() async throws {
        guard let navigation = ProcessInfo.processInfo.environment["SKYFLOE_SPEECH_NAVIGATION"],
              let second = ProcessInfo.processInfo.environment["SKYFLOE_SPEECH_FIXTURE"], SpeechModel.small.installed
        else { throw XCTSkip("Set up Whisper Small and the speech fixtures.") }
        var updates = [String]()
        let stream = WhisperStream(model: .small, locale: Locale(identifier: "en-US"),
                                   update: { updates.append($0) }, failure: { XCTFail($0.localizedDescription) })
        defer { stream.stop() }
        addTeardownBlock { await WhisperDecoder.shared.unload() }
        try await WhisperDecoder.shared.load(.small)
        let samples = try Self.audio(navigation)
        for offset in stride(from: 0, to: samples.count, by: 512) {
            stream.ingest(Array(samples[offset..<min(offset + 512, samples.count)]))
            try await Task.sleep(for: .milliseconds(32))
        }
        await stream.flush()
        XCTAssertGreaterThan(updates.count, 1)
        let final = try XCTUnwrap(updates.last)
        XCTAssertTrue(final.localizedCaseInsensitiveContains("piano lessons"), final)
        XCTAssertTrue(updates.dropLast().contains { $0.localizedCaseInsensitiveContains("safari") })
        stream.commit()
        updates.removeAll()
        stream.ingest(Array(repeating: 0, count: 16_000))
        await stream.flush()
        XCTAssertTrue(updates.isEmpty)
        stream.ingest(try Self.audio(second))
        await stream.flush()
        XCTAssertEqual(updates.count, 1)
        XCTAssertTrue(SpokenIntent.mathRequest(try XCTUnwrap(updates.last)))
        stream.stop()
        stream.ingest(samples)
        await stream.flush()
        XCTAssertEqual(updates.count, 1)
    }

    static func audio(_ fixture: String) throws -> [Float] {
        let file = try AVAudioFile(forReading: URL(fileURLWithPath: fixture))
        let input = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: input)
        let mono = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1))
        let converter = try SpeechAudio(input: input.format, channel: 1, output: mono)
        let audio = try XCTUnwrap(try converter.convert(input)?.audio)
        var samples = Array(UnsafeBufferPointer(start: audio.floatChannelData![0], count: Int(audio.frameLength)))
        samples += Array(repeating: 0, count: 4800)
        return samples
    }
}
