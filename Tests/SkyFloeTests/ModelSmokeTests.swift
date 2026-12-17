import AppKit
import CoreText
import XCTest
@testable import SkyFloe

final class ModelSmokeTests: XCTestCase {
    @MainActor
    func testCompatibleLocalServer() async throws {
        guard let port = ProcessInfo.processInfo.environment["SKYFLOE_COMPATIBLE_PORT"], Int(port) != nil else {
            throw XCTSkip("Set SKYFLOE_COMPATIBLE_PORT to exercise a loopback Chat Completions endpoint.")
        }
        var config = ModelProfile(.compatible)
        config.endpoint = "http://127.0.0.1:\(port)/v1"
        config.model = ProcessInfo.processInfo.environment["SKYFLOE_COMPATIBLE_MODEL"] ?? ModelProvider.ollama.defaultModel
        let client = ModelClient(profile: config, key: "")
        let models = try await client.models()
        XCTAssertTrue(models.contains(config.model))
        try await client.testConnection()
        let plan = try await client.plan("Launch Notes and create a note titled Shopping", app: "Finder", context: [])
        XCTAssertEqual(plan.steps.map(\.tool), [.open, .interact])
        config.sendImages = true
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let log = DebugLog(defaults: defaults)
        log.enabled = true
        defer {
            for entry in log.entries where entry.kind == .response || entry.kind == .error {
                print(entry.line)
            }
        }
        let visual = ModelClient(profile: config, key: "", log: log)
        let click = try await visual.decide(
            task: "Select the button that clears the input. Click its numbered accessibility target.",
            mode: .control, app: "Screen Test", controls: [(1, "AXButton", "Save"), (2, "AXButton", "Clear")],
            history: [], image: try fixture(buttons: true))
        XCTAssertEqual(click.action, .click)
        XCTAssertEqual(click.target, 2)
    }

    func testOrderedPlansOnInstalledModel() async throws {
        guard let value = ProcessInfo.processInfo.environment["SKYFLOE_SMOKE_PORT"], let port = Int(value) else {
            throw XCTSkip("Set SKYFLOE_SMOKE_PORT for local planning.")
        }
        let client = ModelClient(localPort: port)
        let installed = try await client.isInstalled()
        guard installed else { return XCTFail("Missing local model") }
        let buttons = ["Clear", "Percent", "Divide", "Multiply", "Subtract", "Add", "Equals"] + (0...9).map(String.init)
        let batch = try await client.controls(goal: "Multiply five times three", app: "Calculator",
                                              buttons: buttons, state: ["15×5×"])
        print(batch)
        XCTAssertEqual(batch.labels, ["Clear", "5", "Multiply", "3", "Equals"])

        let next = try await client.controls(goal: "8 plus 9", app: "Calculator",
                                            buttons: ["All Clear"] + buttons.dropFirst(), state: ["0"])
        print(next)
        XCTAssertEqual(next.labels, ["All Clear", "8", "Add", "9", "Equals"])
        let fresh = try await client.controls(goal: "5 times 5", app: "Calculator",
                                              buttons: ["All Clear"] + buttons.dropFirst(), state: ["0"])
        XCTAssertEqual(fresh.labels, ["All Clear", "5", "Multiply", "5", "Equals"])

        let examples: [(String, String, [TaskPlan.Tool])] = [
            ("Open Safari and then go to YouTube and search for piano lessons", "Finder", [.open, .navigate, .search]),
            ("Go to YouTube", "Safari", [.navigate]),
            ("Search for piano lessons", "Safari", [.search]),
            ("Go to Vimeo and then search for city lights", "Safari", [.navigate, .search]),
            ("Open Calculator and multiply 5 times five", "Safari", [.open, .interact]),
            ("Can you calculate what is five times three?", "Finder", [.open, .interact]),
            ("Launch Notes and create a note titled Shopping", "Finder", [.open, .interact])
        ]
        for (request, app, tools) in examples {
            var history: [String] = []
            if request == "Go to YouTube" { history = ["Opened Safari."] }
            if request == "Search for piano lessons" { history = ["Opened Safari.", "Opened www.youtube.com."] }
            let current = history.count == 2 ? URL(string: "https://www.youtube.com/") : nil
            let plan = try await client.plan(request, app: app, context: history, document: current)
            print(request, plan.steps)
            XCTAssertEqual(plan.steps.map(\.tool), tools)
            if request.contains("YouTube") {
                let url = plan.steps.first { $0.tool == .navigate }.flatMap { TaskPlan.address($0.value) }
                XCTAssertTrue(["youtube.com", "www.youtube.com"].contains(url?.host ?? ""))
            }
            if tools.contains(.search) {
                XCTAssertEqual(plan.steps.last?.value.lowercased(), request.contains("Vimeo") ? "city lights" : "piano lessons")
            }
        }
    }

