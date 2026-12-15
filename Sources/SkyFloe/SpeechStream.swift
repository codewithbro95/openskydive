import AVFoundation
import Speech

/// Progressive results replace previous guesses about the same audio range.
/// A final segment can arrive after a new command has already started.
struct SpeechSegments {
    private struct Segment {
        let start: Double
        let end: Double
        let text: String
    }

    private var segments = [Segment]()
    private var committedThrough: Double = -1

    mutating func update(start: Double, end: Double, text: String) -> String? {
        guard start.isFinite, end.isFinite, end > committedThrough, start >= committedThrough - 0.001 else { return nil }
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: #"^(?:[-–—.,?!…]+\s+)+"#, with: "", options: .regularExpression)
        // The recognizer can finalize silence as a standalone dash or period.
        // Never prepend it to a subsequent utterance or dispatch it alone.
        guard text.contains(where: { $0.isLetter || $0.isNumber }) else { return nil }
        segments.removeAll { $0.start == start || ($0.end > start && $0.start < end) }
        segments.append(Segment(start: start, end: end, text: text))
        segments.sort { $0.start < $1.start }
        return segments.map(\.text).joined(separator: " ")
    }

    mutating func commit() {
        if let latest = segments.last { committedThrough = latest.end }
        segments.removeAll(keepingCapacity: true)
    }
}

@available(macOS 26, *)
@MainActor
final class SpeechStream {
    private let analyzer: SpeechAnalyzer
    private let transcriber: SpeechTranscriber
    private let stream = AsyncStream<AnalyzerInput>.makeStream(bufferingPolicy: .bufferingNewest(48))
    private var results: Task<Void, Never>?
    private var segments = SpeechSegments()

    private init(locale: Locale) {
        transcriber = SpeechTranscriber(locale: locale, preset: .progressiveTranscription)
        analyzer = SpeechAnalyzer(modules: [transcriber])
    }

    static func installed(for locale: Locale) async -> SpeechStream? {
        guard SpeechTranscriber.isAvailable,
              let equivalent = await SpeechTranscriber.supportedLocale(equivalentTo: locale),
              await SpeechTranscriber.installedLocales.contains(where: {
                  $0.identifier(.bcp47) == equivalent.identifier(.bcp47)
              }) else { return nil }
        return SpeechStream(locale: equivalent)
    }

    func start(update: @escaping @MainActor (String) -> Void,
               failure: @escaping @MainActor (Error) -> Void) async throws -> AVAudioFormat {
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw SkyFloeError.voiceUnavailable("The speech model has no compatible audio format.")
        }
        try await analyzer.prepareToAnalyze(in: format)
        try Task.checkCancellation()
        results = Task { [weak self, transcriber] in
            do {
                for try await result in transcriber.results {
                    guard !Task.isCancelled, let self else { return }
                    if let words = self.segments.update(start: result.range.start.seconds,
                                                        end: result.range.end.seconds,
                                                        text: String(result.text.characters)) {
                        update(words)
                    }
                }
            } catch {
                if !Task.isCancelled { failure(error) }
            }
        }
        try await analyzer.start(inputSequence: stream.stream)
        return format
    }

    var continuation: AsyncStream<AnalyzerInput>.Continuation { stream.continuation }

    func flush() async {
        try? await analyzer.finalize(through: nil)
        // finalize publishes to an async sequence. Let the result reader
        // consume any corrections before a provisional phrase is executed.
        try? await Task.sleep(for: .milliseconds(90))
    }

    func commit() {
        segments.commit()
    }

    func finish() async throws {
        stream.continuation.finish()
        try await analyzer.finalizeAndFinishThroughEndOfInput()
        await results?.value
    }

    func stop() {
        results?.cancel()
        results = nil
        stream.continuation.finish()
        Task { [analyzer] in await analyzer.cancelAndFinishNow() }
    }
}
