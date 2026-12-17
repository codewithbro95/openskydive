import Foundation
import Observation

@MainActor
@Observable
final class DebugLog {
    enum Kind: String {
        case command = "You", model = "Model", request = "Request", response = "Response"
        case audio = "Mic", screen = "Screen", action = "Action", control = "Control"
        case result = "Reply", error = "Error"
        case plan = "Plan", verification = "Verify"
    }

    struct Entry: Identifiable {
        let id: Int
        let date: Date
        let kind: Kind
        let summary: String
        let detail: String?

        var line: String {
            let time = date.formatted(date: .omitted, time: .standard)
            return "[\(time)] \(kind.rawValue) · \(summary)" + (detail.map { "\n" + $0 } ?? "")
        }
    }

    private let defaults: UserDefaults
    private var sequence = 0
    private(set) var entries = [Entry]()
    private(set) var waitingSince: Date?
    private var currentRequest: Int?
    var enabled: Bool {
        didSet {
            defaults.set(enabled, forKey: "debugMode")
            if !enabled { clear() }
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        #if DEBUG || SKYFLOE_DEVELOPMENT
        let development = true
        #else
        let development = false
        #endif
        enabled = defaults.object(forKey: "debugMode") as? Bool ?? development
    }

    var provider = "Ollama"

    var text: String { entries.map(\.line).joined(separator: "\n\n") }

    func clear() {
        entries.removeAll()
        waitingSince = nil
        currentRequest = nil
    }

    func record(_ kind: Kind, _ summary: @autoclosure () -> String, detail: String? = nil) {
        guard enabled else { return }
        sequence += 1
        let entry = Entry(id: sequence, date: .now, kind: kind, summary: Self.sanitize(summary()),
                          detail: detail.map(Self.sanitize))
        entries.append(entry)
        if entries.count > 100 { entries.removeFirst(entries.count - 100) }
    }

    func begin(_ summary: String, payload: [String: Any], imageBytes: Int?) -> Int? {
        guard enabled else { return nil }
        var copy = payload
        if let messages = copy["messages"] as? [[String: Any]] {
            copy["messages"] = messages.map { message in
                var safe = message
                if safe["images"] != nil {
                    safe["images"] = ["<image omitted · \(imageBytes ?? 0) bytes>"]
                }
                return safe
            }
        }
        let json = try? JSONSerialization.data(withJSONObject: copy, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        record(.request, summary, detail: json.flatMap { String(data: $0, encoding: .utf8) })
        currentRequest = sequence
        waitingSince = .now
        return sequence
    }

    func finish(_ id: Int?, summary: String, detail: String?, failed: Bool = false) {
        guard let id, currentRequest == id else { return }
        currentRequest = nil
        waitingSince = nil
        record(failed ? .error : .response, summary, detail: detail)
    }

    /// Keep a bounded, in-memory transcript. Redact common secret formats
    /// before the log reaches the view or the user-initiated copy action.
    private static func sanitize(_ value: String) -> String {
        let limit = 32_768
        let prefix = String(value.prefix(limit))
        let clean = prefix.replacingOccurrences(
            of: #"(?i)\b(bearer\s+|(?:password|api[_-]?key|access[_-]?token|authorization)[\\"']*\s*[:=]\s*[\\"']*)(?:bearer\s+)?[^\s,;"\\]+"#,
            with: "$1[redacted]", options: .regularExpression)
            .replacingOccurrences(of: #"\b(?:sk-|ghp_|github_pat_)[a-zA-Z0-9_-]{12,}"#,
                                  with: "[redacted]", options: .regularExpression)
        return value.count > limit ? clean + "\n… truncated" : clean
    }
}
