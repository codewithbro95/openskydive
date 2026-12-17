import AVFoundation
import CryptoKit
import whisper

enum SpeechModel: String, CaseIterable {
    case small = "Whisper Small English", turbo = "Whisper Large v3 Turbo", base = "Whisper Base English", apple = "Apple Speech"

    var filename: String {
        switch self {
        case .small: "ggml-small.en-q5_1.bin"
        case .turbo: "ggml-large-v3-turbo-q5_0.bin"
        case .base: "ggml-base.en-q5_1.bin"
        case .apple: ""
        }
    }

    var size: Int {
        switch self {
        case .small: 190098681
        case .turbo: 574041195
        case .base: 59721011
        case .apple: 0
        }
    }

    var file: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SkyFloe/Speech", isDirectory: true).appendingPathComponent(filename)
    }

    var installed: Bool {
        self == .apple || (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) == size
    }

    static var preferred: SpeechModel {
        if let name = UserDefaults.standard.string(forKey: "speechModel"), let model = SpeechModel(rawValue: name), model.installed {
            return model
        }
        return [.small, .turbo, .base, .apple].first(where: \.installed) ?? .apple
    }

    func download() async throws {
        guard self != .apple, let url = URL(string: "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/" + filename) else { return }
        let (temporary, response) = try await URLSession.shared.download(from: url)
        defer { try? FileManager.default.removeItem(at: temporary) }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw SkyFloeError.voiceUnavailable("Whisper download failed. Check your connection.")
        }
        let data = try Data(contentsOf: temporary, options: .mappedIfSafe)
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let expected = self == .small ? "bfdff4894dcb76bbf647d56263ea2a96645423f1669176f4844a1bf8e478ad30" : self == .turbo ? "394221709cd5ad1f40c46e6031ca61bce88931e6e088c188294c6d5a55ffa7e2"
                                      : "4baf70dd0d7c4247ba2b81fafd9c01005ac77c2f9ef064e00dcf195d0e2fdd2f"
        guard data.count == size, digest == expected else {
            throw SkyFloeError.voiceUnavailable("The model failed verification. Please download it again.")
        }
        try Task.checkCancellation()
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file, options: .atomic)
    }
}

/// Keep a single model warm. whisper_full must never run concurrently on one context.
actor WhisperDecoder {
    static let shared = WhisperDecoder()
    private var context: OpaquePointer?
    private var current: SpeechModel?

    func load(_ model: SpeechModel) throws {
        if current == model && context != nil { return }
        unload()
        guard model != .apple, model.installed else { throw SkyFloeError.voiceUnavailable("Download Whisper in Settings → Voice.") }
        whisper_log_set({ _, _, _ in }, nil)
        var settings = whisper_context_default_params()
        #if arch(x86_64)
        settings.use_gpu = false
        #endif
        guard let loaded = whisper_init_from_file_with_params(model.file.path, settings) else {
            throw SkyFloeError.voiceUnavailable("Whisper couldn’t load the model. Choose another speech engine in Voice.")
        }
        context = loaded
        current = model
    }

    func unload() {
        if let context { whisper_free(context) }
        context = nil
        current = nil
    }

    func transcribe(_ samples: [Float], model: SpeechModel, language: String) throws -> String {
        try Task.checkCancellation()
        try load(model)
        guard let context, !samples.isEmpty else { return "" }
        var params = whisper_full_default_params(WHISPER_SAMPLING_GREEDY)
        params.n_threads = Int32(min(6, max(1, ProcessInfo.processInfo.activeProcessorCount - 2)))
        params.no_context = true
        params.no_timestamps = true
        params.single_segment = true
        params.suppress_blank = true
        params.suppress_nst = true
        params.print_realtime = false
        params.print_progress = false
        params.print_timestamps = false
        params.print_special = false
        params.temperature_inc = 0
        params.greedy.best_of = 1
        params.audio_ctx = Int32(min(1500, max(448, (samples.count / 320 + 160 + 31) / 32 * 32)))
        let status = (model == .turbo ? language : "en").withCString { code in
            params.language = code
            return samples.withUnsafeBufferPointer { whisper_full(context, params, $0.baseAddress, Int32($0.count)) }
        }
        try Task.checkCancellation()
        guard status == 0 else { throw SkyFloeError.voiceUnavailable("Whisper couldn’t decode the microphone audio.") }
        var text = ""
        for index in 0..<whisper_full_n_segments(context) {
            guard whisper_full_get_segment_no_speech_prob(context, index) < 0.8,
                  let segment = whisper_full_get_segment_text(context, index) else { continue }
            text += String(cString: segment)
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
