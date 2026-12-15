import AVFoundation
import Foundation
import Speech

@MainActor
final class Dictation {
    private let engine = AVAudioEngine()
    private var recognition: SFSpeechRecognitionTask?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var tapInstalled = false
    private var generation = UUID()

    func start(update: @escaping @MainActor (String) -> Void,
               finish: @escaping @MainActor (Error?) -> Void) async throws {
        let authorized = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
        try Task.checkCancellation()
        guard authorized == .authorized, await AVCaptureDevice.requestAccess(for: .audio) else {
            throw SkydiveError.voiceUnavailable("Allow Microphone and Speech Recognition in System Settings.")
        }
        try Task.checkCancellation()
        guard let recognizer = SFSpeechRecognizer(locale: .current), recognizer.supportsOnDeviceRecognition,
              recognizer.isAvailable else {
            throw SkydiveError.voiceUnavailable("On-device dictation is unavailable for your current macOS language.")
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
        self.request = request
        let token = UUID()
        generation = token
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in request.append(buffer) }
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
        engine.stop()
        if tapInstalled {
            engine.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
        request?.endAudio()
        recognition?.cancel()
        recognition = nil
        request = nil
    }
}
