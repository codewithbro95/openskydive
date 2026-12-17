import XCTest
@testable import SkyFloe

private final class FixtureTransport: URLProtocol {
    static var fixture: ((URLRequest) throws -> (Int, JSONObject))?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        do {
            let handler = try XCTUnwrap(Self.fixture)
            let (code, body) = try handler(request)
            let response = try XCTUnwrap(HTTPURLResponse(url: try XCTUnwrap(request.url), statusCode: code,
                                                         httpVersion: nil, headerFields: nil))
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: try JSONSerialization.data(withJSONObject: body))
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() {}
}

final class ProviderTests: XCTestCase {
    private let image = Data("skyfloe-fixture-image".utf8)
    private let buttons: [NamedControl.Candidate] = [(1, "AXButton", "Export"), (2, "AXButton", "Retry")]
    private let decision = #"{"observation":"Export visible","plan":["Export"],"action":"click","target":1,"targetLabel":"Export","reason":"Choose Export.","verification":"initial","expectedResult":"The export sheet appears."}"#
    private var transport: URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FixtureTransport.self]
        return URLSession(configuration: config)
    }

    override func tearDown() {
        FixtureTransport.fixture = nil
        super.tearDown()
    }

    func testPreferencesMigrateAndKeepProvidersSeparate() throws {
        let id = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: id))
        defer { defaults.removePersistentDomain(forName: id) }
        defaults.set("my-model:7b", forKey: "localModel")
        defaults.set("12000", forKey: "localPort")
        let preferences = ModelPreferences(defaults: defaults)
        XCTAssertEqual(preferences.active.provider, .ollama)
        XCTAssertEqual(preferences.active.model, "my-model:7b")
        XCTAssertEqual(preferences.active.port, "12000")
        var remote = ModelProfile(.openRouter)
        XCTAssertFalse(remote.sendImages)
        remote.model = "organization/model:free"
        remote.sendImages = true
        try preferences.select(remote)
        XCTAssertEqual(ModelPreferences(defaults: defaults).active, remote)
        XCTAssertEqual(preferences.profile(for: .ollama).port, "12000")
        XCTAssertFalse(preferences.profile(for: .openAI).sendImages)
        let empty = ModelProfile(.compatible)
        XCTAssertThrowsError(try preferences.select(empty))
        XCTAssertEqual(preferences.active, remote)
    }

    func testCustomServerTransportAndKeyBoundaries() throws {
        var entry = ModelProfile(.compatible)
        entry.model = "local-vlm"
        for bad in ["http://example.com/v1", "http://localhost.example.com/v1", "https://key@host/v1",
                    "https://host/?key=value", "https://host/#secret", "file:///v1", "http://127.0.0.1:0/v1"] {
            entry.endpoint = bad
            XCTAssertThrowsError(try entry.validate(), bad)
            XCTAssertNil(entry.keyAccount)
        }
        entry.endpoint = "http://127.0.0.1:8080"
        XCTAssertTrue(entry.isLocal)
        XCTAssertEqual(try entry.baseURL().path, "/v1")
        entry.endpoint = "https://gpu.example.net/inference/v1/chat/completions"
        let server = try XCTUnwrap(entry.keyAccount)
        XCTAssertFalse(entry.isLocal)
        let request = try ModelClient(profile: entry, key: "test").request("chat/completions", json: [:])
        XCTAssertEqual(request.url?.absoluteString, entry.endpoint)
        entry.endpoint = "https://gpu.example.net/inference/v1/"
        XCTAssertEqual(entry.keyAccount, server)
        entry.endpoint = "https://new.example.net/inference/v1/"
        XCTAssertNotEqual(entry.keyAccount, server)
        XCTAssertNil(try ModelClient(profile: entry, key: "").request("models").value(forHTTPHeaderField: "Authorization"))
        for provider in [ModelProvider.anthropic, .openAI, .openRouter] {
            XCTAssertThrowsError(try ModelClient(profile: .init(provider), key: "").request("models"))
        }
        var port = ModelProfile(.lmStudio)
        port.port = "1234/path"
        XCTAssertThrowsError(try port.validate(requireModel: false))
    }

    func testRemoteImageRequestsAreBlockedBeforeTransport() async throws {
        FixtureTransport.fixture = { _ in XCTFail("No image may leave this process"); return (200, [:]) }
        for kind in [ModelProvider.openAI, .anthropic, .openRouter, .compatible] {
            var profile = ModelProfile(kind)
            profile.model = "test"
            profile.endpoint = "https://gpu.example.net/v1"
            let client = ModelClient(profile: profile, key: "fixture", session: transport)
            do {
                _ = try await client.decide(task: "Select Export", mode: .control, app: "Editor", controls: buttons,
                                            history: [], image: image)
                XCTFail("Expected disabled screenshot error")
            } catch { XCTAssertTrue(error.localizedDescription.contains("Screen images are off")) }
        }
    }

    @MainActor
    func testEveryHTTPProviderCanProposeTheSameVerifiedTarget() async throws {
        let id = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: id))
        defer { defaults.removePersistentDomain(forName: id) }
        let log = DebugLog(defaults: defaults)
        log.enabled = true
        for (provider, path) in [(ModelProvider.openAI, "https://api.openai.com/v1/responses"),
                                 (.anthropic, "https://api.anthropic.com/v1/messages"),
                                 (.openRouter, "https://openrouter.ai/api/v1/chat/completions"),
                                 (.compatible, "https://gpu.example.net/v1/chat/completions"),
                                 (.lmStudio, "http://127.0.0.1:1234/v1/chat/completions"),
                                 (.ollama, "http://127.0.0.1:11434/api/chat")] {
            var profile = ModelProfile(provider)
            profile.sendImages = true
            profile.model = "test"
            profile.endpoint = "https://gpu.example.net/v1"
            let reply = decision
            let wrapped = "{\"decision\":" + reply + "}"
            let client = ModelClient(profile: profile, key: "fixture-private-string", log: log, session: transport)
            FixtureTransport.fixture = { request in
                XCTAssertEqual(request.url?.absoluteString, path)
                XCTAssertEqual(request.httpMethod, "POST")
                XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"),
                               provider == .anthropic || provider == .ollama ? nil : "Bearer fixture-private-string")
                switch provider {
                case .openAI:
                    return (200, ["status": "completed", "output": [["type": "message", "content": [["type": "output_text", "text": wrapped]]]]])
                case .anthropic:
                    XCTAssertEqual(request.value(forHTTPHeaderField: "x-api-key"), "fixture-private-string")
                    XCTAssertNotNil(request.value(forHTTPHeaderField: "anthropic-version"))
                    return (200, ["content": [["type": "text", "text": wrapped]], "stop_reason": "end_turn"])
                case .ollama:
                    return (200, ["message": ["content": reply]])
                default:
                    return (200, ["choices": [["message": ["content": wrapped]]]])
                }
            }
            let query = ModelPrompt(system: "Test", user: "Select Export", tokens: 200, image: image,
                                    schema: Decision.schema(mode: .control, controls: buttons, hasHistory: false, requested: nil))
            let body = try query.payload(for: profile)
            let json = String(decoding: try JSONSerialization.data(withJSONObject: body, options: .withoutEscapingSlashes), as: UTF8.self)
            XCTAssertTrue(json.contains(image.base64EncodedString()))
            XCTAssertFalse(json.contains("fixture-private-string"))
            if provider != .ollama {
                XCTAssertFalse(json.contains("oneOf"))
                XCTAssertTrue(json.contains("anyOf"))
                XCTAssertFalse(json.contains("num_ctx"))
            }
            switch provider {
            case .openAI:
                XCTAssertTrue(json.contains("input_image"))
                XCTAssertEqual(body["store"] as? Bool, false)
                XCTAssertNotNil(body["text"])
            case .anthropic:
                XCTAssertTrue(json.contains("media_type"))
                XCTAssertNotNil(body["output_config"])
            case .ollama: XCTAssertNotNil(body["format"])
            default:
                XCTAssertTrue(json.contains("image_url"))
                XCTAssertNotNil(body["response_format"])
            }
            let action = try await client.decide(task: "Select Export", mode: .control, app: "Editor",
                                                 controls: buttons, history: [], image: image)
            XCTAssertEqual(action.action, .click)
            XCTAssertEqual(action.target, 1)
        }
        XCTAssertFalse(log.text.contains(image.base64EncodedString()))
        XCTAssertFalse(log.text.contains("fixture-private-string"))
        XCTAssertTrue(log.text.contains("image omitted"))
    }

    func testUnconstrainedServerStillValidatesResponses() async throws {
        var profile = ModelProfile(.compatible)
        profile.endpoint = "https://host.example/v1"
        profile.model = "custom"
        profile.useSchema = false
        profile.sendImages = true
        let query = ModelPrompt(system: "Test", user: "Hi", tokens: 25, schema: TaskPlan.schema)
        let payload = try query.payload(for: profile)
        XCTAssertNil(payload["response_format"])
        XCTAssertTrue(try query.instruction(structured: false).contains("JSON object"))
        let invalid = decision.replacingOccurrences(of: "\"target\":1", with: "\"target\":99")
        FixtureTransport.fixture = { _ in (200, ["choices": [["message": ["content": invalid]]]]) }
        let client = ModelClient(profile: profile, key: "", session: transport)
        do {
            _ = try await client.decide(task: "Select Export", mode: .control, app: "Editor", controls: buttons,
                                        history: [], image: image)
            XCTFail("Invalid target accepted")
        } catch SkyFloeError.targetUnavailable {}
    }

    func testIncompatibleAndFailedResponsesAreNotActions() throws {
        XCTAssertThrowsError(try ModelClient.reply(["status": "incomplete"], provider: .openAI))
        XCTAssertThrowsError(try ModelClient.reply(["stop_reason": "refusal"], provider: .anthropic))
        XCTAssertThrowsError(try ModelClient.reply(["choices": [["finish_reason": "length"]]], provider: .openRouter))
        let client = ModelClient(profile: ModelProfile(.openAI))
        for code in [302, 401, 403, 429, 500] {
            let url = try client.profile.baseURL()
            let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: nil))
            XCTAssertThrowsError(try client.check(response, data: Data("my-secret".utf8))) { error in
                XCTAssertFalse(error.localizedDescription.contains("my-secret"))
                XCTAssertTrue(error.localizedDescription.contains(String(code)))
            }
        }
    }

    func testDiscoveryAndSyntheticConnectionTest() async throws {
        FixtureTransport.fixture = { request in
            if request.url?.path == "/api/tags" {
                return (200, ["models": [["name": "local:latest"], ["name": "hidden", "remote_host": "example"],
                                         ["name": "remote-cloud"], ["name": "other", "remote_model": "cloud"]]])
            }
            if request.url?.path == "/v1/models" {
                return (200, ["data": [["id": "b"], ["id": "a"], ["id": "a"]]])
            }
            return (200, ["choices": [["message": ["content": "{\"status\":\"ok\"}"]]]])
        }
        let local = try await ModelClient(profile: .init(.ollama), session: transport).models()
        XCTAssertEqual(local, ["local:latest"])
        var profile = ModelProfile(.lmStudio)
        profile.model = "a"
        let client = ModelClient(profile: profile, key: "", session: transport)
        let names = try await client.models()
        XCTAssertEqual(names, ["a", "b"])
        try await client.testConnection()
    }

    func testCodexCatalogAndEfforts() throws {
        let options: [JSONObject] = [
            ["model": "small", "supportedReasoningEfforts": [["reasoningEffort": "low"], ["reasoningEffort": "high"]]],
            ["id": "secret", "hidden": true],
            ["slug": "hidden", "visibility": "hide"],
            ["slug": "cached", "visibility": "list", "supported_reasoning_levels": [["effort": "medium"]]]
        ]
        let models = CodexModel.parse(options)
        XCTAssertEqual(models.map(\.name), ["small", "cached"])
        XCTAssertEqual(models.map(\.efforts), [["low", "high"], ["medium"]])
    }

    func testInstalledCodexCatalog() async throws {
        guard ProcessInfo.processInfo.environment["SKYFLOE_CODEX_CATALOG"] == "1" else { throw XCTSkip("Opt-in Codex model discovery.") }
        let catalog = try await CodexCLI.catalog("")
        XCTAssertFalse(catalog.isEmpty)
        XCTAssertTrue(catalog.contains { !$0.efforts.isEmpty })
        print("Codex catalog returned \(catalog.count) models via model/list.")
    }

    func testCodexUsesPrivateTemporaryFilesAndPassesDataViaStdin() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let stub = dir.appendingPathComponent("codex")
        let script = #"""
        #!/bin/sh
        set -eu
        case "$*" in *--ephemeral*--ignore-user-config*"--sandbox read-only"*) ;; *) exit 2 ;; esac
        case "$*" in *private-prompt*) exit 3 ;; esac
        while [ "$#" -gt 0 ]; do
          case "$1" in
            --image) test -s "$2"; image=yes ;;
            --output-schema) test -s "$2"; schema=yes ;;
            --output-last-message) out="$2" ;;
          esac
          shift
        done
        test "$image" = yes && test "$schema" = yes
        grep -q private-prompt
        printf '%s' "$PWD" > "$(dirname "$0")/cwd"
        printf '%s' '{"answer":"blue"}' > "$out"
        """#
        try script.write(to: stub, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: stub.path)
        var profile = ModelProfile(.codex)
        profile.executable = stub.path
        profile.sendImages = true
        let client = ModelClient(profile: profile)
        let reply = try await client.decide(task: "What color is private-prompt?", mode: .guide, app: "Test",
                                            controls: [], history: [], image: image)
        XCTAssertEqual(reply.reason, "blue")
        let cwd = try String(contentsOf: dir.appendingPathComponent("cwd"), encoding: .utf8)
        XCTAssertFalse(FileManager.default.fileExists(atPath: cwd))
        XCTAssertThrowsError(try CodexCLI.binary("/bin/sh"))
    }
}
