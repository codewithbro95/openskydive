import AppKit

@MainActor
final class SettingsWindow: NSWindowController, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate {
    let session: Session
    let models: ModelSettings
    private let sidebar = NSTableView()
    private let status = Form.label("", size: 13, color: .secondaryLabelColor)
    private let dot = Form.symbol("circle.fill", color: .systemGreen, size: 9)
    private let scroll = NSScrollView()
    private let pages = SettingsPane.allCases
    private var selected = SettingsPane.models
    private var updates: Task<Void, Never>?
    private var refreshSection: (() -> Void)?

    init(session: Session) {
        self.session = session
        self.models = ModelSettings(session: session)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 630),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        super.init(window: window)
        window.title = "SkyFloe Settings"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.delegate = self
        let split = NSSplitViewController()
        split.splitView.isVertical = true
        split.splitView.dividerStyle = .thin
        let source = NSViewController()
        source.view = sidebarView()
        let sidebarItem = NSSplitViewItem(sidebarWithViewController: source)
        sidebarItem.minimumThickness = 216
        sidebarItem.maximumThickness = 248
        sidebarItem.preferredThicknessFraction = 0.245
        sidebarItem.canCollapse = false
        let detail = NSViewController()
        detail.view = SettingsBackground()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.automaticallyAdjustsContentInsets = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        detail.view.addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: detail.view.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: detail.view.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: detail.view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: detail.view.trailingAnchor)
        ])
        split.addSplitViewItem(sidebarItem)
        split.addSplitViewItem(NSSplitViewItem(viewController: detail))
        window.contentViewController = split
        window.contentMinSize = NSSize(width: 825, height: 525)
        window.setContentSize(NSSize(width: 900, height: 630))
        window.center()
        window.setFrameAutosaveName("SkyFloe.ModelSettings")
        models.onChange = { [weak self] in
            guard let self, self.selected == .models else { return }
            self.render(animate: false)
        }
        sidebar.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)
    }

    required init?(coder: NSCoder) { fatalError() }

    func present() {
        NSApp.activate()
        if window?.isVisible != true {
            models.reset()
            session.voice.refreshInputs()
            session.refreshPermissions()
            render(animate: false)
        }
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        updates?.cancel()
        updates = Task { [weak self] in
            var tick = 0
            while !Task.isCancelled {
                self?.refresh(tick)
                tick += 1
                do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
            }
        }
        models.checkLocal()
    }

    func windowWillClose(_ notification: Notification) {
        updates?.cancel()
        updates = nil
        refreshSection = nil
        models.reset()
        scroll.documentView = nil
    }

    private func refresh(_ tick: Int) {
        let phase = session.phase
        status.stringValue = phase.rawValue
        dot.contentTintColor = session.microphoneActive ? .systemGreen : (phase.isWorking ? .systemBlue : .secondaryLabelColor)
        if tick % 10 == 0 {
            if selected == .privacy { session.refreshPermissions() }
            if selected == .voice && !session.voice.enabled { session.voice.refreshInputs() }
        }
        if selected == .models { models.refresh() }
        refreshSection?()
    }

    private func sidebarView() -> NSView {
        let view = SidebarTint()
        let icon = NSImageView()
        if let file = Bundle.main.url(forResource: "mark", withExtension: "png") { icon.image = NSImage(contentsOf: file) }
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.widthAnchor.constraint(equalToConstant: 47).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 47).isActive = true
        let brand = Form.stack([icon, Form.stack([Form.label("SkyFloe", size: 20, weight: .bold),
                                                  Form.label("Settings", size: 14, color: .secondaryLabelColor)],
                                                 vertical: true, spacing: 2)], spacing: 11)
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("pane"))
        column.resizingMask = .autoresizingMask
        sidebar.addTableColumn(column)
        sidebar.headerView = nil
        sidebar.rowHeight = 38
        sidebar.intercellSpacing = NSSize(width: 0, height: 3)
        sidebar.selectionHighlightStyle = .regular
        sidebar.style = .fullWidth
        sidebar.focusRingType = .none
        sidebar.backgroundColor = .clear
        sidebar.dataSource = self
        sidebar.delegate = self
        sidebar.allowsEmptySelection = false
        sidebar.setAccessibilityLabel("Settings sections")
        let footer = Form.stack([dot, status], spacing: 8)
        for child in [brand, sidebar, footer] {
            child.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(child)
        }
        NSLayoutConstraint.activate([
            brand.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 21),
            brand.topAnchor.constraint(equalTo: view.topAnchor, constant: 56),
            sidebar.topAnchor.constraint(equalTo: brand.bottomAnchor, constant: 23),
            sidebar.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 11),
            sidebar.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -11),
            sidebar.heightAnchor.constraint(equalToConstant: CGFloat(pages.count) * 41),
            footer.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 23),
            footer.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -23)
        ])
        return view
    }

    func numberOfRows(in tableView: NSTableView) -> Int { pages.count }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        PaneRow()
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let pane = pages[row]
        let cell = PaneCell()
        let symbol = Form.symbol(pane.symbol, color: pane.tint, size: 19)
        let name = Form.label(pane.rawValue, size: 15)
        cell.tint = pane.tint
        cell.imageView = symbol
        cell.textField = name
        cell.setAccessibilityLabel(pane.rawValue)
        for sub in [symbol, name] {
            cell.addSubview(sub)
            sub.translatesAutoresizingMaskIntoConstraints = false
            sub.centerYAnchor.constraint(equalTo: cell.centerYAnchor).isActive = true
        }
        symbol.centerXAnchor.constraint(equalTo: cell.leadingAnchor, constant: 26).isActive = true
        name.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 50).isActive = true
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        let index = sidebar.selectedRow
        guard pages.indices.contains(index), selected != pages[index] else { return }
        window?.makeFirstResponder(sidebar)
        selected = pages[index]
        render()
    }

    private func render(animate: Bool = true) {
        refreshSection = nil
        let document = TopAlignedView()
        let compact = selected == .voice || (selected == .models && models.extendedForm)
        let body = Form.stack([], vertical: true, spacing: compact ? 11 : 16)
        body.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(body)
        let hero = SettingsEmblem()
        hero.pane = selected
        let glyph = Form.symbol(selected.symbol, color: .white, size: compact ? 31 : 42)
        hero.addSubview(glyph)
        glyph.translatesAutoresizingMaskIntoConstraints = false
        glyph.centerXAnchor.constraint(equalTo: hero.centerXAnchor).isActive = true
        glyph.centerYAnchor.constraint(equalTo: hero.centerYAnchor).isActive = true
        hero.heightAnchor.constraint(equalToConstant: compact ? 74 : 112).isActive = true
        let heading = Form.label(selected.rawValue, size: compact ? 22 : 27, weight: .bold)
        let subtitle = Form.label(selected.subtitle, size: 15, color: .secondaryLabelColor)
        heading.alignment = .center
        subtitle.alignment = .center
        let header = Form.stack([hero, heading, subtitle], vertical: true, spacing: 3)
        for item in [hero, heading, subtitle] { item.widthAnchor.constraint(equalTo: header.widthAnchor).isActive = true }
        let sections: [NSView]
        switch selected {
        case .models: sections = models.sections()
        case .general: sections = general()
        case .privacy: sections = privacy()
        case .voice: sections = voice()
        case .developer: sections = developer()
        }
        for item in [header] + sections {
            body.addArrangedSubview(item)
            item.widthAnchor.constraint(equalTo: body.widthAnchor).isActive = true
        }
        body.setCustomSpacing(compact ? 14 : 23, after: header)
        document.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = document
        let ideal = body.widthAnchor.constraint(equalTo: document.widthAnchor, constant: -68)
        ideal.priority = .defaultHigh
        NSLayoutConstraint.activate([
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            document.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            body.topAnchor.constraint(equalTo: document.topAnchor, constant: compact ? 17 : 30),
            body.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: compact ? -13 : -29),
            body.widthAnchor.constraint(lessThanOrEqualToConstant: 670),
            body.widthAnchor.constraint(lessThanOrEqualTo: document.widthAnchor, constant: -48),
            body.centerXAnchor.constraint(equalTo: document.centerXAnchor), ideal
        ])
        document.layoutSubtreeIfNeeded()
        document.scroll(.zero)
        if animate, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            body.alphaValue = 0.18
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.2
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                body.animator().alphaValue = 1
            }
        }
    }

    private func general() -> [NSView] {
        let start = SettingsSwitch("Listen at launch", on: session.listenAtLaunch) { [weak session] in session?.listenAtLaunch = $0 }
        let listen = SettingsSwitch("Listen now", on: session.voiceEnabled) { [weak session] value in
            if value != session?.voiceEnabled { session?.toggleVoice() }
        }
        let modes = SessionMode.allCases
        let mode = SettingsPicker("Desktop access", options: modes.map(\.rawValue), selected: modes.firstIndex(of: session.mode) ?? 0) { [weak self] index in
            self?.session.mode = modes[index]
            self?.render(animate: false)
        }
        let example = SettingsButton("Try 5 × 3 in Calculator") { [weak self] in
            self?.window?.close()
            self?.session.receive("Can you calculate what is five times three?")
        }
        refreshSection = { [weak session] in
            guard let session else { return }
            listen.state = session.voiceEnabled ? .on : .off
            example.isEnabled = !session.phase.isWorking
        }
        return [
            Form.group(Form.row("Listen now", listen), Form.row("Listen when SkyFloe launches", start), Form.row("Desktop access", mode)),
            Form.caption(session.mode == .guide ? "Guide answers questions and points to controls." :
                "Control can click, type and send on request. Say “stop” or shake the mouse quickly to interrupt."),
            Form.group(Form.row("Toggle listening", Form.label("⇧⌘ Space", weight: .medium)),
                       Form.row("Stop and pause", Form.label("⇧⌘ Esc", weight: .medium))),
        ] + (session.mode == .control ? [Form.row("", example)] : [])
    }

    private func voice() -> [NSView] {
        let input = session.voice
        input.refreshInputs()
        let choices = SpeechModel.allCases
        let speech = SettingsPicker("Transcription", options: choices.map {
            $0.installed ? $0.rawValue : "\($0.rawValue) · Download \($0.size / 1_000_000) MB"
        }, selected: choices.firstIndex(of: input.speechModel) ?? 0) { [weak self] index in
            input.selectSpeech(choices[index])
            self?.render(animate: false)
        }
        let download = input.speechDownload
        let selectedSpeech = input.speechModel
        let devices = input.inputs
        var names = ["System default"] + devices.map(\.name)
        var ids = [""] + devices.map(\.id)
        if !ids.contains(input.deviceID) { ids.append(input.deviceID); names.append("Disconnected") }
        let device = SettingsPicker("Microphone", options: names, selected: ids.firstIndex(of: input.deviceID) ?? 0) { [weak self] index in
            input.deviceID = ids[index]
            self?.render(animate: false)
        }
        device.widthAnchor.constraint(lessThanOrEqualToConstant: 315).isActive = true
        let level = NSLevelIndicator()
        level.levelIndicatorStyle = .continuousCapacity
        level.minValue = 0
        level.maxValue = 1
        level.fillColor = .systemGreen
        level.widthAnchor.constraint(equalToConstant: 160).isActive = true
        level.setAccessibilityLabel("Microphone input level")
        var channel: NSView?
        if let mic = input.input, mic.channels > 1 {
            let picker = SettingsPicker("Channel", options: (1...mic.channels).map(String.init), selected: input.channel - 1) { index in
                input.selectChannel(index + 1)
            }
            channel = Form.row("Channel", picker)
        }
        let pickup = SettingsPicker("Voice pickup", options: VoicePickup.allCases.map(\.rawValue),
                                    selected: VoicePickup.allCases.firstIndex(of: input.pickup) ?? 0) { index in
            input.pickup = VoicePickup.allCases[index]
        }
        let languages = ["en-US", "en-GB", "system"]
        let language = SettingsPicker("Speech language", options: ["English (US)", "English (UK)", "System language"],
                                      selected: languages.firstIndex(of: input.localeID) ?? 2) { input.localeID = languages[$0] }
        let captions = SettingsSwitch("Live captions", on: input.showCaptions) { input.showCaptions = $0 }
        let info = Form.caption("")
        let mic = Form.row("Microphone", device)
        let meter = Form.row("Input level", level)
        let id = input.input?.id
        refreshSection = { [weak self] in
            if devices != input.inputs || id != input.input?.id || download != input.speechDownload || selectedSpeech != input.speechModel { self?.render(animate: false); return }
            level.doubleValue = input.volume
            info.stringValue = input.speechDownload ?? input.diagnostic ?? (input.active ? "\(input.input?.name ?? "Microphone") · \(input.backend)" : "Listening is paused.")
        }
        let englishOnly = selectedSpeech == .base || selectedSpeech == .small
        if englishOnly { language.selectItem(at: 0); language.isEnabled = false }
        let header = Form.row("Transcription", speech)
        return [channel.map { Form.group(header, mic, $0, meter) } ?? Form.group(header, mic, meter), info,
                Form.group(Form.row("Voice pickup", pickup), Form.row("Speech language", language), Form.row("Live captions", captions)),
                Form.caption("Small balances speed and accuracy. Base uses the least memory. Turbo supports more languages. Speech stays on this Mac.")]
    }

    private func privacy() -> [NSView] {
        session.refreshPermissions()
        let screen = session.screenAllowed, ax = session.controlAllowed, audio = session.voicePermissions
        func access(_ name: String, allowed: Bool, action: @escaping () -> Void) -> NSView {
            let control: NSView = allowed ? Form.label("Allowed", weight: .medium, color: .systemGreen) : SettingsButton("Allow", handler: action)
            control.setAccessibilityLabel((allowed ? "Allowed " : "Allow ") + name)
            return Form.row(name, control)
        }
        refreshSection = { [weak self] in
            guard let self else { return }
            if screen != session.screenAllowed || ax != session.controlAllowed || audio != session.voicePermissions { render(animate: false) }
        }
        let current = session.profile
        let voiceAccess: NSView
        if session.voice.speechModel != .apple {
            voiceAccess = access("Microphone", allowed: audio) { [weak session] in session?.openPrivacy("Privacy_Microphone") }
        } else if audio {
            voiceAccess = Form.row("Microphone and Speech Recognition", Form.label("Allowed", color: .systemGreen))
        } else {
            voiceAccess = Form.row("Voice access", SettingsButton("Microphone") { [weak session] in session?.openPrivacy("Privacy_Microphone") },
                                   SettingsButton("Speech Recognition") { [weak session] in session?.openPrivacy("Privacy_SpeechRecognition") })
        }
        return [
            Form.group(access("Screen Recording", allowed: screen, action: session.requestScreen),
                       access("Accessibility", allowed: ax, action: session.requestControl),
                       voiceAccess),
            Form.caption("Grant access in System Settings, then return here. macOS may ask you to reopen SkyFloe."),
            Form.group(Form.row("Active provider", Form.label(current.provider.title, weight: .medium)),
                       Form.row("Screen images", Form.label(current.provider.localPort != nil ? "Local" : (current.sendImages ? "Shared with provider" : "Blocked")))),
            Form.caption(current.isLocal ? "Model requests go to a server on this Mac. Only use servers you trust." :
                "Model requests can send speech transcripts, app names and visible control labels to the provider. Manage screen sharing in Models.")
        ]
    }

    private func developer() -> [NSView] {
        let debug = SettingsSwitch("Debug mode", on: session.debug.enabled) { [weak session] in session?.setDebugging($0) }
        let log = SettingsButton("Show Log") { [weak session] in session?.showDebugLog() }
        let clear = SettingsButton("Clear Log") { [weak session] in session?.debug.clear() }
        refreshSection = { [weak session] in
            debug.state = session?.debug.enabled == true ? .on : .off
            clear.isEnabled = session?.debug.entries.isEmpty == false
            log.isEnabled = session?.debug.enabled == true
        }
        return [Form.group(Form.row("Debug mode", debug), Form.row("Session log", clear, log)),
                Form.caption("The last 100 entries stay in memory and can include dictated text, visible labels and model replies. Images are omitted. Turning off debug mode clears the log."),
                Form.group(Form.row("Provider", Form.label(session.profile.provider.title)),
                           Form.row("Model", Form.label(session.profile.displayModel)))]
    }
}

private final class TopAlignedView: NSView {
    override var isFlipped: Bool { true }
}

private final class SidebarTint: NSView {
    override func draw(_ dirtyRect: NSRect) {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency else { return }
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let tint = NSColor(srgbRed: 0.17, green: 0.28, blue: 0.82, alpha: dark ? 0.22 : 0.065)
        NSGradient(starting: tint, ending: tint.withAlphaComponent(dark ? 0.1 : 0.025))?.draw(in: bounds, angle: 65)
    }
}

private final class PaneRow: NSTableRowView {
    override func drawSelection(in dirtyRect: NSRect) {
        NSColor(srgbRed: 0.02, green: 0.39, blue: 0.94, alpha: 1).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 11, yRadius: 11).fill()
    }
}

private final class PaneCell: NSTableCellView {
    var tint = NSColor.controlAccentColor
    override var backgroundStyle: NSView.BackgroundStyle {
        didSet {
            let selected = backgroundStyle == .emphasized
            imageView?.contentTintColor = selected ? .white : tint
            textField?.textColor = selected ? .white : .labelColor
            textField?.font = .systemFont(ofSize: 15, weight: selected ? .semibold : .regular)
        }
    }
}
