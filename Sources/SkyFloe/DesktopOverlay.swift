import AppKit
import SwiftUI

@MainActor
final class DesktopOverlay {
    private let takeover: Takeover

    init(takeover: Takeover) { self.takeover = takeover }

    private var panel: NSPanel?
    private var canvas: NSPanel?
    private(set) var drawing: Sketch?
    private var pointer: NSPanel?
    private var cursor: NSPanel?
    private var cursorHost: NSHostingView<AgentCursor>?
    private var cursorLocation: CGPoint?
    private var cursorDisplay: CGDirectDisplayID?
    private var pulse = false
    private var displayID: CGDirectDisplayID?
    private var notePanel: NSPanel?
    private var captionPanel: NSPanel?
    private var launchPanel: NSPanel?

    func show(session: Session, screen: NSScreen?) {
        if panel == nil {
            panel = host(VoiceHUD(session: session).preferredColorScheme(.dark))
            captionPanel = host(LiveCaptions(voice: session.voice).preferredColorScheme(.dark))
            captionPanel?.ignoresMouseEvents = true
            notePanel = host(ScreenNote(session: session).preferredColorScheme(.dark))
        }
        if let screen, displayID != screen.displayID { clearSketch(); displayID = screen.displayID }
        place()
        panel?.orderFrontRegardless()
        captionPanel?.orderFrontRegardless()
        updateNote(session)
    }

    func updateNote(_ session: Session) {
        notePanel?.ignoresMouseEvents = !session.takeover.pending
        if session.note != nil || session.takeover.pending {
            notePanel?.orderFrontRegardless()
        } else {
            notePanel?.orderOut(nil)
        }
    }

    func move(to id: CGDirectDisplayID) {
        displayID = id
        place()
    }

    func showLaunchTile(icon: NSImage, name: String, on screen: NSScreen) -> CGPoint {
        hideLaunchTile()
        let launch = host(AppLaunchTile(icon: icon, name: name).preferredColorScheme(.dark))
        launch.ignoresMouseEvents = true
        let available = screen.visibleFrame
        let origin = CGPoint(x: available.midX - 93.5, y: available.minY + 27)
        launch.setFrame(CGRect(origin: origin, size: CGSize(width: 187, height: 52)), display: true)
        launch.orderFrontRegardless()
        launchPanel = launch
        let quartz = CGDisplayBounds(screen.displayID)
        return CGPoint(x: origin.x + 30 - screen.frame.minX + quartz.minX,
                       y: screen.frame.maxY - origin.y - 26 + quartz.minY)
    }

    func hideLaunchTile() {
        launchPanel?.orderOut(nil)
        launchPanel = nil
    }

    private func host<V: View>(_ rootView: V) -> NSPanel {
        let result = makePanel()
        result.contentView = FirstClickHostingView(rootView: rootView)
        return result
    }

    func clearSketch() {
        canvas?.orderOut(nil)
        canvas = nil
        drawing = nil
        place()
    }

    func draw(_ sketch: Sketch, on screen: NSScreen) {
        clearSketch()
        guard !sketch.marks.isEmpty else { return }
        let panel = makePanel()
        panel.ignoresMouseEvents = true
        panel.level = .floating
        panel.setFrame(screen.frame, display: false)
        panel.contentView = SketchView(sketch, size: screen.frame.size, scale: screen.backingScaleFactor)
        panel.orderFrontRegardless()
        canvas = panel
        drawing = sketch
        move(to: screen.displayID)
    }

    func clearPointer() {
        pointer?.orderOut(nil)
        pointer = nil
    }

    func point(at point: CGPoint, on id: CGDirectDisplayID) {
        clearPointer()
        guard let screen = NSScreen.screens.first(where: { $0.displayID == id }) else { return }
        let marker = makePanel()
        marker.ignoresMouseEvents = true
        let host = NSHostingView(rootView:
            ZStack {
                Circle().strokeBorder(.black.opacity(0.65), lineWidth: 6)
                Circle().strokeBorder(FlightColors.aqua, lineWidth: 3)
                Circle().fill(FlightColors.aqua).frame(width: 5, height: 5)
            }
            .padding(3).frame(width: 52, height: 52)
            .accessibilityHidden(true)
        )
        marker.contentView = host
        let center = screen.appKitPoint(fromQuartz: point)
        marker.setFrame(CGRect(x: center.x - 26, y: center.y - 26, width: 52, height: 52), display: true)
        marker.orderFrontRegardless()
        pointer = marker
    }

