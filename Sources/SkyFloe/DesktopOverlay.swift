import AppKit
import SwiftUI

@MainActor
final class DesktopOverlay {
    private var panel: NSPanel?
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
        if let screen { displayID = screen.displayID }
        place()
        panel?.orderFrontRegardless()
        captionPanel?.orderFrontRegardless()
        updateNote(session)
    }

    func updateNote(_ session: Session) {
        notePanel?.ignoresMouseEvents = session.review == nil
        if session.note != nil || session.review != nil {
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
            try Task.checkCancellation()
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
        panel.setFrame(CGRect(x: point.x - 13, y: point.y - 25, width: 36, height: 38), display: true)
    }

    private func place() {
        guard let screen = NSScreen.screens.first(where: { $0.displayID == displayID }) ?? NSScreen.main else { return }
        let bounds = screen.visibleFrame
        panel?.setFrame(CGRect(x: bounds.midX - 89, y: bounds.maxY - 103, width: 178, height: 92), display: true)
        let width = min(530, bounds.width - 24)
        captionPanel?.setFrame(CGRect(x: bounds.midX - width / 2, y: bounds.maxY - 201,
                                      width: width, height: 96), display: true)
        let inset = min(102, max(18, bounds.width * 0.065))
        notePanel?.setFrame(CGRect(x: bounds.minX + inset, y: bounds.maxY - 397, width: 402, height: 200), display: true)
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isOpaque = false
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

private struct AgentCursor: View {
    let pressed: Bool
    @State private var released = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .topLeading) {
            Circle()
                .fill(FlightColors.aqua.opacity(pressed ? 0.24 : 0))
                .overlay { Circle().strokeBorder(FlightColors.aqua.opacity(pressed ? 1 : 0), lineWidth: 1.7) }
                .frame(width: 25, height: 25)
                .scaleEffect(pressed && !released && !reduceMotion ? 0.55 : 1)
                .opacity(released ? 0 : 1)
            PointerShape()
                .fill(Color(red: 0.029, green: 0.10, blue: 0.12))
                .overlay { PointerShape().stroke(Color(red: 0.81, green: 1, blue: 0.95), lineWidth: 1.55) }
                .shadow(color: .black.opacity(0.45), radius: 1.7, x: 0, y: 1)
                .frame(width: 14, height: 17)
                .scaleEffect(pressed && !released && !reduceMotion ? 0.85 : 1, anchor: .topLeading)
                .offset(x: 13, y: 13)
        }
        .frame(width: 36, height: 38, alignment: .topLeading)
        .task(id: pressed) {
            released = false
            guard pressed else { return }
            do { try await Task.sleep(for: .milliseconds(38)) } catch { return }
            withAnimation(.easeOut(duration: 0.14)) { released = true }
        }
        .accessibilityHidden(true)
    }
}

private struct PointerShape: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: 0.5, y: 2))
            path.addQuadCurve(to: CGPoint(x: 2.5, y: 0.7), control: CGPoint(x: 0, y: -0.5))
            path.addLine(to: CGPoint(x: rect.width - 0.5, y: rect.height * 0.45))
            path.addQuadCurve(to: CGPoint(x: rect.width - 1, y: rect.height * 0.61),
                              control: CGPoint(x: rect.width + 2, y: rect.height * 0.58))
            path.addLine(to: CGPoint(x: rect.width * 0.56, y: rect.height * 0.62))
            path.addLine(to: CGPoint(x: rect.width * 0.30, y: rect.height))
            path.closeSubpath()
        }
    }
}
