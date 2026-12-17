import AppKit
import ApplicationServices

extension Session {
    func openVisibly(_ url: URL) async throws {
        beginActing()
        let name = url.deletingPathExtension().lastPathComponent
        debug.record(.action, "Open \(name)")
        let bundleID = Bundle(url: url)?.bundleIdentifier
        let screens = NSScreen.screens
        let names = [name, FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")]
        let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first
        var item: DesktopAccess.DockTarget?
        if let dock {
            item = await DesktopAccess.dockTarget(pid: dock.processIdentifier, appURL: url, names: names,
                                                 displays: screens.map { CGDisplayBounds($0.displayID) })
        }
        try await takeover.checkpoint()
        defer { overlay.hideLaunchTile() }
        if let item, let screen = screens.first(where: { CGDisplayBounds($0.displayID).contains(item.point) }) {
            overlay.move(to: screen.displayID)
            try await overlay.moveCursor(to: item.point, on: screen.displayID)
            try await takeover.checkpoint()
        } else if let screen = NSScreen.main ?? screens.first {
            let icon = NSWorkspace.shared.icon(forFile: url.path)
            let point = overlay.showLaunchTile(icon: icon, name: name, on: screen)
            try await overlay.moveCursor(to: point, on: screen.displayID)
        }
        try await takeover.checkpoint()
        overlay.pulseCursor()
        // A Dock icon may move or change while the cursor travels. Launch
        // the resolved bundle directly, even when showing its Dock location.
        try await DesktopInput.launch(url)
        if let bundleID {
            let launched = try await currentApp(bundleID)
            debug.record(.verification, "Frontmost app · \(launched.localizedName ?? name)")
        }
    }

    private func currentApp(_ id: String) async throws -> NSRunningApplication {
        for _ in 0..<34 {
            try await takeover.checkpoint()
            if let app = NSWorkspace.shared.frontmostApplication, app.bundleIdentifier == id { return app }
            try await Task.sleep(for: .milliseconds(65))
        }
        throw SkyFloeError.focusChanged
    }

    func display(for point: CGPoint) -> CGDirectDisplayID {
        NSScreen.screens.first { CGDisplayBounds($0.displayID).contains(point) }?.displayID ?? CGMainDisplayID()
    }

    func checkFront(_ pid: pid_t) async throws {
        try await takeover.checkpoint()
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { throw SkyFloeError.focusChanged }
    }

    func press(_ control: AccessControl, in pid: pid_t) async throws {
        try await checkFront(pid)
        let point = try DesktopAccess.validate(control, pid: pid)
        let id = display(for: point)
        overlay.move(to: id)
        try await overlay.moveCursor(to: point, on: id)
        try await checkFront(pid)
        _ = try DesktopAccess.validate(control, pid: pid)
        debug.record(.action, "Press \(control.label)")
        guard AXUIElementPerformAction(control.element, kAXPressAction as CFString) == .success else {
            throw SkyFloeError.inputFailed
        }
        overlay.pulseCursor()
        try await Task.sleep(for: .milliseconds(90))
    }

    func typeInFocusedField(_ text: String) async throws {
        guard controlAllowed else { throw SkyFloeError.accessibilityPermission }
        guard let app = NSWorkspace.shared.frontmostApplication, app.bundleIdentifier != Bundle.main.bundleIdentifier else {
            throw SkyFloeError.focusChanged
        }
        beginActing()
        let pid = app.processIdentifier
        debug.record(.action, "Type into the selected field")
        let focus = DesktopAccess.focus(pid)
        guard !focus.isSecure, let field = focus.focused, let point = DesktopAccess.center(field) else {
            throw SkyFloeError.runtime("Select a text field first.")
        }
        try await overlay.moveCursor(to: point, on: display(for: point))
        let action = Decision(action: .type, reason: "Type into the selected field.", text: text)
        try action.validate(in: .control)
        guard focus.editable else { throw SkyFloeError.runtime("Select an editable text field first.") }
        try await checkFront(pid)
        try await DesktopInput.type(text, pid: pid, focused: field, takeover: takeover)
        overlay.pulseCursor()
        try await Task.sleep(for: .milliseconds(140))
    }

    func tryPanel(goal: String, pid: pid_t, client: ModelClient) async throws -> String? {
        try await checkFront(pid)
        guard let window = DesktopAccess.window(pid) else { return nil }
        let bounds = CGDisplayBounds(display(for: frontWindowCenter(pid)))
        var snapshot = await DesktopAccess.snapshot(pid: pid, bounds: bounds)
        guard !snapshot.isSecure else { throw SkyFloeError.focusChanged }
        func buttons(_ state: AccessSnapshot) -> [String] {
            state.controls.filter { $0.role == "AXButton" }.map(\.label)
        }
        guard buttons(snapshot).filter({ Int($0) != nil }).count >= 8 else { return nil }
        let app = NSWorkspace.shared.frontmostApplication?.localizedName ?? ""
        func readPanel() async throws -> AccessSnapshot {
            try await checkFront(pid)
            let current = await DesktopAccess.snapshot(pid: pid, bounds: bounds)
            guard !current.isSecure, DesktopInput.sameControl(window, DesktopAccess.window(pid)) else {
                throw SkyFloeError.focusChanged
            }
            return current
        }
        var before = DesktopAccess.visibleValues(snapshot)
        planning: for attempt in 0...1 {
            beginThinking()
            let plan = try await client.controls(goal: goal, app: app, buttons: buttons(snapshot), state: before)
            guard !plan.actions.isEmpty else { return nil }
            debug.record(.plan, plan.labels.joined(separator: " → "))
            beginActing()
            for (index, label) in plan.labels.enumerated() {
                snapshot = try await readPanel()
                let live = snapshot.controls.filter { $0.role == "AXButton" && $0.label == label }
                guard live.count == 1, let button = live.first else { throw SkyFloeError.targetUnavailable }
                before = DesktopAccess.visibleValues(snapshot)
                try await press(button, in: pid)
                if index == 0, attempt == 0, plan.labels.count > 1 {
                    snapshot = try await readPanel()
                    // A reset may expose a more complete reset. Ask the model
                    // to plan from the changed panel before entering any data.
                    if label == plan.preparation, !buttons(snapshot).contains(label) {
                        before = DesktopAccess.visibleValues(snapshot)
                        debug.record(.verification, "Panel changed · refreshing the plan")
                        continue planning
                    }
                }
            }
            break
        }
        for _ in 0..<10 {
            snapshot = try await readPanel()
            if let value = ControlPlan.output(from: DesktopAccess.visibleValues(snapshot), before: before) {
                debug.record(.verification, "Read display · \(value)")
                return value
            }
            try await Task.sleep(for: .milliseconds(65))
        }
        throw SkyFloeError.runtime("I couldn’t verify the new display value.")
    }
}
