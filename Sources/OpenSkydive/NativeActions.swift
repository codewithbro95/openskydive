import AppKit
import ApplicationServices

extension Session {
    func openVisibly(_ url: URL) async throws {
        beginActing()
        let name = url.deletingPathExtension().lastPathComponent
        let bundleID = Bundle(url: url)?.bundleIdentifier
        let screens = NSScreen.screens
        let names = [name, FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")]
        let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first
        var item: DesktopAccess.DockTarget?
        if let dock {
            item = await DesktopAccess.dockTarget(pid: dock.processIdentifier, appURL: url, names: names,
                                                 displays: screens.map { CGDisplayBounds($0.displayID) })
        }
        try Task.checkCancellation()
        defer { overlay.hideLaunchTile() }
        var pressed = false
        if let item, let screen = screens.first(where: { CGDisplayBounds($0.displayID).contains(item.point) }) {
            overlay.move(to: screen.displayID)
            try await overlay.moveCursor(to: item.point, on: screen.displayID)
            try Task.checkCancellation()
            pressed = AXUIElementPerformAction(item.element, kAXPressAction as CFString) == .success
        } else if let screen = NSScreen.main ?? screens.first {
            let icon = NSWorkspace.shared.icon(forFile: url.path)
            let point = overlay.showLaunchTile(icon: icon, name: name, on: screen)
            try await overlay.moveCursor(to: point, on: screen.displayID)
        }
        try Task.checkCancellation()
        overlay.pulseCursor()
        if !pressed { try await DesktopInput.launch(url) }
        try await Task.sleep(for: .milliseconds(150))
        if let bundleID {
            for _ in 0..<18 {
                if NSWorkspace.shared.frontmostApplication?.bundleIdentifier == bundleID { return }
                try await Task.sleep(for: .milliseconds(55))
            }
            if pressed { try await DesktopInput.launch(url) }
        }
    }

    private func currentApp(_ id: String) async throws -> NSRunningApplication {
        for _ in 0..<34 {
            try Task.checkCancellation()
            if let app = NSWorkspace.shared.frontmostApplication, app.bundleIdentifier == id { return app }
            try await Task.sleep(for: .milliseconds(65))
        }
        throw SkydiveError.focusChanged
    }

    func display(for point: CGPoint) -> CGDirectDisplayID {
        NSScreen.screens.first { CGDisplayBounds($0.displayID).contains(point) }?.displayID ?? CGMainDisplayID()
    }

    func checkFront(_ pid: pid_t) throws {
        try Task.checkCancellation()
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { throw SkydiveError.focusChanged }
    }

    func press(_ control: AccessControl, in pid: pid_t) async throws {
        try checkFront(pid)
        guard let point = DesktopAccess.center(control.element) else { throw SkydiveError.targetUnavailable }
        let id = display(for: point)
        overlay.move(to: id)
        try await overlay.moveCursor(to: point, on: id)
        try checkFront(pid)
        guard let live = DesktopAccess.center(control.element), hypot(live.x - point.x, live.y - point.y) < 12,
              let label = DesktopAccess.label(control.element),
              String(label.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(80)) == control.label else { throw SkydiveError.targetUnavailable }
        guard AXUIElementPerformAction(control.element, kAXPressAction as CFString) == .success else {
            throw SkydiveError.inputFailed
        }
        overlay.pulseCursor()
        try await Task.sleep(for: .milliseconds(90))
    }

    func calculate(_ request: CalculatorRequest) async throws -> String {
        guard controlAllowed else { throw SkydiveError.accessibilityPermission }
        let identifier = "com.apple.calculator"
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: identifier) else {
            throw SkydiveError.appNotFound("Calculator")
        }
        beginActing()
        if NSWorkspace.shared.frontmostApplication?.bundleIdentifier != identifier {
            try await openVisibly(url)
        }
        let calculator = try await currentApp(identifier)
        let pid = calculator.processIdentifier
        var snapshot = AccessSnapshot.empty
        for _ in 0..<16 {
            try checkFront(pid)
            let bounds = CGDisplayBounds(display(for: frontWindowCenter(pid)))
            snapshot = await DesktopAccess.snapshot(pid: pid, bounds: bounds)
            if snapshot.controls.contains(where: { $0.role == "AXButton" && $0.label == "Equals" }) { break }
            try await Task.sleep(for: .milliseconds(90))
        }
        let buttons = snapshot.controls.filter { $0.role == "AXButton" }
        let initialValue = DesktopAccess.calculatorResult(from: snapshot)
        var controls = [AccessControl]()
        for label in request.buttons {
            if label == "All Clear", initialValue == "0" { continue }
            let candidates = label == "All Clear" ? ["All Clear", "Clear", "AC", "C"] : [label]
            guard let control = buttons.first(where: { candidates.contains($0.label) }) else {
                throw SkydiveError.runtime("I can’t find \(label). Switch Calculator to Basic mode.")
            }
            controls.append(control)
        }
        for button in controls { try await press(button, in: pid) }
        for _ in 0..<8 {
            try checkFront(pid)
            let bounds = CGDisplayBounds(display(for: frontWindowCenter(pid)))
            let result = await DesktopAccess.snapshot(pid: pid, bounds: bounds)
            if let value = DesktopAccess.calculatorResult(from: result), request.matchesDisplay(value) {
                try await Task.sleep(for: .milliseconds(95))
                return "\(request.left) \(request.symbol) \(request.right) = \(value)"
            }
            try await Task.sleep(for: .milliseconds(65))
        }
        throw SkydiveError.runtime("I couldn’t read the result in Calculator.")
    }

    func visit(_ address: URL, browser: String?) async throws -> String {
        let url: URL?
        if let browser {
            url = DesktopInput.installedApp(browser)
        } else {
            url = NSWorkspace.shared.urlForApplication(toOpen: address)
        }
        guard let url else { throw SkydiveError.appNotFound(browser ?? "your browser") }
        try await openVisibly(url)
        try Task.checkCancellation()
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        _ = try await NSWorkspace.shared.open([address], withApplicationAt: url, configuration: config)
        return "Opened \(address.host ?? "the site")."
    }

    func typeInFocusedField(_ text: String) async throws {
        guard controlAllowed else { throw SkydiveError.accessibilityPermission }
        guard let app = NSWorkspace.shared.frontmostApplication, app.bundleIdentifier != Bundle.main.bundleIdentifier else {
            throw SkydiveError.focusChanged
        }
        beginActing()
        let pid = app.processIdentifier
        let focus = DesktopAccess.focus(pid)
        guard !focus.isSecure, let field = focus.focused, let point = DesktopAccess.center(field) else {
            throw SkydiveError.runtime("Select a text field first.")
        }
        try await overlay.moveCursor(to: point, on: display(for: point))
        let action = Decision(action: .type, reason: "Type into the selected field.", text: text)
        try action.validate(in: .control)
        if case .required = ActionReview.assess(action, role: focus.focusedRole, label: focus.focusedLabel,
                                               appID: app.bundleIdentifier, editable: focus.editable) {
            guard await ask(action.reviewDescription) else { throw CancellationError() }
        }
        try checkFront(pid)
        try await DesktopInput.type(text, pid: pid, focused: field)
        overlay.pulseCursor()
        try await Task.sleep(for: .milliseconds(140))
    }
}
