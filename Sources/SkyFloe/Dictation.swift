import AVFoundation
import Foundation
import Speech

@MainActor
protocol SpeechInput: AnyObject {
    func start(locale: Locale, microphone: Microphone, channel: Int, pickup: VoicePickup,
               update: @escaping @MainActor (String) -> Void,
               level: @escaping @MainActor (Float, Bool) -> Void,
               finish: @escaping @MainActor (Error?) -> Void) async throws -> String
    func flush() async
    func commit() -> Bool
    func stop()
}

@MainActor
final class Dictation: SpeechInput {
    static var authorized: Bool {
        (SpeechModel.preferred != .apple || SFSpeechRecognizer.authorizationStatus() == .authorized) &&
            AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
    }

    private var engine: AVAudioEngine?
    private var recognizer: SFSpeechRecognizer?
    private var recognition: SFSpeechRecognitionTask?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var configurationObserver: NSObjectProtocol?
    private var generation = UUID()
    private var stopStream: (() -> Void)?
    private var flushStream: (() async -> Void)?
    private var commitStream: (() -> Void)?

    func start(locale: Locale, microphone: Microphone, channel: Int, pickup: VoicePickup,
               update: @escaping @MainActor (String) -> Void,
               level: @escaping @MainActor (Float, Bool) -> Void,
               finish: @escaping @MainActor (Error?) -> Void) async throws -> String {
        stop()
        let token = generation
        let speech = SpeechModel.preferred
        guard await AVCaptureDevice.requestAccess(for: .audio) else {
            throw SkyFloeError.voiceUnavailable("Allow Microphone in System Settings.")
        }
        if speech == .apple {
            let authorized = await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
            }
            guard authorized == .authorized else {
                throw SkyFloeError.voiceUnavailable("Allow Speech Recognition in System Settings.")
            }
            await WhisperDecoder.shared.unload()
        } else {
            try await WhisperDecoder.shared.load(speech)
        }
        try Task.checkCancellation()
        guard token == generation else { throw CancellationError() }
        let engine = AVAudioEngine()
        let input = engine.inputNode
        if microphone.device != Microphone.systemDefault { try microphone.select(on: input) }
        let format = input.outputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate > 0 else {
            throw SkyFloeError.voiceUnavailable("Connect a microphone, then tap the mic to reconnect.")
        }
        let failed: @MainActor (Error) -> Void = { [weak self] error in
            guard self?.generation == token else { return }
            finish(error)
        }
        let report: @MainActor (String) -> Void = { [weak self] text in
            guard self?.generation == token else { return }
            update(text)
        }

