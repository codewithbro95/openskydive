import AVFoundation
import Accelerate
import Foundation
import Speech

@MainActor
final class Dictation {
    static var authorized: Bool {
        SFSpeechRecognizer.authorizationStatus() == .authorized &&
            AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
    }

    private let engine = AVAudioEngine()
    private var recognition: SFSpeechRecognitionTask?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var tapInstalled = false
    private var generation = UUID()

    func start(locale: Locale, update: @escaping @MainActor (String) -> Void,
               level: @escaping @MainActor (Double) -> Void,
               finish: @escaping @MainActor (Error?) -> Void) async throws {
        let authorized = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
        try Task.checkCancellation()
        guard authorized == .authorized, await AVCaptureDevice.requestAccess(for: .audio) else {
            throw SkydiveError.voiceUnavailable("Allow Microphone and Speech Recognition in System Settings.")
        }
        try Task.checkCancellation()
        let locales = [locale, Locale(identifier: "en-US")]
        guard let recognizer = locales.compactMap({ SFSpeechRecognizer(locale: $0) })
            .first(where: { $0.supportsOnDeviceRecognition && $0.isAvailable }) else {
            throw SkydiveError.voiceUnavailable("On-device speech is unavailable. Check Dictation in macOS Settings.")
        }
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate > 0 else {
            throw SkydiveError.voiceUnavailable("Connect an audio input to use dictation.")
        }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        request.contextualStrings = ["Open Skydive", "Calculator", "TextEdit", "Chrome", "Gmail"]
        self.request = request
        let token = UUID()
        generation = token
        let tap = SpeechTap(request: request) { [weak self] value in
            guard self?.generation == token else { return }
            level(value)
        }
        input.installTap(onBus: 0, bufferSize: 1024, format: format, block: tap.append)
        tapInstalled = true
        recognition = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let done = result?.isFinal == true || error != nil
            Task { @MainActor in
                guard let self, self.generation == token else { return }
                if let text { update(text) }
                if done {
                    self.stop()
                    finish(error)
                }
            }
        }
        do {
            engine.prepare()
            try engine.start()
        } catch {
            stop()
            throw error
        }
    }

    func stop() {
        generation = UUID()
        if tapInstalled {
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
        request?.endAudio()
        recognition?.cancel()
        recognition = nil
        request = nil
    }
}

/// The input tap is serial. Coalesce levels here so the main thread only
/// receives a small envelope, never a copy of the user's audio.
private final class SpeechTap {
    private let request: SFSpeechAudioBufferRecognitionRequest
    private let level: @MainActor (Double) -> Void
    private var peak: Float = 0
    private var lastUpdate = ContinuousClock.now

    init(request: SFSpeechAudioBufferRecognitionRequest, level: @escaping @MainActor (Double) -> Void) {
        self.request = request
        self.level = level
    }

    func append(_ buffer: AVAudioPCMBuffer, _ time: AVAudioTime) {
        request.append(buffer)
        guard let data = buffer.floatChannelData, buffer.frameLength > 0 else { return }
        var rms: Float = 0
        vDSP_rmsqv(data[0], 1, &rms, vDSP_Length(buffer.frameLength))
        peak = max(peak, rms)
        let now = ContinuousClock.now
        guard lastUpdate.duration(to: now) >= .milliseconds(64) else { return }
        let value = min(1, max(0, (Double(peak) - 0.006) * 13))
        lastUpdate = now
        peak = 0
        Task { @MainActor [level] in level(value) }
    }
}
