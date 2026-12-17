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
    var backend = "Test"
    var onCommit: (() -> Void)?

    func start(locale: Locale, microphone: Microphone, channel: Int, pickup: VoicePickup,
               update: @escaping @MainActor (String) -> Void,
               level: @escaping @MainActor (Float, Bool) -> Void,
               finish: @escaping @MainActor (Error?) -> Void) async throws -> String {
        self.update = update
        self.level = { level($0, $0 >= pickup.threshold) }
        self.finish = finish
        return backend
    }

    var onFlush: (() async -> Void)?
    func flush() async { await onFlush?() }
    func commit() -> Bool { commits += 1; onCommit?(); return true }
    func stop() {}
}

final class SpeechTests: XCTestCase {
    @MainActor
    func testStreamingStartsCompleteClausesOnceAndKeepsListening() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let input = FakeInput()
        let voice = try await testInput(input, defaults)
        defer { voice.stop() }
        var commands = [String]()
        voice.onPrefix = { commands.append($0) }
        voice.onUtterance = { commands.append($0) }
        input.update?("Open Saf")
        input.update?("Open Safari and then")
        XCTAssertEqual(commands, [])
        input.update?("Open Safari and then go to You")
        XCTAssertEqual(commands, ["Open Safari"])
        input.update?("Open Safari and then go to YouTube and search for piano")
        input.update?("Open Safari, and then go to YouTube and search for piano lessons")
        XCTAssertEqual(commands, ["Open Safari", "go to YouTube"])
        XCTAssertTrue(voice.hearing)
        try await Task.sleep(for: .milliseconds(1050))
        XCTAssertEqual(commands, ["Open Safari", "go to YouTube", "search for piano lessons"])
        XCTAssertEqual(input.commits, 1)
        XCTAssertTrue(voice.active)
    }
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
        XCTAssertEqual(session.phase, .listening, "A local greeting never waits for a model")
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
    func testWhisperGateToOrderedVoiceCommands() async throws {
        guard let file = ProcessInfo.processInfo.environment["SKYFLOE_SPEECH_NAVIGATION"], SpeechModel.small.installed
        else { throw XCTSkip("Set up Whisper Small and the spoken navigation clip.") }
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let input = FakeInput()
        input.backend = SpeechModel.small.rawValue
        let voice = try await testInput(input, defaults)
        var commands = [String]()
        var partials = [String]()
        let stream = WhisperStream(model: .small, locale: Locale(identifier: "en-US"), update: { text in
            partials.append(text)
            input.update?(text)
        }, failure: { XCTFail($0.localizedDescription) })
        defer { stream.stop(); voice.stop() }
        addTeardownBlock { await WhisperDecoder.shared.unload() }
        try await WhisperDecoder.shared.load(.small)
        input.onFlush = { await stream.flush() }
        input.onCommit = { stream.commit() }
        voice.onPrefix = { commands.append(SpokenIntent.clean($0)) }
        voice.onUtterance = { commands.append(SpokenIntent.clean($0)) }
        let gate = SpeechGate(.nearby)
        let mono = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1))
        let audio = try WhisperTests.audio(file) + Array(repeating: Float(0), count: 24_000)
        let strideSize = 512
        for offset in stride(from: 0, to: audio.count, by: strideSize) {
            let frame = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: AVAudioFrameCount(strideSize)))
            let block = audio[offset..<min(audio.count, offset + strideSize)]
            frame.frameLength = AVAudioFrameCount(block.count)
            block.withUnsafeBufferPointer { frame.floatChannelData![0].update(from: $0.baseAddress!, count: block.count) }
            let rms = sqrt(block.reduce(Float(0)) { $0 + $1 * $1 } / Float(block.count))
            gate.append(frame, rms: rms, send: stream.append)
            input.level?(rms)
            try await Task.sleep(for: .milliseconds(32))
        }
        print("Whisper live sequence · \(partials) · \(commands)")
        XCTAssertEqual(commands, ["open safari", "go to youtube", "search for piano lessons"])
        XCTAssertEqual(input.commits, 1)
        XCTAssertTrue(voice.active)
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
        let gate = SpeechGate(.nearby)
        // The same sentence below the pickup threshold must never reach
        // captions or dispatch, even if the recognizer knows the phrase.
        for turn in 0...2 {
            for i in 0..<(chunks + 50) {
                let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: usbFormat, frameCapacity: AVAudioFrameCount(frames)))
                buffer.frameLength = AVAudioFrameCount(frames)
                let channels = try XCTUnwrap(buffer.floatChannelData)
                for c in 0..<10 { channels[c].initialize(repeating: 0, count: frames) }
                for j in 0..<frames {
                    let k = Int(Double(frames * i + j) * sourceRate)
                    if k < Int(file.length) { channels[4][j] = samples[k] * (turn == 0 ? 0.005 : 1) }
                }
                let frame = try XCTUnwrap(converter.convert(buffer))
                input.level?(frame.rms)
                gate.append(frame.audio, rms: frame.rms) { audio in
                    analyzer.continuation.yield(AnalyzerInput(buffer: audio))
                }
                try await Task.sleep(for: .milliseconds(50))
            }
            if turn == 0 { XCTAssertTrue(captions.isEmpty) }
            XCTAssertEqual(commands.count, turn, "Delivered \(commands), captions \(captions)")
        }
        try await analyzer.finish()
        print("Speech test: \(captions.count) incremental captions, \(commands)")
        XCTAssertGreaterThan(captions.count, commands.count)
        XCTAssertEqual(commands.count, 2)
        for command in commands {
            XCTAssertEqual(SpokenIntent.route(command), .desktop)
        }
    }
}
