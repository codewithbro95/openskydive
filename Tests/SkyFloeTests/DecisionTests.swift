import CoreGraphics
import XCTest
@testable import SkyFloe

final class DecisionTests: XCTestCase {
    func testCoordinatesStayOnTheSelectedDisplay() throws {
        let item = Decision(action: .point, reason: "Test", x: 1000, y: 1000)
        let bounds = CGRect(x: -1920, y: -100, width: 1920, height: 1080)
        try item.validate(in: .guide)
        XCTAssertEqual(item.point(in: bounds), CGPoint(x: -1, y: 979))
    }

    func testGuideRejectsAllMutations() {
        for action in [Decision.Action.click, .type, .key, .open, .scroll] {
            XCTAssertThrowsError(try Decision(action: action, reason: "Test", x: 0, y: 0, text: "return").validate(in: .guide))
        }
    }

    func testDecisionRejectsOutOfRangeAndUnsupportedShortcuts() {
        XCTAssertThrowsError(try Decision(action: .click, reason: "Click", x: -1, y: 100).validate(in: .control))
        XCTAssertThrowsError(try Decision(action: .key, reason: "Quit", text: "cmd+q").validate(in: .control))
    }

    @MainActor
    func testDirectLaunchOnlyMatchesAnExplicitKnownApp() {
        XCTAssertEqual(SpokenIntent.appName("open calculator"), "Calculator")
        XCTAssertNil(SpokenIntent.appName("Open Calculator and multiply 9 by 3"))
        XCTAssertNil(SpokenIntent.appName("Open /tmp/untrusted.app"))
    }

    func testNamedControlSequenceUsesDistinctLabelsInOrder() throws {
        let plan = try XCTUnwrap(NamedControl.plan(
            "Click All Clear in Calculator, then click 7, then click Equals.",
            mode: .control
        ))
        XCTAssertEqual(plan.map(\.label), ["all clear", "7", "equals"])
        XCTAssertEqual(plan.first?.app, "calculator")
        let controls = [(id: 1, role: "AXButton", label: "Equals"), (id: 2, role: "AXButton", label: "7")]
        XCTAssertEqual(plan[1].resolve(controls)?.target, 2)
        XCTAssertNil(plan[1].resolve(controls + [controls[1]]))
        XCTAssertNil(NamedControl.plan("Click 7 and send the result", mode: .control))
        XCTAssertNil(NamedControl.plan("Click Equals", mode: .guide))
        XCTAssertEqual(NamedControl.plan("Point to the Equals button in Calculator.", mode: .guide)?.first?.label, "equals")
    }

    func testModelTargetsAreGroundedOnlyForUniqueExplicitFirstSteps() {
        let controls: [NamedControl.Candidate] = [(1, "AXButton", "Save"), (2, "AXButton", "Clear")]
        func match(_ app: String, history: [String] = [], candidates: [NamedControl.Candidate]? = nil) throws -> Decision? {
            try NamedControl.firstTarget(request: "Click the Clear button in Screen Test. Use its label.",
                                         mode: .control, app: app, history: history, controls: candidates ?? controls)
        }
        XCTAssertEqual(try match("Screen Test")?.target, 2)
        XCTAssertThrowsError(try match("Screen Test", candidates: controls + [(3, "AXButton", "Clear")]))
        XCTAssertNil(try match("Screen Test", history: ["Clicked Clear."]))
        XCTAssertThrowsError(try match("Other App"))
    }

    func testRemoteModelTagsAreRejected() {
        XCTAssertTrue(ModelClient.isLocalTag("qwen3-vl:2b"))
        XCTAssertFalse(ModelClient.isLocalTag("qwen3-vl:235b-cloud"))
        XCTAssertFalse(ModelClient.isLocalTag("https://remote.example/?cloud"))
    }
}
