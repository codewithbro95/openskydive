import XCTest
@testable import SkyFloe

final class VoiceTests: XCTestCase {
    func testSpokenCalculatorExamplesUseRealButtonNames() throws {
        for phrase in ["Can you calculate what is five times three?", "5 × 3", "5 x 3", "What's 5*3?",
                       "Hey SkyFloe, could you multiply five by three?", "Hey Sky Flow, multiply five by three.", "Open Calculator and calculate 5 times 3.",
                       "How much is five times three for me?", "What’s five times three?"] {
            let calculation = try XCTUnwrap(CalculatorRequest(phrase), phrase)
            XCTAssertEqual(calculation.buttons, ["All Clear", "5", "Multiply", "3", "Equals"], phrase)
            XCTAssertTrue(calculation.matchesDisplay("15"))
            XCTAssertFalse(calculation.matchesDisplay("3"))
        }
        XCTAssertNil(CalculatorRequest("Type five times three"))
        XCTAssertNil(CalculatorRequest("What's five times three plus two?"))
        XCTAssertNil(CalculatorRequest("Click five times"))
    }

    func testDecimalAndSpokenNumbers() throws {
        let number = try XCTUnwrap(CalculatorRequest("one hundred and twenty-three point five minus twenty"))
        XCTAssertEqual(number.left, "123.5")
        XCTAssertTrue(number.matchesDisplay("103,5"))
        XCTAssertTrue(try XCTUnwrap(CalculatorRequest("Divide 6 by 2")).matchesDisplay("3"))
        XCTAssertEqual(DesktopAccess.calculatorNumber("5×3=15"), "15")
        XCTAssertNil(DesktopAccess.calculatorNumber("5×3"))
        XCTAssertNil(DesktopAccess.calculatorNumber("5+3"))
    }

    func testVoicePausesAndAddressing() {
        XCTAssertGreaterThan(SpokenIntent.silenceMilliseconds(after: "send an email to"),
                             SpokenIntent.silenceMilliseconds(after: "open calculator"))
        XCTAssertEqual(SpokenIntent.appName("Open the calculator, please."), "Calculator")
        XCTAssertEqual(SpokenIntent.appName("Open up my calculator."), "Calculator")
        XCTAssertGreaterThan(SpokenIntent.silenceMilliseconds(after: "can you calculate what is 5"),
                             SpokenIntent.silenceMilliseconds(after: "can you calculate what is 5 times 3"))
        XCTAssertEqual(SpokenIntent.appName("Could you open Chrome?"), "Google Chrome")
        XCTAssertEqual(SpokenIntent.instruction("Hey Sky Flow, could you please open Calculator?"), "open Calculator?")
        XCTAssertEqual(SpokenIntent.literalText("Type Hello, Andrew."), "Hello, Andrew.")
        XCTAssertTrue(SpokenIntent.isQuestion("What's the capital of Portugal?"))
        XCTAssertTrue(SpokenIntent.refersToScreen("What do you see on this screen?"))
        XCTAssertFalse(SpokenIntent.refersToScreen("What is a hummingbird?"))
    }

    func testSiteAndBrowser() throws {
        let site = try XCTUnwrap(SpokenIntent.webAddress("Go to example dot com in Chrome."))
        XCTAssertEqual(site.url.absoluteString, "https://example.com")
        XCTAssertEqual(site.browser, "Google Chrome")
        XCTAssertNil(SpokenIntent.webAddress("Open Calculator"))
        XCTAssertNil(SpokenIntent.webAddress("Open file:///tmp/a.com"))
        XCTAssertNil(SpokenIntent.webAddress("Go to https://name:password@example.com"))
    }

    func testMailTurnOrderingAndExplicitSendIntent() throws {
        var request = try XCTUnwrap(MailRequest("Can you send an email?"))
        XCTAssertTrue(request.send)
        XCTAssertEqual(request.question, "Who should I email?")
        request.addAnswer("To Andrew.")
        XCTAssertEqual(request.recipient, "Andrew")
        XCTAssertEqual(request.question, "What should the email say?")
        request.addAnswer("Tell him I’ll be there at three.")
        XCTAssertEqual(request.body, "I’ll be there at three.")
        XCTAssertNil(request.question)
        let draft = try XCTUnwrap(MailRequest("Write an email to Alex saying Please send the slides."))
        XCTAssertEqual(draft.recipient, "Alex")
        XCTAssertEqual(draft.body, "Please send the slides.")
        XCTAssertFalse(draft.send)
        XCTAssertEqual(MailRequest("Email Alex at example dot com.")?.recipient, "Alex@example.com")
        XCTAssertNil(MailRequest("What is an email?"))
    }

    func testGuideCanAskForClarification() throws {
        try Decision(action: .ask, reason: "Which button?").validate(in: .guide)
        XCTAssertThrowsError(try Decision(action: .ask, reason: "").validate(in: .control))
    }
}
