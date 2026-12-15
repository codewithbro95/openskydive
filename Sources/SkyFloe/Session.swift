import AppKit
import Observation

@MainActor
@Observable
final class Session {
    enum Phase: String {
        case idle = "Paused", connecting = "Starting", listening = "Listening"
        case transcribing = "Transcribing", thinking = "Thinking", acting = "Working", review = "Review"
        var isWorking: Bool { [.thinking, .acting, .review].contains(self) }
    }

    enum RuntimeState: Equatable {
        case unchecked, checking, ready, missing, offline
    }

    struct Review {
        let action: String
    }

    private enum FollowUp {
        case model(request: String, question: String, mode: SessionMode)
        case mail(MailRequest)
    }

    let voice: VoiceInput
    var voiceEnabled: Bool { voice.enabled }
    var microphoneActive: Bool { voice.active }
    private var operation: Phase?
    private var thinkingUntil: ContinuousClock.Instant?
    var phase: Phase {
        if let operation { return operation }
        if voice.hearing { return .transcribing }
        if voice.active { return .listening }
        return voice.enabled ? .connecting : .idle
    }

    private(set) var note: String? { didSet { overlay.updateNote(self) } }
    private(set) var review: Review? { didSet { overlay.updateNote(self) } }
    var listenAtLaunch = UserDefaults.standard.object(forKey: "listenAtLaunch") as? Bool ?? true {
        didSet { UserDefaults.standard.set(listenAtLaunch, forKey: "listenAtLaunch") }
    }
    var mode = SessionMode(rawValue: UserDefaults.standard.string(forKey: "mode") ?? "") ?? .control {
        didSet { UserDefaults.standard.set(mode.rawValue, forKey: "mode") }
    }
    var voicePermissions = false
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

    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var modelTask: Task<Void, Never>?
    @ObservationIgnored private var clearTask: Task<Void, Never>?
    @ObservationIgnored private var response: CheckedContinuation<Bool, Never>?
    @ObservationIgnored private var activityMonitor: Any?
    @ObservationIgnored private var followUp: FollowUp?
    @ObservationIgnored private var conversation = [String]()
    @ObservationIgnored private var pendingRequest: String?
    @ObservationIgnored let overlay = DesktopOverlay()
    private let ownPID = ProcessInfo.processInfo.processIdentifier

    init(voice: VoiceInput? = nil) {
        self.voice = voice ?? VoiceInput()
        self.voice.onUtterance = { [weak self] text in self?.receive(text) }
        self.voice.onError = { [weak self] message in self?.say(message, hold: true) }
    }

    func launch() {
        showHUD()
        refreshPermissions()
        if listenAtLaunch { voice.start() }
    }

    func showHUD() {
        overlay.show(session: self, screen: NSScreen.main)
    }

    func clearNote() {
        clearTask?.cancel()
        note = nil
        overlay.clearPointer()
    }

    func say(_ text: String, hold: Bool = false) {
        clearTask?.cancel()
        let words = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        note = words.count <= 144 ? words : String(words.prefix(141)) + "…"
        guard !hold else { return }
        clearTask = Task {
            try? await Task.sleep(for: .seconds(max(4, min(12, words.count / 12))))
            if !Task.isCancelled { clearNote() }
        }
    }