        // SpeechAnalyzer can keep receiving audio across turns, including
        // during inference. Use only a model already installed on this Mac.
        var tap: SpeechTap?
        var backend = "Apple Speech"
        if speech != .apple {
            guard let mono = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1) else {
                throw SkyFloeError.voiceUnavailable("Whisper needs mono audio at 16 kHz.")
            }
            let stream = WhisperStream(model: speech, locale: locale, update: report, failure: failed)
            let converter = try SpeechAudio(input: format, channel: channel, output: mono)
            tap = SpeechTap(converter: converter, pickup: pickup, level: level, failure: failed, send: stream.append)
            stopStream = { stream.stop() }
            flushStream = { await stream.flush() }
            commitStream = { stream.commit() }
            backend = speech.rawValue
        } else if #available(macOS 26, *), let stream = await SpeechStream.installed(for: locale) {
            do {
                let output = try await stream.start(update: report, failure: failed)
                try Task.checkCancellation()
                let converter = try SpeechAudio(input: format, channel: channel, output: output)
                tap = SpeechTap(converter: converter, pickup: pickup, level: level, failure: failed) { [sink = stream.continuation] audio in
                    sink.yield(AnalyzerInput(buffer: audio))
                }
                stopStream = { stream.stop() }
                flushStream = { await stream.flush() }
                commitStream = { stream.commit() }
                backend = "SpeechAnalyzer"
            } catch {
                stream.stop()
                try Task.checkCancellation()
            }
        }
        try Task.checkCancellation()
        if tap == nil {
            guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.supportsOnDeviceRecognition,
                  recognizer.isAvailable, let mono = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1) else {
                throw SkyFloeError.voiceUnavailable("On-device speech is unavailable. Check your speech language and macOS Dictation.")
            }
            let converter = try SpeechAudio(input: format, channel: channel, output: mono)
            let request = SFSpeechAudioBufferRecognitionRequest()
            request.requiresOnDeviceRecognition = true
            request.shouldReportPartialResults = true
            request.addsPunctuation = true
            request.contextualStrings = ["SkyFloe", "Calculator", "TextEdit", "Chrome", "Gmail"]
            self.recognizer = recognizer
            self.request = request
            tap = SpeechTap(converter: converter, pickup: pickup, level: level, failure: failed) { request.append($0) }
            recognition = recognizer.recognitionTask(with: request) { [weak self] result, error in
                let text = result?.bestTranscription.formattedString
                let done = result?.isFinal == true || error != nil
                Task { @MainActor in
                    guard let self, self.generation == token else { return }
                    if let text { report(text) }
                    if done && self.generation == token { finish(error) }
                }
            }
        }
        guard let tap, generation == token else { throw CancellationError() }
        self.engine = engine
        input.installTap(onBus: 0, bufferSize: 1024, format: format, block: tap.append)
        engine.prepare()
        try engine.start()
        configurationObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { _ in
            Task { @MainActor in failed(SkyFloeError.voiceUnavailable("The microphone changed.")) }
        }
        return backend
    }

    func flush() async { await flushStream?() }

    /// Return true when this recognizer can continue without an engine restart.
    func commit() -> Bool {
        guard let commitStream else { return false }
        commitStream()
        return true
    }

    func stop() {
        generation = UUID()
        if let configurationObserver { NotificationCenter.default.removeObserver(configurationObserver) }
        configurationObserver = nil
        engine?.stop()
        engine?.inputNode.removeTap(onBus: 0)
        engine = nil
        stopStream?()
        stopStream = nil
        commitStream = nil
        flushStream = nil
        request?.endAudio()
        recognition?.cancel()
        recognition = nil
        request = nil
        recognizer = nil
    }
}

private final class SpeechTap {
    private let converter: SpeechAudio
    private let gate: SpeechGate
    private let send: (AVAudioPCMBuffer) -> Void
    private let level: @MainActor (Float, Bool) -> Void
    private let failure: @MainActor (Error) -> Void
    private var peak: Float = 0
    private var passedGate = false
    private var lastUpdate = ContinuousClock.now
    private var failed = false

    init(converter: SpeechAudio, pickup: VoicePickup, level: @escaping @MainActor (Float, Bool) -> Void,
         failure: @escaping @MainActor (Error) -> Void, send: @escaping (AVAudioPCMBuffer) -> Void) {
        self.converter = converter
        self.gate = SpeechGate(pickup)
        self.level = level
        self.failure = failure
        self.send = send
    }

    func append(_ buffer: AVAudioPCMBuffer, _ time: AVAudioTime) {
        guard !failed else { return }
        do {
            guard let frame = try converter.convert(buffer) else { return }
            gate.append(frame.audio, rms: frame.rms, send: send)
            peak = max(peak, frame.rms)
            passedGate = passedGate || gate.isOpen
            let now = ContinuousClock.now
            guard lastUpdate.duration(to: now) >= .milliseconds(64) else { return }
            let value = peak
            let speech = passedGate
            passedGate = false
            lastUpdate = now
            peak = 0
            Task { @MainActor [level] in level(value, speech) }
        } catch {
            failed = true
            Task { @MainActor [failure] in failure(error) }
        }
    }
}
