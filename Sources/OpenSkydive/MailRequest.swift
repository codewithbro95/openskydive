import AppKit
import ApplicationServices

struct MailRequest {
    private(set) var recipient: String?
    private(set) var body: String?
    let send: Bool
    var draft: Draft?

    struct Draft {
        let pid: pid_t
        let window: AXUIElement
        let webmail: Bool
        let body: AccessControl
    }

    init?(_ raw: String) {
        let pattern = #"^(?:(?:can|could|would) you |please )*(?:send|write|draft|compose|prepare)?\s*(?:(?:me )?(?:a |an )?)(?:new )?e-?mail\b(.*)$"#
        guard let tail = SpokenIntent.captures(pattern, in: raw)?.first else { return nil }
        send = SpokenIntent.clean(SpokenIntent.instruction(raw)).hasPrefix("send ")
        let text = tail.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: #"^to\s+"#, with: "", options: [.regularExpression, .caseInsensitive])
        let content = text.replacingOccurrences(of: #"\s*,?\s*\b(?:saying|that says|to say|telling (?:him|her|them)|with the message)\b[,:]?\s*"#,
                                               with: "\n", options: [.regularExpression, .caseInsensitive])
        let pieces = content.components(separatedBy: "\n")
        if let name = pieces.first, !SpokenIntent.clean(name).isEmpty, SpokenIntent.clean(name) != "to" {
            recipient = Self.name(name)
        }
        if pieces.count > 1 { body = pieces.dropFirst().joined(separator: " ") }
    }

    var question: String? {
        if recipient?.isEmpty != false { return "Who should I email?" }
        if body?.isEmpty != false { return "What should the email say?" }
        return nil
    }

    mutating func addAnswer(_ text: String) {
        if recipient?.isEmpty != false {
            recipient = Self.name(text)
        } else {
            body = text.replacingOccurrences(of: #"^(?:say|tell (?:him|her|them)|it should say)[,:]?\s+"#,
                                            with: "", options: [.regularExpression, .caseInsensitive])
        }
    }

    private static func name(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ",.!?")))
            .replacingOccurrences(of: #"^(?:send it to|to)\s+"#, with: "", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: " at ", with: "@", options: .caseInsensitive)
            .replacingOccurrences(of: " dot ", with: ".", options: .caseInsensitive)
    }
}

extension Session {
    func prepareDraft(to name: String) async throws -> MailRequest.Draft? {
        guard !name.isEmpty, name.count <= 160 else { throw SkydiveError.invalidDecision }
        beginActing()
        let mailID = "com.apple.mail"
        let workspace = NSWorkspace.shared
        var front = workspace.frontmostApplication
        let browsers = ["com.apple.Safari", "com.google.Chrome", "org.mozilla.firefox"]
        var webmail = false
        if let browser = front, browsers.contains(browser.bundleIdentifier ?? ""),
           let window = DesktopAccess.window(browser.processIdentifier) {
            webmail = DesktopAccess.isGmailWindow(window)
        }
        if !webmail, front?.bundleIdentifier != mailID {
            guard let url = workspace.urlForApplication(withBundleIdentifier: mailID) else {
                throw SkydiveError.appNotFound("Mail")
            }
            try await openVisibly(url)
            front = workspace.frontmostApplication
        }
        guard let app = front, webmail || app.bundleIdentifier == mailID else { throw SkydiveError.focusChanged }
        let pid = app.processIdentifier
        try checkFront(pid)
        let previous = DesktopAccess.window(pid)
        if webmail {
            let controls = await mailControls(pid)
            guard let compose = controls.first(where: { $0.label == "Compose" }),
                  let previous, DesktopAccess.isGmailWindow(previous) else {
                throw SkydiveError.runtime("I couldn’t locate Gmail’s Compose button.")
            }
            try await press(compose, in: pid)
        } else {
            try DesktopInput.key(.new)
        }
        let to = try await mailField(pid, labels: ["to", "to recipients", "recipients", "to addresses", "to address field"])
        guard let window = DesktopAccess.window(pid),
              webmail ? DesktopAccess.isGmailWindow(window) : !DesktopInput.sameControl(window, previous) else {
            throw SkydiveError.focusChanged
        }
        try await fill(to, text: name, pid: pid)
        try await Task.sleep(for: .milliseconds(350))
        try checkFront(pid)
        if !name.contains("@") {
            guard await ask("Use the highlighted suggestion for \(name)? Check the address first.") else { return nil }
        }
        // Confirm only a recipient suggestion in the original To field.
        guard DesktopInput.sameControl(DesktopAccess.focus(pid).focused, to.element) else {
            throw SkydiveError.focusChanged
        }
        try checkFront(pid)
        try DesktopInput.key(.returnKey)
        let content = try await mailField(pid, labels: ["message body", "body", "message", "email body", "compose message", "message content"])
        return MailRequest.Draft(pid: pid, window: window, webmail: webmail, body: content)
    }

