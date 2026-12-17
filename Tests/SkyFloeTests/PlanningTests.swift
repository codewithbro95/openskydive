import XCTest
@testable import SkyFloe

final class PlanningTests: XCTestCase {
    func testBrowserFieldMustBelongToPageAndMatchSite() throws {
        XCTAssertTrue(BrowserAccess.canRevealSearch(role: "AXButton", label: "Show search", inPage: true))
        XCTAssertFalse(BrowserAccess.canRevealSearch(role: "AXButton", label: "New Tab", inPage: true))
        XCTAssertFalse(BrowserAccess.canRevealSearch(role: "AXButton", label: "Search", inPage: false))
        XCTAssertTrue(BrowserAccess.isSearchField(role: "AXComboBox", subrole: nil, label: "Search", inPage: true))
        XCTAssertFalse(BrowserAccess.isSearchField(role: "AXTextField", subrole: "AXSearchField", label: "Search", inPage: false))
        XCTAssertFalse(BrowserAccess.isSearchField(role: "AXTextField", subrole: "AXSecureTextField", label: "Search", inPage: true))
        let site = try XCTUnwrap(TaskPlan.address("example.com"))
        XCTAssertTrue(BrowserAccess.sameSite(site, try XCTUnwrap(TaskPlan.address("www.example.com"))))
        XCTAssertFalse(BrowserAccess.sameSite(site, try XCTUnwrap(TaskPlan.address("example.com.other.org"))))
        XCTAssertNil(TaskPlan.address("file:///tmp/other"))
        XCTAssertNil(TaskPlan.address("https://name:password@example.org"))
    }

    func testSkipOnlyRedundantStepsOnCurrentDocument() {
        let plan = TaskPlan(steps: [.init(tool: .open, value: "Firefox"),
                                    .init(tool: .navigate, value: "https://example.org"),
                                    .init(tool: .search, value: "birds")])
        let home = URL(string: "https://www.example.org/")
        XCTAssertEqual(plan.continuing(in: "Firefox", document: home).steps.map(\.tool), [.search])
        XCTAssertEqual(plan.continuing(in: "Safari", document: home), plan)
        for url in ["https://example.org/new", "https://other.org", "https://example.org/?q=abc"] {
            XCTAssertEqual(plan.continuing(in: "Firefox", document: URL(string: url)).steps.map(\.tool), [.navigate, .search])
        }
    }

    @MainActor
    func testIncomingSpeechDoesNotCancelOrReplacePendingCommands() async throws {
        let session = Session()
        defer { session.stop() }
        session.debug.enabled = true
        let requests = ["clear that", "clear the note", "clear the pointer"]
        for request in requests { session.receive(request) }
        try await Task.sleep(for: .milliseconds(160))
        let executed = session.debug.entries.filter { $0.kind == .command && !$0.summary.hasPrefix("Queued") }
        XCTAssertEqual(executed.map(\.summary), requests)
        XCTAssertEqual(session.debug.entries.filter { $0.kind == .result }.count, 3)
        for request in requests { session.receive(request) }
        session.receive("stop")
        try await Task.sleep(for: .milliseconds(60))
        XCTAssertEqual(session.debug.entries.filter { $0.kind == .result }.count, 3)
    }

    private let controls: [NamedControl.Candidate] = [(1, "AXButton", "Save"), (2, "AXButton", "Clear")]
    private var valid: [String: Any] {
        ["observation": "Calculator contains an old result.", "verification": "initial",
         "plan": ["Clear the previous calculation", "Enter the new calculation", "Verify the display"],
         "action": "click", "target": 2, "targetLabel": "Clear",
         "reason": "Clear the previous calculation.", "expectedResult": "The display resets to zero."]
    }

    private func decode(_ object: [String: Any], hasHistory: Bool = false) throws -> Decision {
        let data = try JSONSerialization.data(withJSONObject: object)
        return try Decision.decodeModel(String(decoding: data, as: UTF8.self), mode: .control,
                                        controls: controls, hasHistory: hasHistory)
    }

    func testPlanUsesExactCurrentTargetAndRejectsConflictingArguments() throws {
        XCTAssertEqual(try decode(valid).target, 2)
        for changes: [String: Any] in [["target": 55], ["targetLabel": "Save"], ["x": 300, "y": 20],
                                      ["text": "5x5"], ["plan": []], ["unexpected": true], ["verification": "confirmed"]] {
            XCTAssertThrowsError(try decode(valid.merging(changes) { _, value in value }), "\(changes)")
        }
        var missing = valid
        missing.removeValue(forKey: "expectedResult")
        XCTAssertThrowsError(try decode(missing))
    }

    func testCannotReportCompletionWithoutVerifyingPreviousAction() throws {
        var finish = valid
        finish["action"] = "finish"
        finish["target"] = nil
        finish["targetLabel"] = nil
        finish["verification"] = "uncertain"
        XCTAssertThrowsError(try decode(finish, hasHistory: true))
        var retry = valid
        retry["verification"] = "failed"
        XCTAssertThrowsError(try decode(retry, hasHistory: true))
        finish["verification"] = "confirmed"
        XCTAssertEqual(try decode(finish, hasHistory: true).action, .finish)
    }

    func testModelCannotClickAnArbitraryCoordinate() throws {
        var pixel = valid
        pixel.removeValue(forKey: "target")
        pixel.removeValue(forKey: "targetLabel")
        pixel["x"] = 298
        pixel["y"] = 224
        XCTAssertThrowsError(try decode(pixel))
        pixel["action"] = "point"
        XCTAssertEqual(try decode(pixel).action, .point)
    }

    @MainActor
    func testSpokenNamesResolveInstalledApplicationsWithoutLaunchingThem() async throws {
        for (request, filename) in [("Open Calculator", "Calculator"), ("Launch Activity Monitor", "Activity Monitor"),
                                    ("Hey, could you open VS Code?", "Visual Studio Code"), ("Open Chat GPT", "ChatGPT"),
                                    ("Switch to Spotify", "Spotify"), ("Open Whats App", "WhatsApp")] {
            let name = try XCTUnwrap(SpokenIntent.appName(request))
            if !["Calculator", "Activity Monitor"].contains(filename),
               !FileManager.default.fileExists(atPath: "/Applications/\(filename).app") { continue }
            let url = await DesktopInput.installedApp(name)
            XCTAssertEqual(url?.deletingPathExtension().lastPathComponent, filename, request)
        }
    }

    func testAppDiscoveryFindsNestedAndSpokenNamesWithoutGuessing() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let app = root.appendingPathComponent("Vendor/Tools/Visual Studio Code.app")
        let other = root.appendingPathComponent("Other/Visual Studio Code.app")
        let embedded = app.appendingPathComponent("Contents/Helpers/Internal.app")
        try FileManager.default.createDirectory(at: embedded, withIntermediateDirectories: true)
        let discovered = InstalledApps.discover(in: [root])
        XCTAssertEqual(discovered.map { $0.resolvingSymlinksInPath().path }, [app.resolvingSymlinksInPath().path])
        XCTAssertEqual(InstalledApps.match("visual studio code", in: discovered)?.path, app.resolvingSymlinksInPath().path)
        XCTAssertEqual(InstalledApps.match("VisualStudioCode", in: discovered)?.path, app.resolvingSymlinksInPath().path)
        XCTAssertNil(InstalledApps.match("Visual", in: discovered))
        XCTAssertNil(InstalledApps.match("Visual Studio Code", in: [app, other]))
    }
}