    func refreshPermissions() {
        screenAllowed = CGPreflightScreenCaptureAccess()
        controlAllowed = AXIsProcessTrusted()
        voicePermissions = Dictation.authorized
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

    func openPrivacy(_ page: String) {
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
        if voice.enabled { stop() }
        else {
            showHUD()
            if followUp == nil { clearNote() }
            voice.start()
        }
    }

    func receive(_ input: String) {
        let request = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let command = SpokenIntent.clean(request)
        guard !command.isEmpty else { return }
        switch command {
        case "stop listening", "pause listening", "go to sleep", "pause":
            stop()
            return
        case "stop", "skyfloe stop", "cancel", "never mind", "nevermind", "forget it":
            cancelWork()
            return
        default:
            break
        }
        if review != nil {
            if ["allow once", "yes allow once", "go ahead", "yes go ahead"].contains(command) { approve(true) }
            if ["no", "skip", "don't", "skip it"].contains(command) { approve(false) }
            return
        }
        if work != nil {
            pendingRequest = request
            work?.cancel()
            return
        }

        clearNote()
        let prior = followUp
        followUp = nil
        operation = .thinking
        thinkingUntil = ContinuousClock.now.advanced(by: .milliseconds(350))
        let capture = DesktopCapture()
        work = Task {
            do {
                try Task.checkCancellation()
                let result = try await handle(request, prior: prior, capture: capture)
                try Task.checkCancellation()
                if let result {
                    say(result, hold: followUp != nil)
                }
            } catch {
                if !Task.isCancelled {
                    if let error = error as? URLError, [.cannotConnectToHost, .networkConnectionLost, .notConnectedToInternet].contains(error.code) {
                        runtime = .offline
                        say(SkyFloeError.runtimeOffline.localizedDescription)
                    } else {
                        if error is CancellationError { say("Skipped.") }
                        else { say(error is DecodingError ? SkyFloeError.invalidDecision.localizedDescription : error.localizedDescription) }
                    }
                }
            }
            removeMonitor()
            overlay.clearCursor()
            overlay.hideLaunchTile()
            await capture.stop()
            if operation == .thinking, let until = thinkingUntil, !Task.isCancelled {
                try? await Task.sleep(until: until, clock: .continuous)
            }
            thinkingUntil = nil
            work = nil
            operation = nil
            if let next = pendingRequest {
                pendingRequest = nil
                followUp = nil
                receive(next)
            }
        }
    }

    private func handle(_ input: String, prior: FollowUp?, capture: DesktopCapture) async throws -> String? {
        refreshPermissions()
        let client = engine
        var request = input
        var selectedMode = mode
        switch prior {
        case .model(let task, let question, let previousMode):
            selectedMode = mode == .guide ? .guide : previousMode
            request = "\(task)\nYou asked: \(question)\nUser answered: \(input)"
        case .mail(var mail) where mode == .control:
            mail.addAnswer(input)
            return try await compose(&mail)
        default:
            let input = SpokenIntent.instruction(input)
            request = input
            let clean = SpokenIntent.clean(input)
            if ["hi", "hello", "hey skyfloe", "can you hear me", "hear me", "are you there", "hey", "hi skyfloe", "hello skyfloe"].contains(clean) {
                return "Yes, I can hear you."
            }
            if ["clear that", "clear the screen", "clear the note", "clear the pointer"].contains(clean) { return nil }
            if mode == .control {
                if let calculation = CalculatorRequest(input) {
                    return try await calculate(calculation)
                }
                if let site = SpokenIntent.webAddress(input) {
                    return try await visit(site.url, browser: site.browser)
                }
                if let name = SpokenIntent.appName(input), let url = DesktopInput.installedApp(name) {
                    try await openVisibly(url)
                    return "Opened \(url.deletingPathExtension().lastPathComponent)."
                }
                if var mail = MailRequest(input) { return try await compose(&mail) }
                if let text = SpokenIntent.literalText(input) {
                    try await typeInFocusedField(text)
                    return "Done."
                }
            }
            if SpokenIntent.isQuestion(input) || (!conversation.isEmpty && SpokenIntent.clean(input).hasPrefix("and ")) {
                if !SpokenIntent.refersToScreen(input) {
                    try await requireModel(client)
                    let answer = try await client.answer(input, context: conversation)
                    try Task.checkCancellation()
                    conversation.append("User: " + String(input.prefix(300)))
                    conversation.append("Assistant: " + String(answer.prefix(200)))
                    conversation = Array(conversation.suffix(4))
                    return answer
                }
                selectedMode = .guide
            }
        }
        let named = NamedControl.plan(request, mode: selectedMode)
        if named == nil { try await requireModel(client) }
        guard screenAllowed else { throw SkyFloeError.screenPermission }
        guard selectedMode == .guide || controlAllowed else { throw SkyFloeError.accessibilityPermission }
        watchUserInput()
        return try await run(request, mode: selectedMode, client: client, capture: capture, named: named)
    }

    private func compose(_ mail: inout MailRequest) async throws -> String {
        if let name = mail.recipient, !name.isEmpty, mail.draft == nil {
            guard controlAllowed else { throw SkyFloeError.accessibilityPermission }
            guard let draft = try await prepareDraft(to: name) else { return "I left the draft open." }
            mail.draft = draft
        }
        if let question = mail.question {
            try Task.checkCancellation()
            followUp = .mail(mail)
            return question
        }
        guard controlAllowed else { throw SkyFloeError.accessibilityPermission }
        return try await finishDraft(mail)
    }

    private func requireModel(_ client: Ollama) async throws {
        guard try await client.isInstalled() else {
            runtime = .missing
            throw SkyFloeError.modelUnavailable(client.model)
        }
        runtime = .ready
    }

    private func run(_ request: String, mode: SessionMode, client: Ollama,
                     capture: DesktopCapture, named: [NamedControl]?) async throws -> String {
        var history: [String] = []
        var previousDecision: String?
        var repeats = 0
        var directPID: pid_t?

        for step in 1...14 {
            try Task.checkCancellation()
            guard let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier != ownPID else {
                throw SkyFloeError.focusChanged
            }
            let pid = front.processIdentifier
            let name = front.localizedName ?? "Current app"
            operation = .thinking
            let frame = try await capture.frame(near: frontWindowCenter(pid))
            overlay.move(to: frame.displayID)
            let snapshot = await DesktopAccess.snapshot(pid: pid, bounds: frame.bounds)
            if snapshot.isSecure {
                throw SkyFloeError.runtime("Move focus away from the password field before continuing.")
            }
            let focused = snapshot.focusedRole.map { "Focused: \($0) \(snapshot.focusedLabel ?? "")" } ?? ""
            let controls = ([focused] + snapshot.controls.map(\.description)).filter { !$0.isEmpty }.joined(separator: "\n")
            var direct: Decision?
            if let named, step <= named.count {
                let command = named[step - 1]
                if let expectedApp = command.app, expectedApp.caseInsensitiveCompare(name) != .orderedSame {
                    throw SkyFloeError.runtime("Bring \(expectedApp) to the front and run the request again.")
                }
                if let directPID, directPID != pid { throw SkyFloeError.focusChanged }
                direct = command.resolve(snapshot.controls.map { ($0.id, $0.role, $0.label) })
                if direct == nil { direct = await command.readText(in: frame.image) }
                if named.count > 1, direct == nil {
                    throw SkyFloeError.runtime("Couldn’t locate “\(command.label)” in \(name).")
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
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { throw SkyFloeError.focusChanged }
            if decision.action == .ask {
                followUp = .model(request: request, question: decision.reason, mode: mode)
                return decision.reason
            }
            if decision.action == .finish { return decision.reason }

            repeats = previousDecision == decision.identity ? repeats + 1 : 0
            guard repeats < (decision.action == .wait ? 3 : 2) else {
                throw SkyFloeError.runtime("The model repeated the same step. Give it a narrower instruction.")
            }
            previousDecision = decision.identity

            let control = decision.target.flatMap { id in snapshot.controls.first { $0.id == id } }
            if decision.target != nil && control == nil { throw SkyFloeError.targetUnavailable }
            let point = control?.point ?? decision.point(in: frame.bounds)
            if decision.action == .point, let point {
                overlay.point(at: point, on: frame.displayID)
                return decision.reason
            }

            let assessment = ActionReview.assess(decision, role: control?.role, label: control?.label,
                                                 appID: front.bundleIdentifier, editable: snapshot.editable)
            let cursorPoint: CGPoint?
            switch decision.action {
            case .click, .scroll: cursorPoint = point
            case .key, .type: cursorPoint = snapshot.focused.flatMap(DesktopAccess.center)
            default: cursorPoint = nil
            }
            operation = .acting
            if mode == .control, let cursorPoint, frame.bounds.contains(cursorPoint) {
                try await overlay.moveCursor(to: cursorPoint, on: frame.displayID)
            }
            if case .required = assessment {
                if let point { overlay.point(at: point, on: frame.displayID) }
                let actual = decision.action == .click
                    ? "Click \(control?.label ?? "the highlighted location") in \(name)."
                    : decision.reviewDescription
                let approved = await ask(actual)
                overlay.clearPointer()
                guard approved else {
                    if Task.isCancelled { throw CancellationError() }
                    return "Skipped."
                }
            }

            try Task.checkCancellation()
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { throw SkyFloeError.focusChanged }
            try await perform(decision, control: control, point: point, pid: pid, snapshot: snapshot, frame: frame)
            if cursorPoint != nil { overlay.pulseCursor() }
            let detail = control.map { "\($0.label) · \(decision.reason)" } ?? decision.reason
            history.append("\(decision.action.rawValue): \(detail)")
            if direct != nil, let named, step == named.count {
                try await Task.sleep(for: .milliseconds(155))
                return named.count == 1 ? decision.reason : "Done."
            }
            try await Task.sleep(for: decision.action == .wait ? .milliseconds(750) : .milliseconds(420))
        }
        throw SkyFloeError.runtime("The 14-step limit was reached. Give SkyFloe a shorter follow-up.")
    }

    private func perform(_ decision: Decision, control: AccessControl?, point: CGPoint?, pid: pid_t,
                         snapshot: AccessSnapshot, frame: DesktopFrame) async throws {
        switch decision.action {
        case .open:
            let name = decision.text ?? ""
            guard let url = DesktopInput.installedApp(name) else { throw SkyFloeError.appNotFound(name) }
            try await openVisibly(url)
        case .wait:
            return
        case .type, .key:
            let current = DesktopAccess.focus(pid)
            guard !current.isSecure, DesktopInput.sameControl(snapshot.focused, current.focused) else {
                throw SkyFloeError.focusChanged
            }
            if decision.action == .type {
                try await DesktopInput.type(decision.text ?? "", pid: pid, focused: current.focused)
            } else if let key = decision.text.flatMap({ DesktopKey(rawValue: $0.lowercased()) }) {
                try DesktopInput.key(key)
            }
        case .click, .scroll:
            guard var point, frame.bounds.contains(point) else { throw SkyFloeError.targetUnavailable }
            if let control {
                guard let current = DesktopAccess.center(control.element),
                      hypot(current.x - point.x, current.y - point.y) < 14,
                      DesktopAccess.string(control.element, kAXRoleAttribute) == control.role else {
                    throw SkyFloeError.targetUnavailable
                }
                point = current
            }
            var owner: pid_t = 0
            var hit: AXUIElement?
            let system = AXUIElementCreateSystemWide()
            AXUIElementSetMessagingTimeout(system, 0.12)
            guard AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &hit) == .success,
                  let hit, AXUIElementGetPid(hit, &owner) == .success, owner == pid else {
                throw SkyFloeError.targetUnavailable
            }
            if decision.action == .scroll {
                try DesktopInput.scroll(decision.text ?? "", at: point, pid: pid)
            } else {
                if let control, control.role == "AXButton",
                   AXUIElementPerformAction(control.element, kAXPressAction as CFString) == .success { return }
                try DesktopInput.click(point, pid: pid)
            }
        case .point, .ask, .finish:
            break
        }
    }

    func frontWindowCenter(_ pid: pid_t) -> CGPoint {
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

    func ask(_ action: String) async -> Bool {
        guard !Task.isCancelled else { return false }
        return await withCheckedContinuation { continuation in
            response = continuation
            review = Review(action: action)
            operation = .review
        }
    }

    func approve(_ allow: Bool) {
        guard let response else { return }
        self.response = nil
        review = nil
        operation = .acting
        response.resume(returning: allow)
    }

    func stop() {
        voice.stop()
        cancelWork()
        conversation.removeAll()
    }

    private func cancelWork() {
        followUp = nil
        pendingRequest = nil
        work?.cancel()
        approve(false)
        operation = nil
        removeMonitor()
        clearNote()
        overlay.clearCursor()
        overlay.hideLaunchTile()
    }

    func beginActing() {
        operation = .acting
        watchUserInput()
    }

    private func watchUserInput() {
        removeMonitor()
        var anchor = NSEvent.mouseLocation
        activityMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .leftMouseDown, .rightMouseDown, .keyDown, .scrollWheel]
        ) { [weak self] event in
            guard event.cgEvent?.getIntegerValueField(.eventSourceUserData) != DesktopInput.marker else { return }
            MainActor.assumeIsolated {
                guard let self else { return }
                if event.type == .mouseMoved {
                    let location = NSEvent.mouseLocation
                    if self.phase == .review { anchor = location; return }
                    guard hypot(location.x - anchor.x, location.y - anchor.y) > 5 else { return }
                }
                self.cancelWork()
                self.say("Stopped when you took over.")
            }
        }
    }

    private func removeMonitor() {
        if let activityMonitor { NSEvent.removeMonitor(activityMonitor) }
        activityMonitor = nil
    }

}
