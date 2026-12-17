import Foundation

extension ModelClient {
    static func isLocalTag(_ name: String) -> Bool {
        !name.isEmpty && name.count <= 100 && !name.localizedCaseInsensitiveContains("cloud") &&
            name.range(of: #"^[a-zA-Z0-9][a-zA-Z0-9_./:-]*$"#, options: .regularExpression) != nil
    }

    func pull(progress: @MainActor (String) -> Void) async throws {
        guard profile.provider == .ollama else { throw SkyFloeError.invalidDecision }
        try profile.validate()
        let request = try request("pull", json: ["model": model, "stream": true])
        let (bytes, response) = try await session.bytes(for: request)
        try check(response, data: nil)
        struct Update: Decodable {
            var status: String?
            var error: String?
            var digest: String?
            var completed: Int64?
            var total: Int64?
        }
        var layers: [String: Int64] = [:]
        for try await line in bytes.lines {
            try Task.checkCancellation()
            let update = try JSONDecoder().decode(Update.self, from: Data(line.utf8))
            if let error = update.error { throw SkyFloeError.runtime(error) }
            if update.status == "success" { return }
            if let digest = update.digest, let completed = update.completed, completed >= 0 {
                layers[digest] = max(layers[digest] ?? 0, completed)
                let size = ByteCountFormatter.string(fromByteCount: layers.values.reduce(0, +), countStyle: .file)
                await progress("Downloading model · \(size)")
            } else if let status = update.status {
                await progress(status.capitalized)
            }
        }
        throw SkyFloeError.runtime("The model download ended before it finished.")
    }
}
