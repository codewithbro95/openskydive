import AVFoundation
import Speech
import XCTest
@testable import SkyFloe

@MainActor
private final class FakeInput: SpeechInput {
    var update: (@MainActor (String) -> Void)?
    var level: (@MainActor (Float) -> Void)?
    var finish: (@MainActor (Error?) -> Void)?
    var commits = 0

    func start(locale: Locale, microphone: Microphone, channel: Int,
               update: @escaping @MainActor (String) -> Void,
               level: @escaping @MainActor (Float) -> Void,
               finish: @escaping @MainActor (Error?) -> Void) async throws -> String {
        self.update = update
        self.level = level
        self.finish = finish
        return "Test"
    }

    var onFlush: (() async -> Void)?
    func flush() async { await onFlush?() }
    func commit() -> Bool { commits += 1; return true }
    func stop() {}
}

final class SpeechTests: XCTestCase {
    private static let usb = Microphone(id: "fixture", name: "Vocaster One USB", device: 42, channels: 10)

    @MainActor
    private func testInput(_ input: FakeInput, _ defaults: UserDefaults) async throws -> VoiceInput {
        let voice = VoiceInput(recognizer: input, defaults: defaults, microphones: { [Self.usb] })
        voice.deviceID = Self.usb.id
        voice.start()
        for _ in 0..<20 where input.level == nil { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertFalse(voice.active, "Wait for the first microphone buffer")
        input.level?(0)
        XCTAssertTrue(voice.active)
        return voice
    }

    @MainActor
    func testCaptionsShowPartialCorrectionsThenCommitOnce() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let input = FakeInput()
        let voice = try await testInput(input, defaults)
        defer { voice.stop() }
        var commands = [String]()
        voice.onUtterance = { commands.append($0) }
        XCTAssertEqual(voice.channel, 5)
        XCTAssertTrue(voice.showCaptions)
        input.level?(0.03)
        XCTAssertTrue(voice.hearing)
        input.update?("Open cal")
        XCTAssertEqual(voice.caption, "Open cal")
        input.update?("Open Calculator")
        XCTAssertEqual(voice.caption, "Open Calculator")
        try await Task.sleep(for: .milliseconds(750))
        XCTAssertEqual(commands, ["Open Calculator"])
        XCTAssertTrue(voice.transcript.isEmpty)
        XCTAssertFalse(voice.hearing)
        XCTAssertEqual(voice.caption, "Open Calculator")
        voice.showCaptions = false
        XCTAssertEqual(voice.caption, "")
        XCTAssertFalse(VoiceInput(defaults: defaults).showCaptions)
        input.update?("Five times three")
        XCTAssertEqual(voice.caption, "")
        try await Task.sleep(for: .milliseconds(750))
        XCTAssertEqual(commands, ["Open Calculator", "Five times three"])
        XCTAssertEqual(input.commits, 2)
        voice.showCaptions = true
        input.update?("This must not run")
        voice.stop()
        input.update?("Stale callback")
        XCTAssertEqual(voice.caption, "")
        XCTAssertEqual(commands.count, 2)
    }

