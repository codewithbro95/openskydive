import AVFoundation

/// Keep capturing while the decoder is busy. Coalesce newer audio into the next
/// pass instead of queuing an inference for every microphone buffer.
@MainActor
final class WhisperStream {
    private let model: SpeechModel
    private let language: String
    private let update: (String) -> Void
    private let failure: (Error) -> Void
    private var samples = [Float]()
    private var lastSound = 0
    private var decoded = 0
    private var lastText = ""
    private var pass: Task<Void, Never>?
    private var generation = 0
    private var stopped = false

    init(model: SpeechModel, locale: Locale, update: @escaping (String) -> Void, failure: @escaping (Error) -> Void) {
        self.model = model
        language = locale.language.languageCode?.identifier ?? "en"
        self.update = update
        self.failure = failure
    }

    nonisolated func append(_ buffer: AVAudioPCMBuffer) {
        guard let data = buffer.floatChannelData?[0] else { return }
        let audio = Array(UnsafeBufferPointer(start: data, count: Int(buffer.frameLength)))
        Task { @MainActor [weak self] in self?.ingest(audio) }
    }

    func ingest(_ audio: [Float]) {
        guard !stopped else { return }
        let audible = audio.contains { abs($0) > 0.0001 }
        guard audible || lastSound > 0 else { return }
        if samples.count + audio.count > 16_000 * 28 {
            // Never execute the truncated beginning of a long spoken instruction.
            stopped = true
            commit()
            failure(SkyFloeError.voiceUnavailable("That phrase was too long. Pause between instructions."))
            return
        }
        samples.append(contentsOf: audio)
        if audible { lastSound = samples.count }
        if lastSound < 2_400, samples.count - lastSound > 8_000 { commit(); return }
        if lastSound == decoded, lastText.isEmpty, samples.count - lastSound > 8_000 { commit(); return }
        schedule()
    }

    private func schedule(final: Bool = false) {
        guard pass == nil, !stopped, lastSound >= 2_400, lastSound > decoded else { return }
        let pause = samples.count - lastSound >= 1_920
        let interval = model == .turbo ? 16_000 : 9_600
        guard final || pause || lastSound - decoded >= interval else { return }
        let revision = generation
        let end = lastSound
        var clip = Array(samples.prefix(end))
        clip.append(contentsOf: repeatElement(0, count: 4_800))
        pass = Task {
            do {
                let text = try await WhisperDecoder.shared.transcribe(clip, model: model, language: language)
                guard !Task.isCancelled, revision == generation, !stopped else { return }
                decoded = end
                pass = nil
                if !text.isEmpty, text != lastText, text.contains(where: { $0.isLetter || $0.isNumber }) {
                    lastText = text
                    update(text)
                }
                if revision == generation { schedule() }
            } catch {
                guard !Task.isCancelled, revision == generation else { return }
                pass = nil
                stopped = true
                failure(error)
            }
        }
    }

    func flush() async {
        let target = lastSound
        let revision = generation
        while revision == generation, decoded < target, !Task.isCancelled {
            schedule(final: true)
            guard let pass else { break }
            await pass.value
        }
    }

    func commit() {
        generation += 1
        pass?.cancel()
        pass = nil
        samples.removeAll(keepingCapacity: true)
        lastText = ""
        decoded = 0
        lastSound = 0
    }

    func stop() { stopped = true; commit() }
}
