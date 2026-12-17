import AppKit
import XCTest
@testable import SkyFloe

final class SketchTests: XCTestCase {
    func testIntentKeepsDrawingSeparateFromControl() {
        XCTAssertEqual(Sketch.intent("Can you draw a sailboat on my screen?"), .draw)
        XCTAssertEqual(Sketch.intent("Please explain tides visually"), .draw)
        XCTAssertEqual(Sketch.intent("Circle the Save button"), .annotate)
        XCTAssertEqual(Sketch.intent("How does gravity work?"), .explain)
        XCTAssertEqual(Sketch.intent("Add a label to it", hasSketch: true), .revise)
        XCTAssertNil(Sketch.intent("Move the window", hasSketch: true))
        XCTAssertNil(Sketch.intent("Add five and six", hasSketch: true))
        XCTAssertNil(Sketch.intent("Click Save"))
        XCTAssertNil(Sketch.intent("How are you?"))
        XCTAssertNil(Sketch.intent("Type draw a dog"))
    }

    func testGeometryAndCaptionLimits() throws {
        let empty = Sketch(caption: "I can’t see a match.", marks: [])
        try empty.validate(optional: true)
        XCTAssertThrowsError(try empty.validate(optional: false))
        func validate(_ shape: Sketch.Shape, _ points: [Int], _ label: String = "") throws {
            try Sketch(caption: "", marks: [.init(shape: shape, color: .gold, points: points, text: label)])
                .validate(optional: false)
        }
        try validate(.arrow, [0, 0, 1000, 1000])
        try validate(.label, [20, 100], "Start")
        try validate(.curve, [0, 0, 120, 10, 160, 20, 200, 80])
        XCTAssertThrowsError(try validate(.curve, [100, 120, 440, 310]))
        XCTAssertThrowsError(try validate(.box, [1, 2, 3, 1001]))
        XCTAssertThrowsError(try validate(.label, [10, 20]))
        XCTAssertThrowsError(try validate(.label, [10, 20], "a\nb"))
        XCTAssertThrowsError(try validate(.path, [10, 20, 30, 40, 50]))
        XCTAssertThrowsError(try validate(.path, Array(repeating: 0, count: 130)))
        let many = Sketch(caption: "", marks: Array(repeating: .init(shape: .ellipse, color: .mint,
                                                                       points: [0, 1, 2, 3], text: ""), count: 41))
        XCTAssertThrowsError(try many.validate(optional: false))
    }

    @MainActor
    func testCanvasUsesScreenCoordinatesAndPassesThroughClicks() throws {
        let sketch = Sketch(caption: "Example", marks: [
            .init(shape: .line, color: .gold, points: [100, 200, 800, 900], text: ""),
            .init(shape: .label, color: .mint, points: [0, 0], text: "Start")
        ])
        let view = SketchView(sketch, size: CGSize(width: 1440, height: 900), scale: 2)
        XCTAssertTrue(view.isFlipped)
        XCTAssertNil(view.hitTest(.zero))
        let layer = try XCTUnwrap(view.layer?.sublayers?.compactMap { $0 as? CAShapeLayer }.first)
        XCTAssertEqual(layer.path?.boundingBox, CGRect(x: 144, y: 180, width: 1008, height: 630))
        XCTAssertTrue(view.bounds.contains(try XCTUnwrap(view.subviews.first).frame))
    }

    func testLocalModelDraws() async throws {
        guard let value = ProcessInfo.processInfo.environment["SKYFLOE_SMOKE_PORT"], let port = Int(value)
        else { throw XCTSkip("Set SKYFLOE_SMOKE_PORT to test local sketches.") }
        let sketch = try await ModelClient(localPort: port).sketch(
            "Draw one blue arrow pointing right from the left to the right.", intent: .draw,
            previous: nil, image: nil, size: CGSize(width: 1440, height: 900))
        try sketch.validate(optional: false)
        let arrow = try XCTUnwrap(sketch.marks.first(where: { $0.shape == .arrow }))
        XCTAssertEqual(arrow.color, .blue)
        XCTAssertLessThan(arrow.points[0], arrow.points[2])
        XCTAssertGreaterThan(arrow.points[1], 0)
    }

    func testCompactArtworkIsVisibleAndCentered() {
        let tiny = Sketch(caption: "Small", marks: [.init(shape: .arrow, color: .gold, points: [0, 0, 100, 0], text: "")])
        XCTAssertEqual(tiny.fitted().marks.first?.points, [210, 500, 790, 500])
    }
}