    @MainActor
    func testSpeechActuallyReachesTheSessionAndChangesStatus() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let input = FakeInput()
        let voice = try await testInput(input, defaults)
        let session = Session(voice: voice)
        defer { session.stop() }
        XCTAssertEqual(session.phase, .listening)
        input.level?(0.05)
        XCTAssertEqual(session.phase, .transcribing)
        input.update?("Can you hear me")
        input.onFlush = { input.update?("Can you hear me?") }
        try await Task.sleep(for: .milliseconds(1010))
        XCTAssertEqual(session.phase, .thinking)
        XCTAssertEqual(voice.caption, "Can you hear me?")
        XCTAssertEqual(session.note, "Yes, I can hear you.")
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(session.phase, .listening)
        input.update?("Stop listening")
        XCTAssertEqual(session.phase, .idle)
        XCTAssertEqual(voice.caption, "")
        input.onFlush = nil
    }

    func testSegmentsReplaceGuessesAndIgnoreLateFinals() {
        var segments = SpeechSegments()
        XCTAssertEqual(segments.update(start: 0, end: 1, text: "Open car"), "Open car")
        XCTAssertEqual(segments.update(start: 0, end: 2, text: "Open Calculator"), "Open Calculator")
        XCTAssertEqual(segments.update(start: 2, end: 3, text: " please."), "Open Calculator please.")
        segments.commit()
        XCTAssertNil(segments.update(start: 0, end: 3.2, text: "Open Calculator please."))
        XCTAssertNil(segments.update(start: 3.1, end: 3.2, text: "-."))
        XCTAssertEqual(segments.update(start: 3.3, end: 4.2, text: "Five times three"), "Five times three")
    }

    func testTenChannelInterfaceIgnoresLoopbackAndMetersOnlyTheMic() throws {
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channelLayout: try XCTUnwrap(AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_DiscreteInOrder | 10)))
        let mono = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1))
        let converter = try SpeechAudio(input: format, channel: Self.usb.defaultChannel, output: mono)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4800))
        buffer.frameLength = 4800
        let data = try XCTUnwrap(buffer.floatChannelData)
        for c in 0..<10 { data[c].initialize(repeating: c == 6 ? 0.9 : 0, count: 4800) }
        let silent = try XCTUnwrap(converter.convert(buffer))
        XCTAssertEqual(silent.rms, 0)
        data[4].initialize(repeating: 0.02, count: 4800)
        let frame = try XCTUnwrap(converter.convert(buffer))
        XCTAssertEqual(frame.rms, 0.02, accuracy: 0.0001)
        XCTAssertEqual(frame.audio.format.channelCount, 1)
        XCTAssertEqual(frame.audio.format.sampleRate, 16_000)
        XCTAssertThrowsError(try SpeechAudio(input: format, channel: 11, output: mono))
    }

    @MainActor
    func testLocalSpeechFromTenChannelAudio() async throws {
        guard #available(macOS 26, *),
              let path = ProcessInfo.processInfo.environment["SKYFLOE_SPEECH_FIXTURE"] else {
            throw XCTSkip("Set SKYFLOE_SPEECH_FIXTURE to the spoken 5 × 3 clip on macOS 26+.")
        }
        let installed = await SpeechStream.installed(for: Locale(identifier: "en-US"))
        let analyzer = try XCTUnwrap(installed, "Install the local English speech model")
        defer { analyzer.stop() }
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let input = FakeInput()
        let voice = try await testInput(input, defaults)
        defer { voice.stop() }
        var commands = [String]()
        input.onFlush = { await analyzer.flush() }
        voice.onUtterance = { command in
            commands.append(command)
            analyzer.commit()
        }
        var captions = [String]()
        let format = try await analyzer.start { text in
            input.update?(text)
            captions.append(voice.caption)
        } failure: { error in XCTFail(error.localizedDescription) }
        let file = try AVAudioFile(forReading: URL(fileURLWithPath: path))
        let fileBuffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: fileBuffer)
        let usbFormat = AVAudioFormat(standardFormatWithSampleRate: 48_000, channelLayout: try XCTUnwrap(AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_DiscreteInOrder | 10)))
        let converter = try SpeechAudio(input: usbFormat, channel: voice.channel, output: format)
        let samples = try XCTUnwrap(fileBuffer.floatChannelData?[0])
        let frames = 2400
        let sourceRate = file.processingFormat.sampleRate / usbFormat.sampleRate
        let chunks = Int(Double(file.length) / sourceRate) / frames + 1
        for turn in 1...2 {
            for i in 0..<(chunks + 50) {
                let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: usbFormat, frameCapacity: AVAudioFrameCount(frames)))
                buffer.frameLength = AVAudioFrameCount(frames)
                let channels = try XCTUnwrap(buffer.floatChannelData)
                for c in 0..<10 { channels[c].initialize(repeating: 0, count: frames) }
                for j in 0..<frames {
                    let k = Int(Double(frames * i + j) * sourceRate)
                    if k < Int(file.length) { channels[4][j] = samples[k] }
                }
                let frame = try XCTUnwrap(converter.convert(buffer))
                input.level?(frame.rms)
                analyzer.continuation.yield(AnalyzerInput(buffer: frame.audio))
                try await Task.sleep(for: .milliseconds(50))
            }
            XCTAssertEqual(commands.count, turn, "Delivered \(commands), captions \(captions)")
        }
        try await analyzer.finish()
        print("Speech test: \(captions.count) incremental captions, \(commands)")
        XCTAssertGreaterThan(captions.count, commands.count)
        XCTAssertEqual(commands.count, 2)
        for command in commands {
            XCTAssertEqual(CalculatorRequest(command)?.buttons, ["All Clear", "5", "Multiply", "3", "Equals"])
        }
    }
}
