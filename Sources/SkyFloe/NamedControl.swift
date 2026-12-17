import Foundation
import Vision

struct NamedControl {
    typealias Candidate = (id: Int, role: String, label: String)

    let action: Decision.Action
    let label: String
    let app: String?

    static func plan(_ request: String, mode: SessionMode) -> [Self]? {
        let separator = #"[,]?\s+then\s+"#
        let segments = request.replacingOccurrences(of: separator, with: "\n",
                                                     options: [.regularExpression, .caseInsensitive])
            .split(whereSeparator: \.isNewline).map(String.init)
        guard (1...14).contains(segments.count) else { return nil }
        let commands = segments.compactMap { Self($0, mode: mode) }
        guard commands.count == segments.count,
              commands.count == 1 || commands.allSatisfy({ $0.action == .click }) else { return nil }
        return commands
    }

    init?(_ request: String, mode: SessionMode) {
        let pattern = #"^(?:please\s+)?(point(?:\s+me)?\s+(?:to|at)|click|press|show\s+me\s+where\s+to\s+find)\s+(?:on\s+)?(?:the\s+)?(.+?)(?:\s+(?:button|control|checkbox|field))?(?:\s+once)?(?:\s+in\s+([^.!?]+))?[.!?]?$"#
        guard let expression = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return nil }
        let trimmed = request.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let result = expression.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
              let verb = Range(result.range(at: 1), in: trimmed),
              let label = Range(result.range(at: 2), in: trimmed) else { return nil }
        let operation = trimmed[verb].lowercased()
        let click = operation == "click" || operation == "press"
        guard !click || mode == .control else { return nil }
        let name = Self.normalize(String(trimmed[label]))
        guard !name.isEmpty, name.count <= 80,
              name.range(of: #"\b(and|then|after|before)\b"#, options: .regularExpression) == nil else { return nil }
        self.action = click ? .click : .point
        self.label = name
        app = Range(result.range(at: 3), in: trimmed).map { Self.normalize(String(trimmed[$0])) }
    }

    /// Only ground the user's first explicit instruction. Later model steps can
    /// legitimately address a different control, even on the same screen.
    static func firstTarget(request: String, mode: SessionMode, app: String,
                            history: [String], controls: [Candidate]) throws -> Decision? {
        guard history.isEmpty else { return nil }
        let end = request.range(of: #"[.!?]\s+"#, options: .regularExpression)?.lowerBound ?? request.endIndex
        guard let command = Self(String(request[..<end]), mode: mode) else { return nil }
        guard command.app == nil || command.app == normalize(app) else { throw SkyFloeError.focusChanged }
        guard command.matches(controls).count <= 1 else { throw SkyFloeError.targetUnavailable }
        return command.resolve(controls)
    }

    func resolve(_ candidates: [Candidate]) -> Decision? {
        let matches = matches(candidates)
        guard matches.count == 1, let match = matches.first else { return nil }
        return Decision(action: action, reason: explanation, target: match.id)
    }

    func matches(_ candidates: [Candidate]) -> [Candidate] {
        candidates.filter { candidate in
            (action != .click || candidate.role != "AXStaticText") && Self.normalize(candidate.label) == label
        }
    }

    func readText(in image: Data) async -> Decision? {
        let task = Task.detached(priority: .userInitiated) { () -> Decision? in
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .fast
            request.usesLanguageCorrection = false
            let handler = VNImageRequestHandler(data: image, options: [:])
            guard (try? handler.perform([request])) != nil, !Task.isCancelled else { return nil }
            let matches = (request.results ?? []).filter {
                $0.topCandidates(1).first.map { Self.normalize($0.string) == label } ?? false
            }
            guard matches.count == 1, let match = matches.first else { return nil }
            let box = match.boundingBox
            return Decision(action: action, reason: explanation,
                            x: Int((box.midX * 1000).rounded()), y: Int(((1 - box.midY) * 1000).rounded()))
        }
        return await withTaskCancellationHandler {
            await task.value
        } onCancel: { task.cancel() }
    }

    private var explanation: String {
        action == .click ? "Clicked \(label)." : "Here is \(label)."
    }

    private static func normalize(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"“”‘’'")))
            .split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
    }
}
