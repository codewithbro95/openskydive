import Foundation

struct ModelClient {
    let profile: ModelProfile
    let log: DebugLog?
    let session: URLSession
    private let draftKey: String?
    var model: String { profile.model }

    init(profile: ModelProfile, key: String? = nil, log: DebugLog? = nil, session: URLSession? = nil) {
        self.profile = profile
        self.draftKey = key
        self.log = log
        self.session = session ?? Self.transport
    }

    init(localPort: Int, log: DebugLog? = nil) {
        var local = ModelProfile(.ollama)
        local.port = String(localPort)
        self.init(profile: local, log: log)
    }

    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    private static let transport: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.connectionProxyDictionary = [:]
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 120
        return URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
    }()

    func request(_ path: String, json: JSONObject? = nil) throws -> URLRequest {
        let url = try profile.baseURL().appendingPathComponent(path)
        var request = URLRequest(url: url)
        if profile.provider.acceptsKey {
            let key = try draftKey ?? ProviderKeys.read(profile.keyAccount)
            guard !key.isEmpty || !profile.provider.needsKey else {
                throw SkyFloeError.runtime("Add a \(profile.provider.title) key in Settings → Models.")
            }
            guard !key.contains(where: \.isWhitespace), !key.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
            else { throw SkyFloeError.runtime("Check the API key for extra spaces or line breaks.") }
            if profile.provider == .anthropic {
                request.setValue(key, forHTTPHeaderField: "x-api-key")
                request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
            } else if !key.isEmpty {
                request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
            }
        }
        if let json {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: json, options: [.sortedKeys])
        }
        return request
    }

    func models() async throws -> [String] {
        try profile.validate(requireModel: false)
        if profile.provider == .codex { return try await CodexCLI.catalog(profile.executable).map(\.name) }
        var query = try request(profile.provider == .ollama ? "tags" : "models")
        query.timeoutInterval = 10
        let (data, response) = try await session.data(for: query)
        try check(response, data: data)
        let object = try JSONSerialization.jsonObject(with: data) as? JSONObject
        let local = profile.provider == .ollama
        guard let rows = object?[local ? "models" : "data"] as? [JSONObject] else {
            throw SkyFloeError.runtime("This server doesn’t list models. Enter a model ID manually.")
        }
        let names = rows.compactMap { row -> String? in
            guard let name = row[local ? "name" : "id"] as? String, name.count <= 256, !name.isEmpty else { return nil }
            if local && (!Self.isLocalTag(name) || !(row["remote_model"] as? String ?? "").isEmpty ||
                         !(row["remote_host"] as? String ?? "").isEmpty) { return nil }
            return name
        }
        return Set(names).sorted()
    }

    func isInstalled() async throws -> Bool {
        try profile.validate()
        guard profile.provider == .ollama else { return true }
        let fullTag = model.contains(":") ? model : model + ":latest"
        return try await models().contains(fullTag)
    }

    /// Probe with synthetic text only. Never send live speech, screen data or history.
    func testConnection() async throws {
        if profile.provider == .ollama, try await !isInstalled() { throw SkyFloeError.modelUnavailable(model) }
        let content = try await chat(ModelPrompt(system: "Return one JSON object with status equal to ok.",
            user: "Connection test", tokens: 48,
            schema: ["type": "object", "required": ["status"], "additionalProperties": false,
                     "properties": ["status": ["type": "string", "enum": ["ok"]]]]))
        guard let output = try? JSONSerialization.jsonObject(with: Data(content.utf8)) as? [String: String],
              output == ["status": "ok"] else { throw SkyFloeError.runtime("Connected, but the model didn’t return valid JSON.") }
    }

    func chat(_ query: ModelPrompt) async throws -> String {
        try Task.checkCancellation()
        try profile.validate()
        if query.image != nil && profile.provider.localPort == nil && !profile.sendImages {
            throw SkyFloeError.runtime("Screen images are off for \(profile.provider.title). Enable them in Settings → Models for visual tasks.")
        }

        let provider = profile.provider
        let summary = "\(provider.title) · \(profile.displayModel) · \(query.image == nil ? "Text" : "Vision")"
        let id = await log?.begin(summary, payload: query.logPayload, imageBytes: query.image?.count)
        let start = ContinuousClock.now
        func elapsed() -> String {
            let time = start.duration(to: .now).components
            return String(format: "%.2fs", Double(time.seconds) + Double(time.attoseconds) / 1e18)
        }
        do {
            let text: String
            var stats = ""
            if provider == .codex {
                text = try await CodexCLI.generate(query, profile: profile)
            } else {
                let route: String
                switch provider {
                case .ollama: route = "chat"
                case .openAI: route = "responses"
                case .anthropic: route = "messages"
                default: route = "chat/completions"
                }
                let post = try request(route, json: query.payload(for: profile))
                try Task.checkCancellation()
                let (data, response) = try await session.data(for: post)
                try check(response, data: data)
                guard let object = try JSONSerialization.jsonObject(with: data) as? JSONObject else {
                    throw SkyFloeError.invalidDecision
                }
                text = try Self.reply(object, provider: provider)
                if let count = object["eval_count"] as? Int { stats = " · \(count) tokens" }
                if let load = object["load_duration"] as? Double { stats += String(format: " · load %.2fs", load / 1e9) }
            }
            try Task.checkCancellation()
            let content = try query.decoded(text, wrapped: provider != .ollama && profile.useSchema)
            let timing = elapsed() + stats
            await log?.finish(id, summary: query.image == nil ? "\(timing)\n\(content)" : timing,
                              detail: query.image == nil ? nil : content)
            return content
        } catch {
            await log?.finish(id, summary: "\(elapsed()) · \(error.localizedDescription)", detail: nil, failed: true)
            throw error
        }
    }

    static func reply(_ object: JSONObject, provider: ModelProvider) throws -> String {
        func blocks(_ array: Any?, kind: String) -> String {
            (array as? [JSONObject] ?? []).compactMap {
                $0["type"] as? String == kind ? $0["text"] as? String : nil
            }.joined()
        }
        let text: String?
        switch provider {
        case .ollama:
            text = (object["message"] as? JSONObject)?["content"] as? String
        case .openAI:
            guard object["status"] as? String == "completed" else { throw SkyFloeError.invalidDecision }
            text = (object["output"] as? [JSONObject])?.filter { $0["type"] as? String == "message" }
                .map { blocks($0["content"], kind: "output_text") }.joined()
        case .anthropic:
            guard !["max_tokens", "refusal", "tool_use"].contains(object["stop_reason"] as? String ?? "") else {
                throw SkyFloeError.invalidDecision
            }
            text = blocks(object["content"], kind: "text")
        default:
            let choice = (object["choices"] as? [JSONObject])?.first
            guard !["length", "content_filter", "tool_calls", "error"].contains(choice?["finish_reason"] as? String ?? "") else {
                throw SkyFloeError.invalidDecision
            }
            let content = (choice?["message"] as? JSONObject)?["content"]
            text = content as? String ?? blocks(content, kind: "text")
        }
        guard let text, !text.isEmpty else { throw SkyFloeError.runtime("The provider returned no usable text. Check the model and its capabilities.") }
        return text
    }

    func check(_ response: URLResponse, data: Data?) throws {
        guard let code = (response as? HTTPURLResponse)?.statusCode else { throw SkyFloeError.runtimeOffline }
        guard !(200..<300).contains(code) else { return }
        let message: String
        switch code {
        case 300..<400: message = "Redirect blocked. Enter the final API base URL."
        case 401, 403: message = "Check your API key and model access."
        case 402: message = "Check your account balance."
        case 404: message = "Check the API base URL and model ID."
        case 429: message = "Rate or usage limit reached. Try again later."
        case 400, 422:
            let body = data.map { String(decoding: $0.prefix(2000), as: UTF8.self).lowercased() } ?? ""
            if body.contains("image") || body.contains("vision") { message = "Choose a model with image support." }
            else if body.contains("schema") || body.contains("format") { message = "Try turning off Structured Outputs for this model." }
            else { message = "Check the model ID and supported response formats." }
        default: message = "Check the server or try again later."
        }
        // Never echo a server-supplied error body. Some include request credentials.
        throw SkyFloeError.runtime("\(profile.provider.title) · HTTP \(code). \(message)")
    }
}
