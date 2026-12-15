import AppKit
import Observation

@MainActor
@Observable
final class Session {
    enum Phase: String {
        case idle = "Ready", listening = "Listening", starting = "Preparing", reading = "Reading screen"
        case acting = "Working", review = "Review action", done = "Finished", stopped = "Stopped", failed = "Needs attention"

        var isWorking: Bool { [.starting, .reading, .acting, .review].contains(self) }
    }

    enum RuntimeState: Equatable {
        case unchecked, checking, ready, missing, offline
    }

    struct Entry: Identifiable {
        let id = UUID()
        let icon: String
        let title: String
        let detail: String
    }

    struct Review {
        let explanation: String
        let action: String
    }

    var draft = ""
    var mode: SessionMode = .guide
    var phase: Phase = .idle
    var message = "Ask for guidance or give Open Skydive a task."
    var currentTask = ""
    var appName = ""
    var entries: [Entry] = []
    var review: Review?
    var runtime: RuntimeState = .unchecked
    var screenAllowed = CGPreflightScreenCaptureAccess()
    var controlAllowed = AXIsProcessTrusted()
    var download: String?
    var model = UserDefaults.standard.string(forKey: "localModel") ?? Ollama.defaultModel {
        didSet {
            UserDefaults.standard.set(model, forKey: "localModel")
            runtime = .unchecked
        }
    }
    var port = UserDefaults.standard.string(forKey: "localPort") ?? String(Ollama.defaultPort) {
        didSet {
            UserDefaults.standard.set(port, forKey: "localPort")
            runtime = .unchecked
        }
    }

    @ObservationIgnored weak var console: NSWindow?
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var voiceTask: Task<Void, Never>?
    @ObservationIgnored private var modelTask: Task<Void, Never>?
    @ObservationIgnored private var response: CheckedContinuation<Bool, Never>?
    @ObservationIgnored private var activityMonitor: Any?
    @ObservationIgnored private var lastApp: NSRunningApplication?
    @ObservationIgnored private var activationObserver: NSObjectProtocol?
    @ObservationIgnored private let speech = Dictation()
    @ObservationIgnored private let overlay = DesktopOverlay()
    @ObservationIgnored private let ownPID = ProcessInfo.processInfo.processIdentifier

