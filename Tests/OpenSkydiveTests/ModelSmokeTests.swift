import AppKit
import CoreText
import XCTest
@testable import OpenSkydive

final class ModelSmokeTests: XCTestCase {
    func testRealModelReadsAnImageAndSelectsNativeControls() async throws {
        guard let value = ProcessInfo.processInfo.environment["SKYDIVE_SMOKE_PORT"], let port = Int(value) else {
            throw XCTSkip("Set SKYDIVE_SMOKE_PORT to test a running local Ollama instance.")
        }
        let client = Ollama(port: port, model: Ollama.defaultModel)
        let installed = try await client.isInstalled()
        XCTAssertTrue(installed)
        let response = try await client.answer("What is the capital of Portugal?", context: [])
        XCTAssertTrue(response.localizedCaseInsensitiveContains("Lisbon"), response)
        XCTAssertLessThan(response.count, 145)
        let image = try fixture()
        let clock = ContinuousClock()
        let start = clock.now
        let observation = try await client.decide(
            task: "What color is the solid rectangle? Answer with the name of the color.",
            mode: .guide, app: "Color Test", controls: "", history: [], image: image
        )
        let coldTime = start.duration(to: clock.now)
        XCTAssertTrue([.finish, .point].contains(observation.action))
        XCTAssertTrue(observation.reason.localizedCaseInsensitiveContains("blue"), observation.reason)

        let warmStart = clock.now
        let click = try await client.decide(
            task: "Click the Clear button in Screen Test. Use its numbered accessibility target.",
            mode: .control, app: "Screen Test", controls: "1: AXButton, Save\n2: AXButton, Clear",
            history: [], image: try fixture(buttons: true)
        )
        XCTAssertEqual(click.action, .click)
        XCTAssertEqual(click.target, 2)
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
