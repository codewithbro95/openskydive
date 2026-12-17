import Foundation
import Security

enum ModelProvider: String, CaseIterable, Codable {
    case ollama, lmStudio, openAI, codex, anthropic, openRouter, compatible

    var title: String {
        switch self {
        case .ollama: "Ollama"
        case .lmStudio: "LM Studio"
        case .openAI: "OpenAI API"
        case .codex: "ChatGPT via Codex CLI"
        case .anthropic: "Anthropic"
        case .openRouter: "OpenRouter"
        case .compatible: "OpenAI-compatible server"
        }
    }

    var defaultModel: String {
        switch self {
        case .ollama: "qwen3-vl:2b-instruct"
        case .openAI: "gpt-5.4-mini"
        case .anthropic: "claude-sonnet-5-5"
        case .openRouter: "openai/gpt-5.4-mini"
        case .codex, .lmStudio, .compatible: ""
        }
    }

    var needsKey: Bool { [.openAI, .anthropic, .openRouter].contains(self) }
    var acceptsKey: Bool { self != .ollama && self != .codex }
    var localPort: String? {
        switch self {
        case .ollama: "11434"
        case .lmStudio: "1234"
        default: nil
        }
    }
}

/// Persist only non-secret options. The selected profile is copied once per task.
struct ModelProfile: Codable, Equatable {
    let provider: ModelProvider
    var model: String
    var port: String
    var endpoint = ""
    var executable = ""
    var effort: String?
    var sendImages = false
    var useSchema = true

    init(_ provider: ModelProvider) {
        self.provider = provider
        model = provider.defaultModel
        port = provider.localPort ?? ""
    }

    var displayModel: String { model.isEmpty && provider == .codex ? "CLI default" : model }

    var isLocal: Bool {
        if provider.localPort != nil { return true }
        return provider == .compatible && (try? baseURL().host.map(Self.loopback)) == true
    }

    private static func loopback(_ host: String) -> Bool {
        ["127.0.0.1", "localhost", "[::1]", "::1"].contains(host.lowercased())
    }

    func baseURL() throws -> URL {
        let address: String
        switch provider {
        case .ollama, .lmStudio:
            guard let number = Int(port), (1...65535).contains(number) else {
                throw SkyFloeError.runtime("Enter a port between 1 and 65535.")
            }
            address = "http://127.0.0.1:\(number)" + (provider == .ollama ? "/api" : "/v1")
        case .openAI: address = "https://api.openai.com/v1"
        case .openRouter: address = "https://openrouter.ai/api/v1"
        case .anthropic: address = "https://api.anthropic.com/v1"
        case .codex: throw SkyFloeError.runtime("Codex uses the installed CLI.")
        case .compatible:
            address = endpoint
        }
        guard !address.contains(where: \.isWhitespace), !address.contains("\\"),
              var url = URL(string: address, encodingInvalidCharacters: false),
              let host = url.host, !host.isEmpty, url.user == nil, url.password == nil,
              url.query == nil, url.fragment == nil, (1...65535).contains(url.port ?? 443),
              url.scheme == "https" || (url.scheme == "http" && Self.loopback(host)) else {
            throw SkyFloeError.runtime("Use an HTTPS API base URL without credentials or a query. HTTP is allowed on localhost.")
        }
        if url.path.hasSuffix("/chat/completions") { url.deleteLastPathComponent(); url.deleteLastPathComponent() }
        if url.path.isEmpty || url.path == "/" { url.appendPathComponent("v1") }
        return url
    }

    func validate(requireModel: Bool = true) throws {
        if provider == .codex {
            _ = try CodexCLI.binary(executable)
            if let effort, effort.range(of: "^[a-z]{2,12}$", options: .regularExpression) == nil {
                throw SkyFloeError.runtime("Choose a supported reasoning effort.")
            }
        }
        else { _ = try baseURL() }
        if requireModel && provider != .codex && model.isEmpty { throw SkyFloeError.runtime("Choose a model or enter its ID.") }
        guard model.count <= 256, !model.hasPrefix("-"), !model.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
              provider != .ollama || !requireModel || ModelClient.isLocalTag(model) else {
            throw SkyFloeError.runtime("Enter a valid model ID. Ollama requires a local tag.")
        }
    }

    var keyAccount: String? {
        guard provider.acceptsKey, let url = try? baseURL() else { return nil }
        return provider.rawValue + "|" + url.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }
}

struct ModelPreferences {
    var defaults = UserDefaults.standard
    private func key(_ provider: ModelProvider) -> String { "provider.profile." + provider.rawValue }

    var active: ModelProfile {
        let provider = ModelProvider(rawValue: defaults.string(forKey: "provider.active") ?? "") ?? .ollama
        return profile(for: provider)
    }

    func profile(for provider: ModelProvider) -> ModelProfile {
        if let data = defaults.data(forKey: key(provider)),
           let saved = try? JSONDecoder().decode(ModelProfile.self, from: data), saved.provider == provider {
            return saved
        }
        var result = ModelProfile(provider)
        if provider == .ollama {
            result.model = defaults.string(forKey: "localModel") ?? result.model
            result.port = defaults.string(forKey: "localPort") ?? result.port
        }
        return result
    }

    func select(_ profile: ModelProfile) throws {
        try profile.validate()
        defaults.set(try JSONEncoder().encode(profile), forKey: key(profile.provider))
        defaults.set(profile.provider.rawValue, forKey: "provider.active")
    }
}

enum ProviderKeys {
    private static func item(_ account: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "org.skyfloe.desktop.provider", kSecAttrAccount: account]
    }

    static func read(_ account: String?) throws -> String {
        guard let account else { return "" }
        var query = item(account)
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return "" }
        guard status == errSecSuccess, let bytes = result as? Data, let key = String(data: bytes, encoding: .utf8) else {
            throw SkyFloeError.runtime("Couldn’t read this provider’s key from Keychain.")
        }
        return key
    }

    static func write(_ value: String, account: String) throws {
        var query = item(account)
        var status: OSStatus
        if value.isEmpty {
            status = SecItemDelete(query as CFDictionary)
            if status == errSecItemNotFound { return }
        } else {
            let bytes = Data(value.utf8)
            status = SecItemUpdate(query as CFDictionary, [kSecValueData: bytes] as CFDictionary)
            if status == errSecItemNotFound {
                query[kSecValueData] = bytes
                query[kSecAttrLabel] = "SkyFloe · " + account
                status = SecItemAdd(query as CFDictionary, nil)
            }
        }
        guard status == errSecSuccess else { throw SkyFloeError.runtime("Keychain couldn’t update the API key.") }
    }
}
