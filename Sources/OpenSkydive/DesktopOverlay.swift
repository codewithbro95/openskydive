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
    private var resize: NSObjectProtocol?

    func show(session: Session, screen: NSScreen?) {
        if panel == nil {
            let panel = makePanel()
            let host = NSHostingView(rootView: OverlayView(session: session).preferredColorScheme(.dark))
            host.sizingOptions = [.intrinsicContentSize]
            panel.contentView = host
            self.panel = panel
            resize = NotificationCenter.default.addObserver(
                forName: NSView.frameDidChangeNotification, object: host, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.place() }
            }
        }
        displayID = screen?.displayID
        place()
        panel?.orderFrontRegardless()
    }

    func move(to id: CGDirectDisplayID) {
        displayID = id
        place()
    }

    func hide() {
        panel?.orderOut(nil)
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
        let frames = min(27, max(9, Int(distance / 20)))
        for frame in 1...frames {
            try Task.checkCancellation()
            let t = Double(frame) / Double(frames)
            let eased = t * t * (3 - 2 * t)
            let position = CGPoint(x: start.x + (target.x - start.x) * eased,
                                   y: start.y + (target.y - start.y) * eased)
            placeCursor(at: position, panel: cursor)
            if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                try await Task.sleep(for: .milliseconds(13))
            }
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
        panel.setFrame(CGRect(x: point.x - 15, y: point.y - 44, width: 111, height: 60), display: true)
    }

    private func place() {
        guard let panel, let screen = NSScreen.screens.first(where: { $0.displayID == displayID }) ?? NSScreen.main,
              let content = panel.contentView else { return }
        let bounds = screen.visibleFrame
        let size = content.fittingSize
        guard size.width > 0, size.height > 0 else { return }
        let frame = CGRect(x: bounds.minX + 16, y: bounds.maxY - size.height - 14,
                           width: size.width, height: size.height)
        if panel.frame != frame { panel.setFrame(frame, display: true) }
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        return panel
    }
}

private struct OverlayView: View {
    let session: Session
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 9) {
                FlightMark().frame(width: 27, height: 27).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(session.phase.rawValue).font(.system(size: 12, weight: .semibold))
                    Text(session.review == nil ? session.message : session.appName)
                        .font(.system(size: 11)).lineLimit(2)
                }
                Spacer(minLength: 4)
                Button {
                    if session.console == nil { openWindow(id: "console") }
                    session.showConsole()
                } label: { Image(systemName: "macwindow").frame(minWidth: 17) }
                .flightButton()
                .accessibilityLabel("Open console")
                if session.phase.isWorking {
                    Button("Stop") { session.stop() }.flightButton()
                } else {
                    Button {
                        session.dismissOverlay()
                    } label: { Image(systemName: "xmark").frame(minWidth: 16) }
                    .flightButton().accessibilityLabel("Dismiss overlay")
                }
            }
            if let review = session.review {
                Divider()
                Text(review.action).font(.system(size: 12, weight: .medium))
                    .lineLimit(7)
                Text(review.explanation).font(.caption).foregroundStyle(FlightColors.quiet)
                GlassControls {
                    Button("Skip") { session.approve(false) }.flightButton()
                    Button("Allow once") { session.approve(true) }.flightProminent()
                }
            }
        }
        .padding(12)
        .frame(width: 333)
        .fixedSize(horizontal: false, vertical: true)
        .foregroundStyle(FlightColors.text)
        .background(FlightColors.base.opacity(0.94), in: .rect(cornerRadius: 19))
        .flightGlass()
        .padding(6)
    }
}


private struct AgentCursor: View {
    let pressed: Bool

    var body: some View {
        ZStack(alignment: .topLeading) {
            Circle()
                .strokeBorder(FlightColors.aqua.opacity(pressed ? 1 : 0), lineWidth: 2.5)
                .frame(width: 29, height: 29)
                .offset(x: 0.5, y: 1.5)
            PointerShape()
                .fill(FlightColors.aqua)
                .overlay { PointerShape().stroke(Color(red: 0.04, green: 0.16, blue: 0.15), lineWidth: 1.6) }
                .shadow(color: .black.opacity(0.55), radius: 3, x: 0, y: 1)
                .frame(width: 22, height: 27)
                .offset(x: 15, y: 16)
            Text("Skydive")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(FlightColors.aqua)
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
                .background(FlightColors.base, in: .capsule)
                .overlay { Capsule().strokeBorder(FlightColors.aqua.opacity(0.45)) }
                .offset(x: 37, y: 31)
        }
        .frame(width: 111, height: 60, alignment: .topLeading)
        .accessibilityHidden(true)
    }
}

private struct PointerShape: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: .zero)
            path.addLine(to: CGPoint(x: rect.width, y: rect.height * 0.57))
            path.addLine(to: CGPoint(x: rect.width * 0.56, y: rect.height * 0.62))
            path.addLine(to: CGPoint(x: rect.width * 0.30, y: rect.height))
            path.closeSubpath()
        }
    }
}
