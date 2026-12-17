import Foundation

/// A plan describes goals in order. It never contains screen coordinates or
/// accessibility IDs, which would be stale after the first UI change.
struct TaskPlan: Decodable, Equatable {
    enum Tool: String, Decodable, CaseIterable {
        case open, navigate, search, interact, ask, reply
    }

    struct Step: Decodable, Equatable {
        let tool: Tool
        let value: String
    }

    let steps: [Step]

    static var schema: [String: Any] {
        let step: [String: Any] = [
            "type": "object", "required": ["tool", "value"], "additionalProperties": false,
            "properties": [
                "tool": ["type": "string", "enum": Tool.allCases.map(\.rawValue)],
                "value": ["type": "string", "minLength": 1, "maxLength": 500]
            ]
        ]
        return ["type": "object", "required": ["steps"], "additionalProperties": false,
                "properties": ["steps": ["type": "array", "minItems": 1, "maxItems": 10, "items": step]]]
    }

    func validate() throws {
        guard (1...10).contains(steps.count) else { throw SkyFloeError.invalidDecision }
        for step in steps {
            guard !step.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  step.value.count <= 500, !step.value.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
            else { throw SkyFloeError.invalidDecision }
            switch step.tool {
            case .navigate:
                guard Self.address(step.value) != nil else { throw SkyFloeError.invalidDecision }
            case .open:
                guard step.value.count <= 90, !step.value.contains("/") else { throw SkyFloeError.invalidDecision }
            case .ask, .reply:
                guard steps.count == 1 else { throw SkyFloeError.invalidDecision }
            case .search, .interact:
                break
            }
        }
    }

    func continuing(in app: String, document: URL?) -> Self {
        var remaining = steps[...]
        if remaining.count > 1, let first = remaining.first, first.tool == .open,
           first.value.caseInsensitiveCompare(app) == .orderedSame {
            remaining = remaining.dropFirst()
        }
        if remaining.count > 1, let first = remaining.first, first.tool == .navigate,
           let destination = Self.address(first.value), let document,
           BrowserAccess.sameSite(destination, document), destination.scheme == document.scheme,
           destination.port == document.port, destination.query == document.query,
           destination.fragment == document.fragment,
           (destination.path.isEmpty ? "/" : destination.path) == (document.path.isEmpty ? "/" : document.path) {
            remaining = remaining.dropFirst()
        }
        return Self(steps: Array(remaining))
    }

    static func address(_ value: String) -> URL? {
        guard !value.contains(where: \.isWhitespace), !value.contains("://") || value.hasPrefix("https://"),
              let url = URL(string: value.hasPrefix("https://") ? value : "https://" + value),
              url.user == nil, url.password == nil, url.port == nil,
              let host = url.host, host.range(of: #"^(?:[a-zA-Z0-9-]+\.)+[a-zA-Z]{2,}$"#, options: .regularExpression) != nil
        else { return nil }
        return url
    }
}

extension ModelClient {
    func plan(_ request: String, app: String, context: [String], document: URL? = nil) async throws -> TaskPlan {
        let prompt = """
        Plan the user's current Mac request as a JSON list of steps. Include every requested goal once, in order.
        Use one tool per step. No explanation, extra actions or completion message. Previous tasks are context only.
        open = launch or switch to an installed Mac application. value is its name only.
        navigate = visit a website in the current browser tab. value is the site's canonical HTTPS URL.
        search = use the current site's search field. value is just the exact query, preserving the user's words.
        interact = perform a goal using the current app's visible controls. Describe that goal fully in value.
        ask = missing essential information. reply = casual conversation or questions. Both must be the only step.
        Never use open for websites. Never invent searches. Keep work within the requested apps.
        Example: Launch Firefox, visit Wikipedia and look up Ada Lovelace
        {"steps":[{"tool":"open","value":"Firefox"},{"tool":"navigate","value":"https://www.wikipedia.org"},{"tool":"search","value":"Ada Lovelace"}]}
        Example: In Notes create a note about the weekend
        {"steps":[{"tool":"open","value":"Notes"},{"tool":"interact","value":"Create a note about the weekend"}]}
        For calculations use an appropriate app and an interact goal with the full expression. Do not solve it in a reply.
        """
        let current = """
        Current app: \(app)
        Completed tasks: \(context.suffix(3).joined(separator: " | "))
        Current user request: \(request)
        """
        let content = try await chat(ModelPrompt(system: prompt, user: current, tokens: 500, schema: TaskPlan.schema))
        let result = try JSONDecoder().decode(TaskPlan.self, from: Data(content.utf8))
        try result.validate()
        return result.continuing(in: app, document: document)
    }
}
