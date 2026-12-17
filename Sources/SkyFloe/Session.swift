import AppKit
import Observation

@MainActor
@Observable
final class Session {
    enum Phase: String {
        case idle = "Paused", connecting = "Starting", listening = "Listening"
        case transcribing = "Transcribing", checking = "Checking", thinking = "Thinking"
        case acting = "Acting", waiting = "Waiting", takeover = "Take over?"
        var isWorking: Bool { [.checking, .thinking, .acting, .waiting, .takeover].contains(self) }
    }

    enum RuntimeState: Equatable {
        case unchecked, checking, ready, missing, offline
    }

    private enum FollowUp {
        case model(request: String, question: String, mode: SessionMode)
        case mail(MailRequest)
    }

    let voice: VoiceInput
    var voiceEnabled: Bool { voice.enabled }
    var microphoneActive: Bool { voice.active }
    private var operation: Phase?
    let takeover = Takeover()
    let debug = DebugLog()
    @ObservationIgnored private let debugWindow = DebugWindow()
    var phase: Phase {
        if takeover.pending { return .takeover }
        if let operation { return operation }
        if voice.hearing { return .transcribing }
        if voice.active { return .listening }
        return voice.enabled ? .connecting : .idle
    }

    private(set) var note: String? { didSet { overlay.updateNote(self) } }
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
    private(set) var profile: ModelProfile
    @ObservationIgnored let preferences: ModelPreferences

    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var modelTask: Task<Void, Never>?
    @ObservationIgnored private var clearTask: Task<Void, Never>?
    @ObservationIgnored private var activityMonitor: Any?
    @ObservationIgnored private var launched = false
    @ObservationIgnored private var followUp: FollowUp?
    @ObservationIgnored private var drawingInProgress = false
    @ObservationIgnored private var conversation = [String]()
    @ObservationIgnored private var pending = [String]()
    @ObservationIgnored private var completed = [String]()
    @ObservationIgnored private var suspendedSteps = [TaskPlan.Step]()
    @ObservationIgnored let overlay: DesktopOverlay
    private let ownPID = ProcessInfo.processInfo.processIdentifier

    init(voice: VoiceInput? = nil, preferences: ModelPreferences = ModelPreferences()) {
        self.preferences = preferences
        self.profile = preferences.active
        self.voice = voice ?? VoiceInput()
        self.overlay = DesktopOverlay(takeover: takeover)
        self.debug.provider = profile.provider.title
        self.voice.onPrefix = { [weak self] text in self?.receive(text) }
        self.voice.onUtterance = { [weak self] text in self?.receive(text) }
        self.voice.onError = { [weak self] message in
            self?.debug.record(.error, message)
            self?.say(message, hold: true)
        }
        self.voice.onDiagnostic = { [weak self] message in self?.debug.record(.audio, message) }
    }

    func launch() {
        launched = true
        showHUD()
        refreshPermissions()
        if debug.enabled { showDebugLog() }
        if listenAtLaunch { voice.start() }
    }

    func setDebugging(_ enabled: Bool) {
        debug.enabled = enabled
        if enabled { showDebugLog() }
        else { debugWindow.hide() }
    }

    func showDebugLog() {
        if !debug.enabled { debug.enabled = true }
        debugWindow.show(debug)
    }

    func showHUD() {
        overlay.show(session: self, screen: NSScreen.main)
    }