    @MainActor
    func testRealModelReadsAnImageAndSelectsNativeControls() async throws {
        guard let value = ProcessInfo.processInfo.environment["SKYFLOE_SMOKE_PORT"], let port = Int(value) else {
            throw XCTSkip("Set SKYFLOE_SMOKE_PORT to test a running local Ollama instance.")
        }
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let log = DebugLog(defaults: defaults)
        log.enabled = true
        defer {
            for entry in log.entries where entry.kind == .response || entry.kind == .error {
                print(entry.line)
            }
        }
        let client = ModelClient(localPort: port, log: log)
        let installed = try await client.isInstalled()
        XCTAssertTrue(installed)
        let response = try await client.answer("What is the capital of Portugal?", context: [])
        XCTAssertTrue(response.localizedCaseInsensitiveContains("Lisbon"), response)
        XCTAssertLessThan(response.count, 145)
        XCTAssertTrue(log.text.contains("What is the capital of Portugal?"))
        XCTAssertTrue(log.text.contains(response))
        XCTAssertNil(log.waitingSince)
        let conversational = try await client.answer("I'm doing well, thanks. How about you?", context: [])
        XCTAssertFalse(conversational.contains("\"action\""), conversational)
        XCTAssertFalse(conversational.contains("\"target\""), conversational)
        let image = try fixture()
        let clock = ContinuousClock()
        let start = clock.now
        let observation = try await client.decide(
            task: "What color is the solid rectangle? Answer with the name of the color.",
            mode: .guide, app: "Color Test", controls: [], history: [], image: image
        )
        let coldTime = start.duration(to: clock.now)
        XCTAssertTrue(log.text.contains("image omitted"))
        XCTAssertFalse(log.text.contains(String(image.base64EncodedString().prefix(40))))
        XCTAssertTrue(log.text.contains(observation.reason))
        XCTAssertEqual(observation.action, .finish)
        XCTAssertTrue(observation.reason.localizedCaseInsensitiveContains("blue"), observation.reason)

        let warmStart = clock.now
        let click = try await client.decide(
            task: "Select the button that clears the input. Click its numbered accessibility target.",
            mode: .control, app: "Screen Test", controls: [(1, "AXButton", "Save"), (2, "AXButton", "Clear")],
            history: [], image: try fixture(buttons: true)
        )
        XCTAssertEqual(click.action, .click)
        XCTAssertEqual(click.target, 2)
        XCTAssertEqual(click.targetLabel, "Clear")
        XCTAssertNotNil(click.observation)
        XCTAssertFalse(click.plan?.isEmpty ?? true)
        XCTAssertNotNil(click.expectedResult)
        print("Local model · color observation in \(coldTime) · AX target \(click.target ?? -1) in \(warmStart.duration(to: clock.now))")
    }

    private func fixture(buttons: Bool = false) throws -> Data {
        let context = try XCTUnwrap(CGContext(data: nil, width: 640, height: 480,
            bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(red: 0.94, green: 0.94, blue: 0.94, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 640, height: 480))
        context.setFillColor(red: 0.08, green: 0.25, blue: 0.95, alpha: 1)
        context.fill(CGRect(x: 440, y: 298, width: 94, height: 74))
        if buttons {
            for (index, label) in ["Save", "Clear"].enumerated() {
                let x = 68 + index * 190
                context.setFillColor(red: 0.79, green: 0.81, blue: 0.83, alpha: 1)
                context.fill(CGRect(x: x, y: 100, width: 138, height: 72))
                let text = NSAttributedString(string: label, attributes: [
                    .font: NSFont.systemFont(ofSize: 24), .foregroundColor: NSColor.black
                ])
                context.textPosition = CGPoint(x: x + 36, y: 126)
                CTLineDraw(CTLineCreateWithAttributedString(text), context)
            }
        }
        let image = try XCTUnwrap(context.makeImage())
        return try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [:]))
    }
}
