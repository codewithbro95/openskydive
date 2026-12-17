import Foundation

typealias JSONObject = [String: Any]

/// Keep task prompts independent of transport conventions and authentication.
struct ModelPrompt {
    var system: String
    let user: String
    let tokens: Int
    var image: Data?
    var schema: JSONObject?
    var correction: (answer: String, feedback: String)?

    var turns: [JSONObject] {
        var result: [JSONObject] = [["role": "user", "content": user]]
        if let correction {
            result.append(["role": "assistant", "content": correction.answer])
            result.append(["role": "user", "content": correction.feedback])
        }
        return result
    }

    var logPayload: JSONObject {
        var messages: [JSONObject] = [["role": "system", "content": system]] + turns
        if let image { messages[1]["images"] = ["<image omitted · \(image.count) bytes>"] }
        var result: JSONObject = ["messages": messages]
        result["format"] = schema
        return result
    }

    // Some strict decoders require a root object and allow unions only below it.
    // Keep length/range checks in SkyFloe for decoders with a smaller schema subset.
    var wrapsDecision: Bool { schema?["oneOf"] != nil }

    func portableSchema(keepLimits: Bool = false) -> JSONObject? {
        guard let schema else { return nil }
        func adapt(_ node: JSONObject) -> JSONObject {
            var next = node
            if !keepLimits {
                for key in ["minimum", "maximum", "minLength", "maxLength", "maxItems", "minItems"] { next[key] = nil }
            }
            if let items = node["items"] as? JSONObject { next["items"] = adapt(items) }
            if let props = node["properties"] as? [String: JSONObject] { next["properties"] = props.mapValues(adapt) }
            if let values = node["enum"] as? [String] {
                var seen = Set<String>()
                next["enum"] = values.filter { seen.insert($0).inserted }
            }
            return next
        }
        if let branches = schema["oneOf"] as? [JSONObject] {
            return ["type": "object", "additionalProperties": false, "required": ["decision"],
                    "properties": ["decision": ["anyOf": branches.map(adapt)]]]
        }
        return adapt(schema)
    }

    func instruction(structured: Bool) throws -> String {
        guard let schema else { return system }
        if structured {
            return system + (wrapsDecision ? "\nReturn the action object inside the decision field." : "")
        }
        let bytes = try JSONSerialization.data(withJSONObject: schema, options: [.sortedKeys])
        return system + "\nReturn only one JSON object matching this schema. No markdown.\n" + String(decoding: bytes, as: UTF8.self)
    }

    func decoded(_ content: String, wrapped: Bool) throws -> String {
        let value = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { throw SkyFloeError.runtime("The model returned no text.") }
        guard wrapsDecision, wrapped else { return value }
        guard let envelope = try JSONSerialization.jsonObject(with: Data(value.utf8)) as? JSONObject,
              envelope.count == 1, let inner = envelope["decision"] as? JSONObject else {
            throw SkyFloeError.invalidDecision
        }
        return String(decoding: try JSONSerialization.data(withJSONObject: inner), as: UTF8.self)
    }

    func payload(for profile: ModelProfile) throws -> JSONObject {
        if profile.provider == .ollama {
            var messages: [JSONObject] = [["role": "system", "content": system]] + turns
            if let image { messages[1]["images"] = [image.base64EncodedString()] }
            var body: JSONObject = [
                "model": profile.model, "messages": messages, "stream": false, "think": false, "keep_alive": "10m",
                "options": ["temperature": schema == nil ? 0.2 : 0, "num_ctx": schema == nil ? 2048 : 4096, "num_predict": tokens] as JSONObject
            ]
            body["format"] = schema
            return body
        }
        let instructions = try instruction(structured: profile.useSchema)
        let local = profile.isLocal
        let format = profile.useSchema ? portableSchema(keepLimits: local) : nil
        var body: JSONObject = ["model": profile.model]
        var messages = turns
        if let image {
            let bytes = image.base64EncodedString()
            let dataURL = "data:image/jpeg;base64," + bytes
            let parts: [JSONObject]
            switch profile.provider {
            case .openAI:
                parts = [["type": "input_text", "text": user], ["type": "input_image", "image_url": dataURL]]
            case .anthropic:
                parts = [["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": bytes]],
                         ["type": "text", "text": user]]
            default:
                parts = [["type": "text", "text": user], ["type": "image_url", "image_url": ["url": dataURL]]]
            }
            messages[0]["content"] = parts
        }
        switch profile.provider {
        case .openAI:
            body["instructions"] = instructions
            body["input"] = messages
            body["store"] = false
            body["max_output_tokens"] = 4096
            if let format {
                body["text"] = ["format": ["type": "json_schema", "name": "skyfloe", "strict": true, "schema": format] as JSONObject]
            }
        case .anthropic:
            body["system"] = instructions
            body["messages"] = messages
            body["max_tokens"] = 4096
            if let format {
                body["output_config"] = ["format": ["type": "json_schema", "schema": format] as JSONObject]
            }
        case .openRouter, .lmStudio, .compatible:
            body["messages"] = [["role": "system", "content": instructions]] + messages
            body["stream"] = false
            if local {
                body["temperature"] = schema == nil ? 0.2 : 0
                body["max_tokens"] = max(512, tokens)
            }
            if let format {
                body["response_format"] = ["type": "json_schema", "json_schema": ["name": "skyfloe", "strict": true, "schema": format] as JSONObject] as JSONObject
            }
        case .ollama, .codex:
            throw SkyFloeError.invalidDecision
        }
        return body
    }
}
