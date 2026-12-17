import AppKit
import ApplicationServices

enum BrowserAccess {
    static func sameSite(_ requested: URL, _ visible: URL) -> Bool {
        guard let host = requested.host?.lowercased(), let current = visible.host?.lowercased() else { return false }
        let base = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        return current == base || current == "www." + base
    }

    static func document(_ pid: pid_t) -> URL? {
        guard let window = DesktopAccess.window(pid) else { return nil }
        if let address = DesktopAccess.attribute(window, kAXDocumentAttribute) as? URL { return address }
        if let address = DesktopAccess.string(window, kAXDocumentAttribute).flatMap(URL.init(string:)),
           address.host != nil { return address }
        // Some browsers expose the document only on the active web area.
        var queue = [window]
        var cursor = 0
        let deadline = ContinuousClock.now.advanced(by: .milliseconds(65))
        while cursor < queue.count, cursor < 160, ContinuousClock.now < deadline {
            let item = queue[cursor]
            cursor += 1
            if DesktopAccess.string(item, kAXRoleAttribute) == "AXWebArea",
               let url = DesktopAccess.attribute(item, kAXURLAttribute) as? URL { return url }
            queue += DesktopAccess.children(item)
        }
        return nil
    }

    static func isSearchField(role: String, subrole: String?, label: String, inPage: Bool) -> Bool {
        guard inPage, ["AXTextField", "AXComboBox", "AXSearchField"].contains(role),
              subrole != "AXSecureTextField" else { return false }
        return subrole == "AXSearchField" || role == "AXSearchField" ||
            label.range(of: #"\bsearch\b"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    static func canRevealSearch(role: String, label: String, inPage: Bool) -> Bool {
        inPage && role == "AXButton" &&
            ["search", "open search", "show search", "toggle search"].contains(SpokenIntent.clean(label))
    }

    /// The browser toolbar can have its own Search field. Only inspect fields
    /// inside the page, including unlabeled native HTML search inputs.
    static func searchControl(_ pid: pid_t, allowReveal: Bool) async throws -> AccessControl? {
        try await Task.detached(priority: .userInitiated) { () throws -> AccessControl? in
            guard let window = DesktopAccess.window(pid) else { return nil }
            let deadline = ContinuousClock.now.advanced(by: .milliseconds(500))
            var queue = [(window, false)]
            var index = 0
            var found: AccessControl?
            var reveal = [AccessControl]()
            while index < queue.count, index < 900, ContinuousClock.now < deadline {
                let (item, inside) = queue[index]
                index += 1
                let role = DesktopAccess.string(item, kAXRoleAttribute) ?? ""
                if inside, ["AXTextField", "AXComboBox", "AXSearchField"].contains(role) {
                    let label = DesktopAccess.label(item) ?? ""
                    if isSearchField(role: role, subrole: DesktopAccess.string(item, kAXSubroleAttribute),
                                     label: label, inPage: inside), let point = DesktopAccess.center(item),
                       (DesktopAccess.attribute(item, kAXEnabledAttribute) as? Bool) != false {
                        guard found == nil else { throw SkyFloeError.runtime("I found multiple search fields. Which one should I use?") }
                        found = AccessControl(id: index, element: item, role: role, label: label, point: point)
                    }
                }
                if inside, allowReveal, role == "AXButton", let label = DesktopAccess.label(item),
                   canRevealSearch(role: role, label: label, inPage: inside), let point = DesktopAccess.center(item),
                   DesktopAccess.supportsPress(item) {
                    reveal.append(AccessControl(id: index, element: item, role: role, label: label, point: point))
                }
                if queue.count < 1500 {
                    queue += DesktopAccess.children(item).map { ($0, inside || role == "AXWebArea") }
                }
            }
            return found ?? (reveal.count == 1 ? reveal.first : nil)
        }.value
    }
}

extension Session {
    func navigate(_ url: URL, browser: String? = nil) async throws -> String {
        let workspace = NSWorkspace.shared
        let browserURLs = workspace.urlsForApplications(toOpen: url)
        var front = workspace.frontmostApplication
        let active = front?.bundleURL
        let chosen: URL?
        if let browser { chosen = await DesktopInput.installedApp(browser) }
        else if let active, browserURLs.contains(where: {
            $0.standardizedFileURL == active.standardizedFileURL ||
                (front?.bundleIdentifier != nil && Bundle(url: $0)?.bundleIdentifier == front?.bundleIdentifier)
        }) { chosen = active }
        else { chosen = workspace.urlForApplication(toOpen: url) }
        guard let chosen else { throw SkyFloeError.appNotFound(browser ?? "your browser") }
        guard controlAllowed else { throw SkyFloeError.accessibilityPermission }
        beginActing()
        if chosen.standardizedFileURL != active?.standardizedFileURL || front.map({ DesktopAccess.window($0.processIdentifier) == nil }) == true {
            try await openVisibly(chosen)
            front = workspace.frontmostApplication
        }
        guard let front, front.bundleURL?.standardizedFileURL == chosen.standardizedFileURL else {
            throw SkyFloeError.focusChanged
        }
        let pid = front.processIdentifier
        try await checkFront(pid)
        debug.record(.action, "Navigate in current tab · \(url.host ?? "")")
        try DesktopInput.key(.location)
        var location: AXUIElement?
        for _ in 0..<18 {
            try await Task.sleep(for: .milliseconds(40))
            try await checkFront(pid)
            let focus = DesktopAccess.focus(pid)
            guard !focus.isSecure, let field = focus.focused,
                  ["AXTextField", "AXComboBox"].contains(focus.focusedRole ?? "") else { continue }
            let description = [focus.focusedLabel, DesktopAccess.string(field, kAXIdentifierAttribute),
                               DesktopAccess.string(field, kAXPlaceholderValueAttribute)]
                .compactMap { $0 }.joined(separator: " ").lowercased()
            if ["address", "location", "url", "smart search", "omnibox"].contains(where: description.contains) {
                location = field
                break
            }
        }
        guard let location else { throw SkyFloeError.runtime("I couldn’t identify the browser’s address bar.") }
        try DesktopInput.key(.selectAll)
        try await enter(url.absoluteString, in: location, pid: pid)
        for _ in 0..<65 {
            try await Task.sleep(for: .milliseconds(100))
            try await checkFront(pid)
            if let current = BrowserAccess.document(pid), BrowserAccess.sameSite(url, current),
               url.path.isEmpty || url.path == "/" || current.path == url.path,
               url.query == nil || url.query == current.query {
                debug.record(.verification, "Current page · \(current.host ?? "")")
                return "Opened \(current.host ?? "the site")."
            }
        }
        throw SkyFloeError.runtime("I couldn’t verify the destination in the current tab.")
    }