    init() {
        remember(NSWorkspace.shared.frontmostApplication)
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated { self?.remember(app) }
        }
    }

    private func remember(_ app: NSRunningApplication?) {
        guard let app, app.processIdentifier != ownPID, app.activationPolicy == .regular else { return }
        lastApp = app
    }

    func showConsole() {
        remember(NSWorkspace.shared.frontmostApplication)
        if phase.isWorking { stop() }
        overlay.hide()
        NSApp.activate()
        console?.makeKeyAndOrderFront(nil)
    }

    func clearPointer() { overlay.clearPointer() }

    func dismissOverlay() {
        overlay.clearPointer()
        overlay.hide()
    }

    func refreshPermissions() {
        screenAllowed = CGPreflightScreenCaptureAccess()
        controlAllowed = AXIsProcessTrusted()
    }

    func requestScreen() {
        if !CGRequestScreenCaptureAccess() { openPrivacy("Privacy_ScreenCapture") }
        refreshPermissions()
    }

    func requestControl() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        if !AXIsProcessTrustedWithOptions([key: true] as CFDictionary) { openPrivacy("Privacy_Accessibility") }
        refreshPermissions()
    }

    private func openPrivacy(_ page: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(page)") {
            NSWorkspace.shared.open(url)
        }
    }

    private var engine: Ollama {
        Ollama(port: Int(port) ?? 0, model: model.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    func checkRuntime() async {
        let client = engine
        runtime = .checking
        do {
            let exists = try await client.isInstalled()
            if client.model == engine.model && client.port == engine.port { runtime = exists ? .ready : .missing }
        } catch {
            if client.model == engine.model && client.port == engine.port { runtime = .offline }
        }
    }

    func openOllama() {
        Task {
            do {
                try await DesktopInput.open("Ollama")
                for _ in 0..<12 {
                    try await Task.sleep(for: .milliseconds(500))
                    await checkRuntime()
                    if runtime != .offline { break }
                }
            } catch {
                if let url = URL(string: "https://ollama.com/download/mac") { NSWorkspace.shared.open(url) }
            }
        }
    }

    func downloadModel() {
        guard modelTask == nil else { return }
        let client = engine
        download = "Contacting Ollama…"
        modelTask = Task {
            defer { modelTask = nil }
            do {
                try await client.pull { self.download = $0 }
                download = nil
                await checkRuntime()
            } catch is CancellationError {
                download = nil
            } catch let error as URLError where error.code == .cancelled {
                download = nil
            } catch {
                download = error.localizedDescription
            }
        }
    }

    func cancelDownload() {
        modelTask?.cancel()
        download = nil
    }

    var isDownloading: Bool { modelTask != nil && download != nil }

    func toggleVoice() {
        if phase == .listening {
            stopVoice()
            return
        }
        guard !phase.isWorking else { return }
        let original = draft
        phase = .listening
        message = "Listening on this Mac. Select the microphone again to use the transcript."
        voiceTask = Task {
            do {
                try await speech.start { self.draft = $0 } finish: { error in
                    self.voiceTask = nil
                    self.phase = error == nil || self.draft != original ? .idle : .failed
                    self.message = self.phase == .failed ? error!.localizedDescription : "Voice input is ready to run."
                }
            } catch {
                guard !Task.isCancelled else { return }
                stopVoice()
                phase = .failed
                message = error.localizedDescription
            }
        }
    }

    private func stopVoice() {
        voiceTask?.cancel()
        voiceTask = nil
        speech.stop()
        phase = .idle
        message = "Voice input is ready to run."
    }

    func start() {
        guard work == nil else { return }
        let request = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !request.isEmpty else { return }
        if phase == .listening { stopVoice() }
        let launchOnly = mode == .control ? Self.exactAppName(request) : nil
        refreshPermissions()
        if launchOnly == nil, !screenAllowed || (mode == .control && !controlAllowed) {
            phase = .failed
            message = !screenAllowed ? SkydiveError.screenPermission.localizedDescription : SkydiveError.accessibilityPermission.localizedDescription
            return
        }

        let selectedMode = mode
        let namedControls = NamedControl.plan(request, mode: selectedMode)
        let client = engine
        let previousApp = lastApp
        currentTask = request
        draft = ""
        entries = []
        appName = ""
        phase = .starting
        if let launchOnly {
            message = "Opening \(launchOnly)…"
        } else {
            message = namedControls == nil ? "Connecting to the local model…" : "Finding the named control…"
        }
        overlay.clearPointer()
        let capture = DesktopCapture()
        work = Task {
            var showedOverlay = false
            do {
                if let launchOnly {
                    try await DesktopInput.open(launchOnly)
                    try Task.checkCancellation()
                    add("arrow.up.right.square", "Opened \(launchOnly)", "Launched directly with macOS.")
                    phase = .done
                    message = "Opened \(launchOnly)."
                } else {
                    if namedControls == nil { try await requireModel(client) }
                    try Task.checkCancellation()
                    console?.orderOut(nil)
                    if let previousApp {
                        NSApp.yieldActivation(to: previousApp)
                        previousApp.activate(options: [])
                    }
                    overlay.show(session: self, screen: nil)
                    showedOverlay = true
                    try await Task.sleep(for: .milliseconds(350))
                    watchUserInput()
                    try await run(request, mode: selectedMode, client: client, capture: capture, named: namedControls)
                }
            } catch {
                if Task.isCancelled {
                    phase = .stopped
                    message = "You’re back in control."
                } else {
                    phase = .failed
                    if let error = error as? URLError, [.cannotConnectToHost, .networkConnectionLost, .notConnectedToInternet].contains(error.code) {
                        message = SkydiveError.runtimeOffline.localizedDescription
                        runtime = .offline
                    } else {
                        message = error is DecodingError ? SkydiveError.invalidDecision.localizedDescription : error.localizedDescription
                    }
                    add("exclamationmark.circle", "Run ended", message)
                    if !showedOverlay { draft = request }
                }
            }
            removeMonitor()
            overlay.clearCursor()
            await capture.stop()
            work = nil
        }
    }

    private func requireModel(_ client: Ollama) async throws {
        guard try await client.isInstalled() else {
            runtime = .missing
            throw SkydiveError.modelUnavailable(client.model)
        }
        runtime = .ready
    }

    private func run(_ request: String, mode: SessionMode, client: Ollama,
                     capture: DesktopCapture, named: [NamedControl]?) async throws {
        var history: [String] = []
        var previousDecision: String?
        var repeats = 0
        var directPID: pid_t?

        for step in 1...14 {
            try Task.checkCancellation()
            guard let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier != ownPID else {
                throw SkydiveError.focusChanged
            }
            let pid = front.processIdentifier
            let name = front.localizedName ?? "Current app"
            appName = name
            phase = .reading
            message = "Reading \(name) · step \(step)"
            let frame = try await capture.frame(near: frontWindowCenter(pid))
            overlay.move(to: frame.displayID)
            let snapshot = await DesktopAccess.snapshot(pid: pid, bounds: frame.bounds)
            if snapshot.isSecure {
                throw SkydiveError.runtime("Move focus away from the password field before continuing.")
            }
            let focused = snapshot.focusedRole.map { "Focused: \($0) \(snapshot.focusedLabel ?? "")" } ?? ""
            let controls = ([focused] + snapshot.controls.map(\.description)).filter { !$0.isEmpty }.joined(separator: "\n")
            var direct: Decision?
            if let named, step <= named.count {
                let command = named[step - 1]
                if let expectedApp = command.app, expectedApp.caseInsensitiveCompare(name) != .orderedSame {
                    throw SkydiveError.runtime("Bring \(expectedApp) to the front and run the request again.")
                }
                if let directPID, directPID != pid { throw SkydiveError.focusChanged }
                direct = command.resolve(snapshot.controls.map { ($0.id, $0.role, $0.label) })
                if direct == nil { direct = await command.readText(in: frame.image) }
                if named.count > 1, direct == nil {
                    throw SkydiveError.runtime("Couldn’t locate “\(command.label)” in \(name).")
                }
                if direct != nil { directPID = pid }
            }
            let decision: Decision
            if let direct {
                decision = direct
                try decision.validate(in: mode)
            } else {
                if step == 1, named != nil { try await requireModel(client) }
                decision = try await client.decide(task: request, mode: mode, app: name,
                                                   controls: controls, history: Array(history.suffix(4)), image: frame.image)
            }
            try Task.checkCancellation()
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { throw SkydiveError.focusChanged }
            if decision.action == .finish {
                phase = .done
                message = decision.reason
                add("checkmark.circle", "Finished", decision.reason)
                return
            }

            repeats = previousDecision == decision.identity ? repeats + 1 : 0
            guard repeats < (decision.action == .wait ? 3 : 2) else {
                throw SkydiveError.runtime("The model repeated the same step. Give it a narrower instruction.")
            }
            previousDecision = decision.identity

            let control = decision.target.flatMap { id in snapshot.controls.first { $0.id == id } }
            if decision.target != nil && control == nil { throw SkydiveError.targetUnavailable }
            let point = control?.point ?? decision.point(in: frame.bounds)
            if decision.action == .point, let point {
                overlay.point(at: point, on: frame.displayID)
                phase = .done
                message = decision.reason
                add("scope", "Pointed on screen", decision.reason)
                return
            }

            let assessment = ActionReview.assess(decision, role: control?.role, label: control?.label,
                                                 appID: front.bundleIdentifier, editable: snapshot.editable)
            let cursorPoint: CGPoint?
            switch decision.action {
            case .click, .scroll: cursorPoint = point
            case .key, .type: cursorPoint = snapshot.focused.flatMap(DesktopAccess.center)
            default: cursorPoint = nil
            }
            if mode == .control, let cursorPoint, frame.bounds.contains(cursorPoint) {
                try await overlay.moveCursor(to: cursorPoint, on: frame.displayID)
            }
            if case .required(let explanation) = assessment {
                if let point { overlay.point(at: point, on: frame.displayID) }
                let actual = decision.action == .click
                    ? "Click \(control?.label ?? "the highlighted location") in \(name)."
                    : decision.reviewDescription
                let approved = await ask(explanation, action: actual)
                overlay.clearPointer()
                guard approved else {
                    if Task.isCancelled { throw CancellationError() }
                    phase = .stopped
                    message = "Action skipped."
                    return
                }
            }

            try Task.checkCancellation()
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { throw SkydiveError.focusChanged }
            phase = .acting
            message = decision.reason
            try await perform(decision, control: control, point: point, pid: pid, snapshot: snapshot, frame: frame)
            if cursorPoint != nil { overlay.pulseCursor() }
            let detail = control.map { "\($0.label) · \(decision.reason)" } ?? decision.reason
            add(decision.action == .wait ? "hourglass" : "arrow.turn.down.right", decision.action.rawValue.capitalized, detail)
            history.append("\(decision.action.rawValue): \(detail)")
            if direct != nil, let named, step == named.count {
                try await Task.sleep(for: .milliseconds(600))
                phase = .done
                message = named.count == 1 ? decision.reason : "Completed \(named.count) clicks in \(name)."
                return
            }
            try await Task.sleep(for: decision.action == .wait ? .milliseconds(750) : .milliseconds(420))
        }
        throw SkydiveError.runtime("The 14-step limit was reached. Give Open Skydive a shorter follow-up.")
    }

    private func perform(_ decision: Decision, control: AccessControl?, point: CGPoint?, pid: pid_t,
                         snapshot: AccessSnapshot, frame: DesktopFrame) async throws {
        switch decision.action {
        case .open:
            try await DesktopInput.open(decision.text ?? "")
        case .wait:
            return
        case .type, .key:
            let current = DesktopAccess.focus(pid)
            guard !current.isSecure, DesktopInput.sameControl(snapshot.focused, current.focused) else {
                throw SkydiveError.focusChanged
            }
            if decision.action == .type {
                try await DesktopInput.type(decision.text ?? "", pid: pid, focused: current.focused)
            } else if let key = decision.text.flatMap({ DesktopKey(rawValue: $0.lowercased()) }) {
                try DesktopInput.key(key)
            }
        case .click, .scroll:
            guard var point, frame.bounds.contains(point) else { throw SkydiveError.targetUnavailable }
            if let control {
                guard let current = DesktopAccess.center(control.element),
                      hypot(current.x - point.x, current.y - point.y) < 14,
                      DesktopAccess.string(control.element, kAXRoleAttribute) == control.role else {
                    throw SkydiveError.targetUnavailable
                }
                point = current
            }
            var owner: pid_t = 0
            var hit: AXUIElement?
            let system = AXUIElementCreateSystemWide()
            AXUIElementSetMessagingTimeout(system, 0.12)
            guard AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &hit) == .success,
                  let hit, AXUIElementGetPid(hit, &owner) == .success, owner == pid else {
                throw SkydiveError.targetUnavailable
            }
            if decision.action == .scroll {
                try DesktopInput.scroll(decision.text ?? "", at: point, pid: pid)
            } else {
                if let control, control.role == "AXButton",
                   AXUIElementPerformAction(control.element, kAXPressAction as CFString) == .success { return }
                try DesktopInput.click(point, pid: pid)
            }
        case .point, .finish:
            break
        }
    }

    private func frontWindowCenter(_ pid: pid_t) -> CGPoint {
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                 kCGNullWindowID) as? [[String: Any]]
        if let window = windows?.first(where: {
            $0[kCGWindowOwnerPID as String] as? pid_t == pid && $0[kCGWindowLayer as String] as? Int == 0
        }), let info = window[kCGWindowBounds as String] as? [String: Any],
           let bounds = CGRect(dictionaryRepresentation: info as CFDictionary),
           !bounds.isEmpty {
            return CGPoint(x: bounds.midX, y: bounds.midY)
        }
        return CGEvent(source: nil)?.location ?? .zero
    }

    private func ask(_ reason: String, action: String) async -> Bool {
        guard !Task.isCancelled else { return false }
        return await withCheckedContinuation { continuation in
            response = continuation
            review = Review(explanation: reason, action: action)
            phase = .review
            message = reason
        }
    }

    func approve(_ allow: Bool) {
        guard let response else { return }
        self.response = nil
        review = nil
        phase = allow ? .acting : .stopped
        response.resume(returning: allow)
    }

    func stop() {
        if phase == .listening { stopVoice() }
        guard let work, phase.isWorking else { return }
        work.cancel()
        approve(false)
        removeMonitor()
        overlay.clearPointer()
        overlay.clearCursor()
        phase = .stopped
        message = "You’re back in control."
    }

    private func watchUserInput() {
        removeMonitor()
        activityMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .leftMouseDown, .rightMouseDown, .keyDown, .scrollWheel]
        ) { [weak self] event in
            guard event.cgEvent?.getIntegerValueField(.eventSourceUserData) != DesktopInput.marker else { return }
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.phase == .review && event.type == .mouseMoved { return }
                self.stop()
            }
        }
    }

    private func removeMonitor() {
        if let activityMonitor { NSEvent.removeMonitor(activityMonitor) }
        activityMonitor = nil
    }

    private func add(_ icon: String, _ title: String, _ detail: String) {
        entries.append(Entry(icon: icon, title: title, detail: detail))
    }

    static func exactAppName(_ request: String) -> String? {
        let known = ["Calculator", "Finder", "TextEdit", "Notes", "Safari", "Preview", "System Settings", "Calendar"]
        let clean = request.trimmingCharacters(in: .whitespacesAndNewlines)
        return known.first { clean.caseInsensitiveCompare("Open " + $0) == .orderedSame }
    }
}