    private func verify(_ draft: MailRequest.Draft) throws {
        try checkFront(draft.pid)
        guard DesktopInput.sameControl(DesktopAccess.window(draft.pid), draft.window),
              !draft.webmail || DesktopAccess.isGmailWindow(draft.window),
              DesktopAccess.center(draft.body.element) != nil else { throw SkydiveError.focusChanged }
    }

    func finishDraft(_ request: MailRequest) async throws -> String {
        guard let draft = request.draft, let name = request.recipient, let body = request.body,
              !body.isEmpty, body.count <= 1500 else { throw SkydiveError.invalidDecision }
        beginActing()
        let pid = draft.pid
        try verify(draft)
        try await fill(draft.body, text: body, pid: pid)
        if request.send {
            let controls = await mailControls(pid)
            let matches = controls.filter {
                $0.role == "AXButton" && ($0.label == "Send" || $0.label == "Send Message")
            }
            guard matches.count == 1, let send = matches.first else { return "The draft is ready. Please check the address and send it." }
            try await overlay.moveCursor(to: send.point, on: display(for: send.point))
            guard await ask("Send this email to \(name)? Check the recipient and message.") else {
                return "I left the draft open."
            }
            try verify(draft)
            guard DesktopInput.sameControl(DesktopAccess.focus(pid).focused, draft.body.element) else {
                throw SkydiveError.focusChanged
            }
            try await press(send, in: pid)
            return "I pressed Send."
        }
        return "Your draft is ready."
    }

    private func mailControls(_ pid: pid_t) async -> [AccessControl] {
        let screen = display(for: frontWindowCenter(pid))
        return await DesktopAccess.snapshot(pid: pid, bounds: CGDisplayBounds(screen), composing: true).controls
    }

    private func mailField(_ pid: pid_t, labels: [String]) async throws -> AccessControl {
        for _ in 0..<10 {
            try checkFront(pid)
            let fields = await mailControls(pid).filter { field in
                ["AXTextArea", "AXTextField", "AXComboBox", "AXWebArea"].contains(field.role)
                    && labels.contains(SpokenIntent.clean(field.label))
            }
            if fields.count == 1, let match = fields.first { return match }
            try await Task.sleep(for: .milliseconds(140))
        }
        throw SkydiveError.runtime("I couldn’t locate the \(labels[0]) field. Select it and say “type” followed by the text.")
    }

    private func fill(_ field: AccessControl, text: String, pid: pid_t) async throws {
        guard !text.contains(where: { $0.isNewline || $0 == "\t" }) else { throw SkydiveError.invalidDecision }
        try await overlay.moveCursor(to: field.point, on: display(for: field.point))
        try checkFront(pid)
        guard let current = DesktopAccess.center(field.element), hypot(current.x - field.point.x, current.y - field.point.y) < 14 else {
            throw SkydiveError.targetUnavailable
        }
        if !DesktopInput.sameControl(DesktopAccess.focus(pid).focused, field.element) {
            if AXUIElementSetAttributeValue(field.element, kAXFocusedAttribute as CFString, kCFBooleanTrue) != .success {
                try DesktopInput.click(current, pid: pid)
            }
        }
        overlay.pulseCursor()
        try await Task.sleep(for: .milliseconds(120))
        let focus = DesktopAccess.focus(pid)
        guard !focus.isSecure, DesktopInput.sameControl(field.element, focus.focused) else {
            throw SkydiveError.focusChanged
        }
        try await DesktopInput.type(text, pid: pid, focused: field.element)
    }
}