    func searchPage(_ query: String, pid: pid_t, site: URL?) async throws -> String {
        guard controlAllowed else { throw SkyFloeError.accessibilityPermission }
        beginActing()
        var revealed = false
        for attempt in 0..<12 {
            try await checkFront(pid)
            if let site {
                guard let current = BrowserAccess.document(pid), BrowserAccess.sameSite(site, current)
                else { throw SkyFloeError.focusChanged }
            }
            let previous = BrowserAccess.document(pid)
            let previousTitle = DesktopAccess.window(pid).flatMap { DesktopAccess.string($0, kAXTitleAttribute) }
            if let field = try await BrowserAccess.searchControl(pid, allowReveal: attempt >= 2 && !revealed) {
                try await checkFront(pid)
                guard BrowserAccess.document(pid) == previous else { throw SkyFloeError.focusChanged }
                if field.role == "AXButton" {
                    try await press(field, in: pid)
                    revealed = true
                    continue
                }
                try await overlay.moveCursor(to: field.point, on: display(for: field.point))
                try await checkFront(pid)
                guard let live = DesktopAccess.center(field.element),
                      hypot(live.x - field.point.x, live.y - field.point.y) < 10,
                      AXUIElementSetAttributeValue(field.element, kAXFocusedAttribute as CFString, kCFBooleanTrue) == .success
                else { throw SkyFloeError.targetUnavailable }
                try await Task.sleep(for: .milliseconds(70))
                try await checkFront(pid)
                let focus = DesktopAccess.focus(pid)
                guard !focus.isSecure, DesktopInput.sameControl(focus.focused, field.element)
                else { throw SkyFloeError.focusChanged }
                if let site {
                    guard let page = BrowserAccess.document(pid), BrowserAccess.sameSite(site, page)
                    else { throw SkyFloeError.focusChanged }
                }
                try DesktopInput.key(.selectAll)
                try await enter(query, in: field.element, pid: pid)
                debug.record(.action, "Submitted search in page field · \(field.label)")
                for _ in 0..<24 {
                    try await Task.sleep(for: .milliseconds(100))
                    try await checkFront(pid)
                    let current = BrowserAccess.document(pid)
                    let title = DesktopAccess.window(pid).flatMap { DesktopAccess.string($0, kAXTitleAttribute) }
                    if (current != nil && current != previous) || (title != nil && title != previousTitle) {
                        debug.record(.verification, "Search changed the page")
                        return "Searched for “\(query)”."
                    }
                }
                return "Submitted “\(query)”. I couldn’t verify the results."
            }
            try await Task.sleep(for: .milliseconds(125))
        }
        throw SkyFloeError.runtime("I couldn’t locate a search field on this page.")
    }

    private func enter(_ value: String, in field: AXUIElement, pid: pid_t) async throws {
        try await DesktopInput.type(value, pid: pid, focused: field, takeover: takeover)
        for _ in 0..<12 {
            try await Task.sleep(for: .milliseconds(35))
            try await checkFront(pid)
            let current = DesktopAccess.focus(pid)
            guard !current.isSecure, DesktopInput.sameControl(current.focused, field) else { throw SkyFloeError.focusChanged }
            if DesktopAccess.string(field, kAXValueAttribute) == value {
                try DesktopInput.key(.returnKey)
                return
            }
        }
        throw SkyFloeError.runtime("The field didn’t contain the requested text. I stopped before pressing Return.")
    }
}