    func moveCursor(to quartzPoint: CGPoint, on id: CGDirectDisplayID) async throws {
        guard let screen = NSScreen.screens.first(where: { $0.displayID == id }) else { return }
        try await takeover.checkpoint()
        let target = screen.appKitPoint(fromQuartz: quartzPoint)
        let offsetX = target.x - 70 > screen.frame.minX ? -70.0 : 70.0
        let offsetY = target.y + 38 < screen.frame.maxY ? 38.0 : -38.0
        let start = (cursorDisplay == id ? cursorLocation : nil)
            ?? panel.map { CGPoint(x: $0.frame.midX + 34, y: $0.frame.minY + 18) }
            ?? CGPoint(x: target.x + offsetX, y: target.y + offsetY)
        pulse = false

        if cursor == nil {
            let panel = makePanel()
            panel.ignoresMouseEvents = true
            panel.level = .popUpMenu
            let host = NSHostingView(rootView: AgentCursor(pressed: false))
            panel.contentView = host
            cursorHost = host
            cursor = panel
        }
        guard let cursor else { return }
        cursorDisplay = id
        cursorHost?.rootView = AgentCursor(pressed: false)
        placeCursor(at: start, panel: cursor)
        cursor.orderFrontRegardless()

        let distance = hypot(target.x - start.x, target.y - start.y)
        let frames = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 1 : min(23, max(7, Int(distance / 23)))
        for frame in 1...frames {
            try await takeover.checkpoint()
            let t = Double(frame) / Double(frames)
            let eased = t * t * (3 - 2 * t)
            let dx = target.x - start.x
            let dy = target.y - start.y
            let bend = min(0.09, 42 / max(distance, 1)) * (4 * eased * (1 - eased))
            let position = CGPoint(x: start.x + dx * eased - dy * bend,
                                   y: start.y + dy * eased + dx * bend)
            placeCursor(at: position, panel: cursor)
            if frames > 1 { try await Task.sleep(for: .milliseconds(12)) }
        }
        try await takeover.checkpoint()
        cursorLocation = target
    }

    func pulseCursor() {
        guard !pulse, let host = cursorHost else { return }
        pulse = true
        host.rootView = AgentCursor(pressed: true)
    }

    func clearCursor() {
        cursor?.orderOut(nil)
        cursor = nil
        cursorHost = nil
        cursorLocation = nil
        cursorDisplay = nil
    }

    private func placeCursor(at point: CGPoint, panel: NSPanel) {
        let side = AgentCursor.side
        let tip = AgentCursor.tip
        panel.setFrame(CGRect(x: point.x - tip, y: point.y - side + tip,
                              width: side, height: side), display: true)
    }

    private func place() {
        guard let screen = NSScreen.screens.first(where: { $0.displayID == displayID }) ?? NSScreen.main else { return }
        let bounds = screen.visibleFrame
        panel?.setFrame(CGRect(x: bounds.midX - 89, y: bounds.maxY - 103, width: 178, height: 92), display: true)
        let width = min(530, bounds.width - 24)
        captionPanel?.setFrame(CGRect(x: bounds.midX - width / 2, y: bounds.maxY - 201,
                                      width: width, height: 96), display: true)
        let inset = min(102, max(18, bounds.width * 0.065))
        notePanel?.setFrame(CGRect(x: bounds.minX + inset, y: drawing == nil ? bounds.maxY - 397 : bounds.minY + 10, width: 402, height: 200), display: true)
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.hasShadow = false
        panel.backgroundColor = .clear
        panel.level = .statusBar
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        return panel
    }
}

private final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

struct AgentCursor: View {
    static let side: CGFloat = 66
    static let tip: CGFloat = 24
    let pressed: Bool
    @State private var released = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let glow = Color(red: 0.32, green: 0.57, blue: 1)
        let down = pressed && !released
        ZStack(alignment: .topLeading) {
            Circle()
                .strokeBorder(.white.opacity(0.9), lineWidth: 1.15)
                .shadow(color: glow, radius: 3)
                .frame(width: 26, height: 26)
                .scaleEffect(down && !reduceMotion ? 0.52 : 1)
                .opacity(down ? 1 : 0)
                .offset(x: Self.tip - 13, y: Self.tip - 13)
            PointerShape()
                .fill(.black)
                .overlay {
                    PointerShape().stroke(.white, style: StrokeStyle(lineWidth: 1.45, lineJoin: .round))
                }
                .frame(width: 17, height: 17)
                .compositingGroup()
                .shadow(color: glow.opacity(0.88), radius: 4)
                .shadow(color: glow.opacity(0.62), radius: 10, y: 1)
                .scaleEffect(down && !reduceMotion ? 0.86 : 1, anchor: .topLeading)
                .offset(x: Self.tip, y: Self.tip)
        }
        .frame(width: Self.side, height: Self.side, alignment: .topLeading)
        .task(id: pressed) {
            released = false
            guard pressed else { return }
            do { try await Task.sleep(for: .milliseconds(38)) } catch { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) { released = true }
        }
        .accessibilityHidden(true)
    }
}

/// Rounded northwest pointer. The short inner edges meet at the concave notch.
struct PointerShape: Shape {
    func path(in rect: CGRect) -> Path {
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * rect.width / 34, y: rect.minY + y * rect.height / 34)
        }
        return Path { path in
            path.move(to: p(1.2, 6.3))
            path.addCurve(to: p(6.3, 1.2), control1: p(-0.2, 2.8), control2: p(2.8, -0.2))
            path.addLine(to: p(30.4, 10.1))
            path.addCurve(to: p(30.2, 17.3), control1: p(34, 11.4), control2: p(34, 16.3))
            path.addLine(to: p(21.3, 19.8))
            path.addQuadCurve(to: p(19.8, 21.3), control: p(20.1, 20.1))
            path.addLine(to: p(17.3, 30.2))
            path.addCurve(to: p(10.1, 30.4), control1: p(16.3, 34), control2: p(11.4, 34))
            path.closeSubpath()
        }
    }
}