    func clearNote() {
        clearTask?.cancel()
        note = nil
        overlay.clearPointer()
        overlay.clearSketch()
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

    private var engine: ModelClient { ModelClient(profile: profile, log: debug) }

    func apply(_ selection: ModelProfile) throws {
        try preferences.select(selection)
        // No queued command, clarification or transcript should cross provider boundaries.
        let listening = voice.enabled
        if listening { voice.stop() }
        cancelWork()
        conversation.removeAll()
        cancelDownload()
        profile = selection
        debug.provider = selection.provider.title
        runtime = .unchecked
        if listening { voice.start() }
    }

    func checkRuntime() async {
        let client = engine
        guard client.profile.provider == .ollama else { return }
        runtime = .checking
        do {
            let exists = try await client.isInstalled()
            if client.profile == profile { runtime = exists ? .ready : .missing }
        } catch {
            if client.profile == profile { runtime = .offline }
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
        guard profile.provider == .ollama, modelTask == nil else { return }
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
        case "clear the sketch", "clear sketch", "erase the drawing", "clear the canvas", "clear canvas", "clear drawing", "clear the drawing", "clear screen", "clear the screen":
            if drawingInProgress { cancelWork() }
            clearNote()
            return
        case "stop listening", "pause listening", "go to sleep", "pause":
            stop()
            return
        case "stop", "skyfloe stop", "cancel", "never mind", "nevermind", "forget it":
            cancelWork()
            return
        default:
            break
        }
        if takeover.pending {
            if let manual = Takeover.answer(command) { resolveTakeover(manual) }
            return
        }
        if work != nil {
            if let reply = SpokenIntent.quickReply(request) {
                say(reply)
                debug.record(.result, reply)
            } else {
                pending.append(request)
                debug.record(.command, "Queued · \(request)")
            }
            return
        }

        let previous = overlay.drawing
        let sketch = Sketch.intent(request, hasSketch: previous != nil)
        if sketch != .revise { clearNote() }
        let prior = followUp
        followUp = nil
        operation = .checking
        debug.record(.command, request)
        let capture = DesktopCapture()
        work = Task {
            do {
                try await takeover.checkpoint()
                let result: String?
                if let sketch {
                    drawingInProgress = true
                    defer { drawingInProgress = false }
                    result = try await illustrate(request, intent: sketch, previous: previous, capture: capture)
                } else {
                    result = try await handle(request, prior: prior, capture: capture)
                }
                try await takeover.checkpoint()
                if let result {
                    if sketch == nil && followUp == nil && SpokenIntent.route(request) == .desktop {
                        completed = Array((completed + [String(result.prefix(180))]).suffix(3))
                    }
                    say(result, hold: followUp != nil || overlay.drawing != nil)
                    debug.record(.result, result)
                } else {
                    debug.record(.result, "Done")
                }
            } catch {
                if !Task.isCancelled {
                    pending.removeAll()
                    suspendedSteps.removeAll()
                    debug.record(.error, error.localizedDescription)
                    if let error = error as? URLError, [.cannotConnectToHost, .networkConnectionLost, .notConnectedToInternet].contains(error.code) {
                        runtime = .offline
                        say("Can’t reach \(profile.provider.title). Check Settings → Models.")
                    } else {
                        if error is CancellationError { say("Skipped.") }
                        else { say(error is DecodingError ? SkyFloeError.invalidDecision.localizedDescription : error.localizedDescription) }
                    }
                }
            }
            removeMonitor()
            endTakeover()
            overlay.clearCursor()
            overlay.hideLaunchTile()
            await capture.stop()
            work = nil
            operation = nil
            if !pending.isEmpty, followUp == nil {
                let next = pending.removeFirst()
                receive(next)
            }
        }
    }

    private func illustrate(_ request: String, intent: Sketch.Request, previous: Sketch?, capture: DesktopCapture) async throws -> String {
        let client = engine
        try await requireModel(client)
        let front = NSWorkspace.shared.frontmostApplication
        let center = front.map { frontWindowCenter($0.processIdentifier) } ?? .zero
        guard var screen = NSScreen.screens.first(where: { CGDisplayBounds($0.displayID).contains(center) }) ?? NSScreen.main else {
            throw SkyFloeError.screenUnavailable
        }
        var image: Data?
        var window: AXUIElement?
        if intent == .annotate {
            refreshPermissions()
            guard screenAllowed else { throw SkyFloeError.screenPermission }
            guard let pid = front?.processIdentifier, pid != ownPID, !DesktopAccess.focus(pid).isSecure else {
                throw SkyFloeError.focusChanged
            }
            window = DesktopAccess.window(pid)
            let frame = try await capture.frame(near: center)
            guard let active = NSScreen.screens.first(where: { $0.displayID == frame.displayID }) else { throw SkyFloeError.screenUnavailable }
            screen = active
            image = frame.image
        }
        operation = .thinking
        let sketch = try await client.sketch(request, intent: intent, previous: previous, image: image, size: screen.frame.size)
        try Task.checkCancellation()
        if intent == .annotate, let pid = front?.processIdentifier {
            try await checkFront(pid)
            guard DesktopInput.sameControl(window, DesktopAccess.window(pid)) else { throw SkyFloeError.focusChanged }
        }
        guard NSScreen.screens.contains(screen) else { throw SkyFloeError.screenUnavailable }
        overlay.draw(sketch, on: screen)
        debug.record(.result, "Canvas · \(sketch.marks.count) marks")
        return sketch.caption.isEmpty ? "Say “clear canvas” to dismiss." : sketch.caption
    }

    private func handle(_ input: String, prior: FollowUp?, capture: DesktopCapture) async throws -> String? {
        let client = engine
        var request = input
        var selectedMode = mode
        if let reply = SpokenIntent.quickReply(input) {
            followUp = prior
            remember(input, answer: reply)
            debug.record(.control, "Conversation · instant reply · no desktop access")
            return reply
        }
        refreshPermissions()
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
            if ["clear that", "clear the screen", "clear the note", "clear the pointer"].contains(clean) { return nil }
            let route = SpokenIntent.route(input)
            if mode == .control, route == .desktop {
                if let site = SpokenIntent.webAddress(input) {
                    return try await navigate(site.url, browser: site.browser)
                }
                if let name = SpokenIntent.appName(input), let url = await DesktopInput.installedApp(name) {
                    try await openVisibly(url)
                    return "Opened \(url.deletingPathExtension().lastPathComponent)."
                }
                if var mail = MailRequest(input) { return try await compose(&mail) }
                if let text = SpokenIntent.literalText(input),
                   clean.range(of: #"\bthen\s+(?:click|press|open|go to|switch|search|scroll|select|save)\b"#, options: .regularExpression) == nil {
                    try await typeInFocusedField(text)
                    return "Done."
                }
            }
            switch route {
            case .conversation:
                debug.record(.control, "Conversation · text only · no desktop access")
                try await requireModel(client)
                operation = .thinking
                let answer = try await client.answer(input, context: conversation)
                try await takeover.checkpoint()
                remember(input, answer: answer)
                return answer
            case .screenQuestion:
                selectedMode = .guide
            case .desktop:
                break
            }
        }
        let named = NamedControl.plan(request, mode: selectedMode)
        if selectedMode == .guide || named != nil {
            if named == nil { try await requireModel(client) }
            guard screenAllowed else { throw SkyFloeError.screenPermission }
            guard selectedMode == .guide || controlAllowed else { throw SkyFloeError.accessibilityPermission }
            return try await run(request, mode: selectedMode, client: client, capture: capture, named: named)
        }
        try await requireModel(client)
        operation = .thinking
        let front = NSWorkspace.shared.frontmostApplication
        if activityMonitor == nil { watchUserInput() }
        let document = controlAllowed ? front.flatMap { BrowserAccess.document($0.processIdentifier) } : nil
        let plan = try await client.plan(request, app: front?.localizedName ?? "", context: completed, document: document)
        try await takeover.checkpoint()
        if plan.steps.first?.tool != .open, front?.processIdentifier != NSWorkspace.shared.frontmostApplication?.processIdentifier {
            throw SkyFloeError.focusChanged
        }
        var steps = plan.steps + suspendedSteps
        suspendedSteps.removeAll()
        debug.record(.plan, steps.map { "\($0.tool.rawValue) · \($0.value)" }.joined(separator: " → "))
        var result = ""
        var site = document
        var expectedPID = front?.processIdentifier
        while !steps.isEmpty {
            try await takeover.checkpoint()
            guard mode == .control else { throw SkyFloeError.guideOnly }
            let step = steps.removeFirst()
            debug.record(.control, "Next · \(step.tool.rawValue) · \(step.value)")
            if let expectedPID, step.tool != .open { try await checkFront(expectedPID) }
            switch step.tool {
            case .reply: result = step.value
            case .ask:
                followUp = .model(request: request, question: step.value, mode: selectedMode)
                result = step.value
            case .open:
                guard let url = await DesktopInput.installedApp(step.value) else { throw SkyFloeError.appNotFound(step.value) }
                try await openVisibly(url)
                site = nil
                result = "Opened \(url.deletingPathExtension().lastPathComponent)."
            case .navigate:
                guard let url = TaskPlan.address(step.value) else { throw SkyFloeError.invalidDecision }
                result = try await navigate(url)
                site = url
            case .search:
                guard let pid = expectedPID else { throw SkyFloeError.focusChanged }
                result = try await searchPage(step.value, pid: pid, site: site ?? BrowserAccess.document(pid))
            case .interact:
                guard controlAllowed else { throw SkyFloeError.accessibilityPermission }
                if let pid = expectedPID, let reply = try await tryPanel(goal: step.value, pid: pid, client: client) {
                    result = reply
                } else {
                    guard screenAllowed else { throw SkyFloeError.screenPermission }
                    result = try await run(step.value, mode: selectedMode, client: client, capture: capture,
                                           named: NamedControl.plan(step.value, mode: selectedMode))
                }
            }
            try await takeover.checkpoint()
            if followUp != nil { suspendedSteps = steps; return result }
            expectedPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
            if !steps.isEmpty { say(result) }
        }
        return result
    }

