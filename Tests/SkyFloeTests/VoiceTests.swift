import XCTest
@testable import SkyFloe

final class VoiceTests: XCTestCase {
    func testSpokenArithmeticGoesToPlanner() throws {
        for phrase in ["Can you calculate what is five times three?", "5 × 3", "5 x 3", "What's 5*3?",
                       "Hey SkyFloe, could you multiply five by three?", "Hey Sky Flow, multiply five by three.", "Open Calculator and calculate 5 times 3.",
                       "How much is five times three for me?", "What’s five times three?", "Multiply 5 times 3.",
                       "Open calculator and multiply five times three."] {
            XCTAssertEqual(SpokenIntent.route(phrase), .desktop, phrase)
        }
    }

    func testConversationCannotFallThroughIntoDesktopControl() {
        for phrase in ["Hey, how you doing?", "I'm doing well, thanks", "That's interesting", "Tell me a joke",
                       "I use Calculator a lot", "What apps can you open?", "What is a button?",
                       "Write a poem about the ocean", "How does this work?", "And what about tomorrow?", "Close enough", "Check this out", "Start a conversation"] {
            XCTAssertEqual(SpokenIntent.route(phrase), .conversation, phrase)
        }
        for phrase in ["Open Calculator", "Could you click the Clear button?", "I want you to open Notes",
                       "Multiply 5 times 5", "Scroll down", "Please type hello", "Draft an email"] {
            XCTAssertEqual(SpokenIntent.route(phrase), .desktop, phrase)
        }
        for phrase in ["What's on this screen?", "What do you see?", "What is this app?"] {
            XCTAssertEqual(SpokenIntent.route(phrase), .screenQuestion, phrase)
        }
    }

    func testDisplayVerificationRejectsUnfinishedExpressions() {
        XCTAssertEqual(ControlPlan.output(from: ["5 × 3 = 15"], before: ["5 × 3"]), "15")
        XCTAssertNil(ControlPlan.output(from: ["15 × 5 ×"], before: []))
        XCTAssertNil(ControlPlan.output(from: ["15"], before: ["15"]))
        XCTAssertNil(ControlPlan.output(from: ["15", "24"], before: []))
    }

    func testVoicePausesAndAddressing() {
        XCTAssertGreaterThan(SpokenIntent.silenceMilliseconds(after: "send an email to"),
                             SpokenIntent.silenceMilliseconds(after: "open calculator"))
        XCTAssertEqual(SpokenIntent.appName("Hey, could you open VS Code?"), "Visual Studio Code")
        XCTAssertEqual(SpokenIntent.appName("Switch to Spotify."), "Spotify")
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
