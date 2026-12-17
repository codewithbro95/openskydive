import Foundation

struct CodexModel: Equatable, Sendable {
    let name: String
    let efforts: [String]
    let isDefault: Bool

    static func parse(_ rows: [JSONObject]) -> [Self] {
        var seen = Set<String>()
        return rows.compactMap { row in
            guard row["hidden"] as? Bool != true, (row["visibility"] as? String ?? "list") == "list",
                  let name = (row["model"] ?? row["slug"] ?? row["id"]) as? String,
                  !name.isEmpty, name.count <= 256, !name.hasPrefix("-"), seen.insert(name).inserted else { return nil }
            let options = (row["supportedReasoningEfforts"] ?? row["supported_reasoning_levels"]) as? [JSONObject] ?? []
            let efforts = options.compactMap { ($0["reasoningEffort"] ?? $0["effort"]) as? String }
                .filter { $0.range(of: "^[a-z]{2,12}$", options: .regularExpression) != nil }
            return Self(name: name, efforts: efforts, isDefault: row["isDefault"] as? Bool == true)
        }
    }
}

extension CodexCLI {
    static func cachedModels() -> [CodexModel] {
        let home = ProcessInfo.processInfo.environment["CODEX_HOME"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex")
        guard let data = try? Data(contentsOf: home.appendingPathComponent("models_cache.json")),
              let object = try? JSONSerialization.jsonObject(with: data) as? JSONObject,
              let models = object["models"] as? [JSONObject] else { return [] }
        return CodexModel.parse(models)
    }

    /// The stdio app server can list the signed-in account's models without starting a turn.
    static func catalog(_ path: String) async throws -> [CodexModel] {
        let process = Process()
        let input = Pipe(), output = Pipe()
        let tool = try binary(path)
        process.executableURL = tool
        process.arguments = ["app-server", "--stdio", "-c", "model_provider=\"openai\"",
                             "-c", "features.plugins=false", "-c", "features.apps=false", "-c", "features.hooks=false"]
        process.currentDirectoryURL = FileManager.default.temporaryDirectory
        process.environment = environment(for: tool)
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try Task.checkCancellation()
        try process.run()
        let writer = input.fileHandleForWriting
        let timeout = Task {
            try await Task.sleep(for: .seconds(10))
            if process.isRunning { process.terminate() }
        }
        defer {
            timeout.cancel()
            try? writer.close()
            if process.isRunning { process.terminate() }
        }
        func send(_ body: JSONObject) throws {
            var bytes = try JSONSerialization.data(withJSONObject: body)
            bytes.append(10)
            try writer.write(contentsOf: bytes)
        }
        return try await withTaskCancellationHandler {
            try send(["id": 0, "method": "initialize",
                      "params": ["clientInfo": ["name": "skyfloe", "title": "SkyFloe", "version": "1.0"]]])
            var requestID = 0
            var models = [CodexModel]()
            for try await line in output.fileHandleForReading.bytes.lines {
                try Task.checkCancellation()
                guard let envelope = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? JSONObject,
                      envelope["id"] as? Int == requestID else { continue }
                guard let result = envelope["result"] as? JSONObject else { break }
                var params: JSONObject = ["includeHidden": false, "limit": 100]
                if requestID == 0 {
                    try send(["method": "initialized", "params": [:]])
                } else {
                    models += CodexModel.parse(result["data"] as? [JSONObject] ?? [])
                    guard let next = result["nextCursor"] as? String, !next.isEmpty, requestID < 12 else { return models }
                    params["cursor"] = next
                }
                requestID += 1
                try send(["id": requestID, "method": "model/list", "params": params])
            }
            throw SkyFloeError.runtime("Couldn’t load the Codex catalog. Check ‘codex login’ or enter the model ID.")
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
    }
}