    private func remember(_ input: String, answer: String) {
        conversation.append("User: " + String(input.prefix(300)))
        conversation.append("Assistant: " + String(answer.prefix(300)))
        conversation = Array(conversation.suffix(6))
    }

    private func compose(_ mail: inout MailRequest) async throws -> String {
        if let name = mail.recipient, !name.isEmpty, mail.draft == nil {
            if !name.contains("@") {
                mail.requireAddress()
                followUp = .mail(mail)
                return "What’s the email address for \(name)?"
            }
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

    private func requireModel(_ client: ModelClient) async throws {
        debug.record(.model, "\(client.profile.provider.title) · \(client.profile.displayModel)")
        guard try await client.isInstalled() else {
            runtime = .missing
            throw SkyFloeError.modelUnavailable(client.model)
        }
        try await takeover.checkpoint()
        if client.profile.provider == .ollama { runtime = .ready }
    }

    private func run(_ request: String, mode: SessionMode, client: ModelClient,
                     capture: DesktopCapture, named: [NamedControl]?) async throws -> String {
        if mode == .control, activityMonitor == nil { watchUserInput() }
        var history: [String] = []
        var previousDecision: String?
        var repeats = 0
        var staleRetries = 0
        var directPID: pid_t?

        for step in 1...14 {
            try await takeover.checkpoint()
            guard let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier != ownPID else {
                throw SkyFloeError.focusChanged
            }
            let pid = front.processIdentifier
            let name = front.localizedName ?? "Current app"
            operation = .checking
            debug.record(.screen, "Step \(step) · Reading \(name)")
            let window = DesktopAccess.window(pid)
            let frame = try await capture.frame(near: frontWindowCenter(pid))
            overlay.move(to: frame.displayID)
            let snapshot = await DesktopAccess.snapshot(pid: pid, bounds: frame.bounds)
            try await takeover.checkpoint()
            if snapshot.isSecure {
                throw SkyFloeError.runtime("Move focus away from the password field before continuing.")
            }
            let focused = snapshot.focusedRole.map { "Focused: \($0) \(snapshot.focusedLabel ?? "")" } ?? ""
            let controls = snapshot.controls.map(\.candidate)
            var direct: Decision?
            if let named, step <= named.count {
                let command = named[step - 1]
                if command.matches(controls).count > 1 {
                    followUp = .model(request: request, question: "Which “\(command.label)” control do you mean?", mode: mode)
                    return "Which “\(command.label)” control do you mean?"
                }
                if let expectedApp = command.app, expectedApp.caseInsensitiveCompare(name) != .orderedSame {
                    throw SkyFloeError.runtime("Bring \(expectedApp) to the front and run the request again.")
                }
                if let directPID, directPID != pid { throw SkyFloeError.focusChanged }
                direct = command.resolve(controls)
                if direct == nil { direct = await command.readText(in: frame.image) }
                if direct == nil, command.action == .click || named.count > 1 {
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
                try await takeover.checkpoint()
                operation = .thinking
                let visualMode: SessionMode = named?.first?.action == .point ? .guide : mode
                decision = try await client.decide(task: request, mode: visualMode, app: name,
                                                   controls: controls, focus: focused,
                                                   history: Array(history.suffix(4)), image: frame.image)
            }
            try await takeover.checkpoint()
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { throw SkyFloeError.focusChanged }
            if let plan = decision.plan {
                debug.record(.plan, plan.joined(separator: " → "), detail: decision.planningDetail)
            }
            if let verification = decision.verification, verification != .initial {
                debug.record(.verification, "\(verification.rawValue) · \(decision.observation ?? "")")
            }
            if decision.action == .ask {
                followUp = .model(request: request, question: decision.reason, mode: mode)
                return decision.reason
            }
            if decision.action == .finish { return decision.reason }

            repeats = previousDecision == decision.identity ? repeats + 1 : 0
            let limit = decision.action == .wait ? 3 : (direct != nil || decision.action == .scroll ? 2 : 1)
            guard repeats < limit else {
                throw SkyFloeError.runtime("The model repeated the same step. Give it a narrower instruction.")
            }
            previousDecision = decision.identity

            let control = decision.target.flatMap { id in snapshot.controls.first { $0.id == id } }
            if decision.target != nil && control == nil { throw SkyFloeError.targetUnavailable }
            let point = control?.point ?? decision.point(in: frame.bounds)
            if decision.action == .point, let point {
                if let control { _ = try DesktopAccess.validate(control, pid: pid) }
                overlay.point(at: point, on: frame.displayID)
                return decision.reason
            }

            let cursorPoint: CGPoint?
            switch decision.action {
            case .click, .scroll: cursorPoint = point
            case .key, .type: cursorPoint = snapshot.focused.flatMap(DesktopAccess.center)
            default: cursorPoint = nil
            }
            operation = decision.action == .wait ? .waiting : .acting
            let destination = control.map { "AX \($0.id) · \($0.label)" } ?? decision.actionDescription
            let location = cursorPoint.map { " · (\(Int($0.x)), \(Int($0.y)))" } ?? ""
            debug.record(.control, "Proposed · \(name) · \(decision.action.rawValue) · \(destination)\(location)")
            if mode == .control, let cursorPoint, frame.bounds.contains(cursorPoint) {
                try await overlay.moveCursor(to: cursorPoint, on: frame.displayID)
            }
            try await takeover.checkpoint()
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { throw SkyFloeError.focusChanged }
            guard DesktopInput.sameControl(window, DesktopAccess.window(pid)) else { throw SkyFloeError.focusChanged }
            if decision.action == .click, control == nil {
                // The label may have moved while the cursor was traveling.
                guard let named, step <= named.count, let point else { throw SkyFloeError.targetUnavailable }
                let fresh = try await capture.frame(near: frontWindowCenter(pid))
                guard fresh.displayID == frame.displayID, fresh.bounds == frame.bounds,
                      let match = await named[step - 1].readText(in: fresh.image),
                      let live = match.point(in: fresh.bounds),
                      hypot(live.x - point.x, live.y - point.y) <= 4 else { throw SkyFloeError.targetUnavailable }
                try await checkFront(pid)
            }
            do {
                try await perform(decision, control: control, point: point, pid: pid, snapshot: snapshot, frame: frame)
            } catch SkyFloeError.targetUnavailable where named == nil && staleRetries < 1 {
                staleRetries += 1
                debug.record(.verification, "Target changed before input · no click posted · reading a fresh screen")
                previousDecision = nil
                repeats = 0
                continue
            }
            staleRetries = 0
            debug.record(.action, "\(name) · \(decision.action.rawValue) · \(destination)\(location)")
            if cursorPoint != nil { overlay.pulseCursor() }
            let detail = control.map { "\($0.label) · \(decision.reason)" } ?? decision.reason
            history.append("Attempted \(decision.action.rawValue): \(detail). Expected: \(decision.expectedResult ?? "Check the updated control state.")")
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
            guard let url = await DesktopInput.installedApp(name) else { throw SkyFloeError.appNotFound(name) }
            try await openVisibly(url)
        case .wait:
            return
        case .type, .key:
            let current = DesktopAccess.focus(pid)
            guard !current.isSecure, DesktopInput.sameControl(snapshot.focused, current.focused) else {
                throw SkyFloeError.focusChanged
            }
            if decision.action == .type {
                guard current.editable else { throw SkyFloeError.targetUnavailable }
                try await DesktopInput.type(decision.text ?? "", pid: pid, focused: current.focused, takeover: takeover)
            } else if let key = decision.text.flatMap({ DesktopKey(rawValue: $0.lowercased()) }) {
                try DesktopInput.key(key)
            }
        case .click, .scroll:
            guard var point, frame.bounds.contains(point) else { throw SkyFloeError.targetUnavailable }
            if let control {
                point = try DesktopAccess.validate(control, pid: pid)
                if decision.action == .click, DesktopAccess.supportsPress(control.element) {
                    guard AXUIElementPerformAction(control.element, kAXPressAction as CFString) == .success else {
                        throw SkyFloeError.inputFailed
                    }
                    return
                }
            }
            var owner: pid_t = 0
            var hit: AXUIElement?
            let system = AXUIElementCreateSystemWide()
            AXUIElementSetMessagingTimeout(system, 0.12)
            guard AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &hit) == .success,
                  let hit, AXUIElementGetPid(hit, &owner) == .success, owner == pid else {
                throw SkyFloeError.targetUnavailable
            }
            if let control, !DesktopAccess.isWithin(hit, control: control.element) {
                throw SkyFloeError.targetUnavailable
            }
            if decision.action == .scroll {
                try DesktopInput.scroll(decision.text ?? "", at: point, pid: pid)
            } else {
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

    func stop() {
        voice.stop()
        cancelWork()
        conversation.removeAll()
    }

    private func cancelWork() {
        followUp = nil
        pending.removeAll()
        suspendedSteps.removeAll()
        completed.removeAll()
        if work != nil { debug.record(.control, "Cancelled") }
        work?.cancel()
        endTakeover()
        operation = nil
        removeMonitor()
        clearNote()
        overlay.clearCursor()
        overlay.hideLaunchTile()
    }

    func beginThinking() { operation = .thinking }

    func beginActing() {
        operation = .acting
        if activityMonitor == nil { watchUserInput() }
    }

    private func endTakeover() {
        takeover.end()
        overlay.updateNote(self)
    }

    func resolveTakeover(_ manual: Bool) {
        guard takeover.pending else { return }
        if manual { takeControl() }
        else {
            debug.record(.control, "Resumed")
            takeover.resume(at: NSEvent.mouseLocation, time: ProcessInfo.processInfo.systemUptime)
            overlay.updateNote(self)
        }
    }

    private func takeControl() {
        cancelWork()
        say("You’re in control.")
    }

    private func watchUserInput() {
        removeMonitor()
        guard launched else { return }
        takeover.begin(at: NSEvent.mouseLocation, time: ProcessInfo.processInfo.systemUptime)
        activityMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .leftMouseDown, .rightMouseDown,
                       .otherMouseDown, .keyDown, .scrollWheel]
        ) { [weak self] event in
            guard event.cgEvent?.getIntegerValueField(.eventSourceUserData) != DesktopInput.marker else { return }
            MainActor.assumeIsolated {
                guard let self, self.work != nil, self.operation != nil else { return }
                let location = event.window == nil ? event.locationInWindow : NSEvent.mouseLocation
                if self.debugWindow.contains(location), event.type != .keyDown { return }
                let motion = [.mouseMoved, .leftMouseDragged, .rightMouseDragged].contains(event.type)
                let result = self.takeover.move(to: location, time: event.timestamp)
                if result == .takeOver { self.takeControl(); return }
                // Ordinary pointer travel never interrupts. Explicit input cancels
                // a desktop task directly so there is no takeover confirmation loop.
                if !motion { self.takeControl() }
            }
        }
    }

    private func removeMonitor() {
        if let activityMonitor { NSEvent.removeMonitor(activityMonitor) }
        activityMonitor = nil
    }

}
