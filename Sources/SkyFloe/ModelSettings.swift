import AppKit

/// Editing and testing a draft never routes voice input through that draft.
@MainActor
final class ModelSettings: NSObject, NSComboBoxDelegate {
    let session: Session
    var onChange: (() -> Void)?
    private var draft: ModelProfile
    private var key = ""
    private var names = [String]()
    private var catalog = [CodexModel]()
    private weak var effortPicker: SettingsPicker?
    private var efforts: [String] = []
    private var probe: Task<Void, Never>?
    private var statusText = ""
    private var statusColor = NSColor.secondaryLabelColor
    private var lastDownload: String?

    private weak var keyField: NSSecureTextField?
    private weak var modelField: NSComboBox?
    private weak var share: SettingsSwitch?
    private weak var testButton: NSButton?
    private weak var saveRowView: NSView?
    private weak var saveButton: NSButton?
    private weak var downloadButton: NSButton?
    private weak var dot: NSImageView?
    private weak var statusLabel: NSTextField?

    init(session: Session) {
        self.session = session
        self.draft = session.profile
    }

    var extendedForm: Bool { draft.provider.acceptsKey || draft.provider == .codex }
    private var dirty: Bool { draft != session.profile || !key.isEmpty }

    func reset() { load(session.profile) }

    private func load(_ selection: ModelProfile) {
        cancelProbe()
        catalog = selection.provider == .codex ? CodexCLI.cachedModels() : []
        names = catalog.map(\.name)
        key = ""
        keyField?.stringValue = ""
        draft = selection
        statusText = ""
        lastDownload = nil
    }

    private func cancelProbe() {
        probe?.cancel()
        probe = nil
    }

    private func message(_ text: String, _ color: NSColor = .secondaryLabelColor) {
        statusText = text
        statusColor = color
        refresh()
    }

    private func edited() {
        cancelProbe()
        message("")
    }

    func refresh() {
        let local = draft.provider == .ollama
        let runtime = session.runtime
        var text = statusText
        var color = statusColor
        if session.isDownloading && local && !dirty {
            text = session.download ?? "Downloading…"
            color = .systemBlue
        } else if let download = session.download, !dirty, local {
            text = download
            color = .systemOrange
        } else if text.isEmpty {
            color = .secondaryLabelColor
            if dirty {
                text = "Active · " + session.profile.provider.title
            } else if local && runtime == .ready {
                text = "Connected"
                color = .systemGreen
            } else if local && runtime == .missing {
                text = "Model not installed"
                color = .systemOrange
            } else if local && runtime == .offline {
                text = "Ollama is offline"
                color = .systemOrange
            } else {
                text = "Active · " + draft.provider.title
            }
        }
        statusLabel?.stringValue = text
        statusLabel?.toolTip = text
        dot?.contentTintColor = color
        saveRowView?.isHidden = !dirty
        saveButton?.isEnabled = !session.isDownloading
        testButton?.title = probe == nil ? "Test Connection" : "Cancel"
        downloadButton?.title = session.isDownloading ? "Cancel Download" : "Download Model"
        downloadButton?.isEnabled = !dirty && (runtime != .ready || session.isDownloading)
        if lastDownload != nil && session.download == nil && local { checkLocal() }
        lastDownload = session.download
    }

    func checkLocal() {
        guard draft.provider.localPort != nil || (draft.provider == .codex && draft.executable.isEmpty),
              probe == nil, !dirty else { return }
        discover(quiet: true)
    }

    private func discover(quiet: Bool = false) {
        cancelProbe()
        let current = draft
        let client = ModelClient(profile: current, key: key.isEmpty ? nil : key)
        probe = Task { [weak self] in
            guard let self else { return }
            message("Looking for models…", .systemBlue)
            do {
                let found: [String]
                if current.provider == .codex {
                    let available = try await CodexCLI.catalog(current.executable)
                    guard !Task.isCancelled, draft == current else { return }
                    if !available.isEmpty { catalog = available }
                    found = catalog.map(\.name)
                    updateEffort()
                } else {
                    found = try await client.models()
                }
                guard !Task.isCancelled, draft == current else { return }
                names = found
                modelField?.removeAllItems()
                modelField?.addItems(withObjectValues: names)
                modelField?.stringValue = current.model
                if !dirty && current.provider == .ollama {
                    let tag = current.model.contains(":") ? current.model : current.model + ":latest"
                    session.runtime = found.contains(tag) ? .ready : .missing
                }
                if names.isEmpty {
                    message("No models found. Enter a model ID or load a model.")
                } else if quiet {
                    message("")
                } else {
                    message("\(names.count) available · Choose a model", .systemGreen)
                }
            } catch {
                guard !Task.isCancelled else { return }
                if !dirty && current.provider == .ollama { session.runtime = .offline }
                if current.provider == .codex && !catalog.isEmpty {
                    message("Using cached Codex models")
                } else {
                    message(quiet && current.provider != .codex ? "Local server unavailable" : error.localizedDescription, .systemOrange)
                }
            }
            probe = nil
            refresh()
        }
    }

    private func test() {
        if probe != nil { cancelProbe(); message(""); return }
        let current = draft
        let client = ModelClient(profile: current, key: key.isEmpty ? nil : key)
        probe = Task { [weak self] in
            guard let self else { return }
            message("Testing \(current.provider.title)…", .systemBlue)
            let start = ContinuousClock.now
            do {
                try await client.testConnection()
                guard !Task.isCancelled, current == draft else { return }
                let duration = start.duration(to: .now).components
                let seconds = Double(duration.seconds) + Double(duration.attoseconds) / 1e18
                message(String(format: "Connected · %.2f s", seconds), .systemGreen)
                if !dirty && current.provider == .ollama { session.runtime = .ready }
            } catch {
                guard !Task.isCancelled else { return }
                message(error.localizedDescription, .systemOrange)
            }
            probe = nil
            refresh()
        }
    }

    private func save() {
        do {
            try draft.validate()
            if draft.provider.acceptsKey {
                let client = ModelClient(profile: draft, key: key.isEmpty ? nil : key)
                _ = try client.request("models")
                if !key.isEmpty, let account = draft.keyAccount { try ProviderKeys.write(key, account: account) }
            }
            try session.apply(draft)
            reset()
            onChange?()
            checkLocal()
        } catch { message(error.localizedDescription, .systemOrange) }
    }

    private func clearKey() {
        do {
            guard let account = draft.keyAccount else { throw SkyFloeError.runtime("Enter the server address first.") }
            try ProviderKeys.write("", account: account)
            key = ""
            keyField?.stringValue = ""
            cancelProbe()
            message("Key removed from Keychain")
        } catch { message(error.localizedDescription, .systemOrange) }
    }

    func controlTextDidChange(_ obj: Notification) {
        guard let field = obj.object as? NSTextField else { return }
        let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        switch field.identifier?.rawValue {
        case "port": draft.port = text
        case "endpoint":
            if draft.endpoint != text {
                key = ""
                keyField?.stringValue = ""
                draft.sendImages = false
                share?.state = .off
                draft.endpoint = text
            }
        case "executable": draft.executable = text
        case "key": key = text
        default:
            if draft.model != text {
                draft.model = text
                draft.effort = nil
                updateEffort()
            }
        }
        if field.identifier?.rawValue != "model" && !names.isEmpty {
            names = []
            modelField?.removeAllItems()
            modelField?.stringValue = draft.model
        }
        edited()
    }

    func comboBoxSelectionDidChange(_ notification: Notification) {
        guard let combo = notification.object as? NSComboBox, let value = combo.objectValueOfSelectedItem as? String else { return }
        draft.model = value
        draft.effort = nil
        updateEffort()
        edited()
    }

    private func updateEffort() {
        guard draft.provider == .codex, let picker = effortPicker else { return }
        let selected = draft.model.isEmpty ? catalog.first(where: \.isDefault) ?? catalog.first : catalog.first { $0.name == draft.model }
        efforts = selected?.efforts ?? []
        if let saved = draft.effort, !efforts.contains(saved) { efforts.append(saved) }
        picker.removeAllItems()
        picker.addItems(withTitles: ["Model default"] + efforts.map(\.capitalized))
        picker.selectItem(at: draft.effort.flatMap { efforts.firstIndex(of: $0) }.map { $0 + 1 } ?? 0)
        picker.isEnabled = !efforts.isEmpty
    }

    private func field(_ name: String, _ id: String, _ value: String, _ placeholder: String, width: CGFloat = 306) -> NSTextField {
        let field = NSTextField()
        Form.field(field, title: name, value: value, placeholder: placeholder, width: width)
        field.identifier = .init(id)
        field.delegate = self
        return field
    }

    func sections() -> [NSView] {
        let providers = ModelProvider.allCases
        let current = draft.provider
        let provider = SettingsPicker("Provider", options: providers.map(\.title), selected: providers.firstIndex(of: current) ?? 0) { [weak self] index in
            guard let self, providers[index] != self.draft.provider else { return }
            load(session.preferences.profile(for: providers[index]))
            onChange?()
            if draft.provider.localPort != nil || (draft.provider == .codex && draft.executable.isEmpty) { discover(quiet: true) }
        }
        let model = NSComboBox()
        Form.field(model, title: "Model", value: draft.model,
                   placeholder: current == .codex ? "CLI default" : "Select or type a model ID", width: 265)
        model.identifier = .init("model")
        model.addItems(withObjectValues: names)
        model.delegate = self
        model.numberOfVisibleItems = 12
        model.completes = false
        modelField = model
        let reload = SettingsButton("") { [weak self] in self?.discover() }
        reload.image = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: "Load models")
        reload.imagePosition = .imageOnly
        reload.toolTip = "Load available models"
        reload.setAccessibilityLabel("Load models")
        let height: CGFloat = extendedForm ? 44 : 50
        let providerRow = Form.row("Provider", provider, height: height)
        let modelRow = Form.row("Model", model, reload, height: height)
        var rows: [NSView] = [providerRow]
        if current == .compatible {
            let url = field("API base URL", "endpoint", draft.endpoint, "https://gpu.example.com/v1", width: 340)
            rows.append(Form.row("API base URL", url, height: height))
        }
        if current.acceptsKey {
            let secret = NSSecureTextField()
            Form.field(secret, title: "API key", value: key, placeholder: current.needsKey ? "Use saved key or paste a new one" : "Optional · Saved in Keychain", width: 263)
            secret.identifier = .init("key")
            secret.delegate = self
            keyField = secret
            let remove = SettingsButton("") { [weak self] in self?.clearKey() }
            remove.image = NSImage(systemSymbolName: "trash", accessibilityDescription: "Remove stored API key")
            remove.imagePosition = .imageOnly
            remove.setAccessibilityLabel("Remove stored API key")
            remove.toolTip = "Remove this provider’s key from Keychain"
            rows.append(Form.row("API key", secret, remove, height: height))
        }
        rows.append(modelRow)
        if let port = current.localPort {
            rows.append(Form.row("Port", field("Port", "port", draft.port, port, width: 156), height: height))
        }
        if current == .codex {
            let effort = SettingsPicker("Reasoning effort", options: ["Model default"], selected: 0) { [weak self] index in
                guard let self else { return }
                draft.effort = index > 0 && efforts.indices.contains(index - 1) ? efforts[index - 1] : nil
                edited()
            }
            effort.toolTip = "Lower effort can reduce token usage and latency."
            effortPicker = effort
            updateEffort()
            rows.append(Form.row("Reasoning effort", effort, height: height))
            let placeholder = (try? CodexCLI.binary("").path) ?? "Full path to codex"
            rows.append(Form.row("Codex executable", field("Codex executable", "executable", draft.executable, placeholder), height: height))
        }
        if current.acceptsKey {
            let structured = SettingsSwitch("Structured outputs", on: draft.useSchema) { [weak self] in
                self?.draft.useSchema = $0
                self?.edited()
            }
            structured.toolTip = "Turn off if the server doesn't support JSON Schema. SkyFloe still validates each action."
            rows.append(Form.row("Structured outputs", structured, height: height))
        }
        if current.localPort == nil {
            let images = SettingsSwitch("Share screen images", on: draft.sendImages) { [weak self] in
                self?.draft.sendImages = $0
                self?.edited()
            }
            share = images
            rows.append(Form.row("Share screen images", images, height: height))
        }

        let icon = Form.symbol("circle.fill", color: .secondaryLabelColor, size: 12)
        let label = Form.caption("")
        label.textColor = .labelColor
        label.font = .systemFont(ofSize: 14, weight: .medium)
        let test = SettingsButton("Test Connection") { [weak self] in self?.test() }
        test.toolTip = "Send a short text-only test. Provider charges may apply."
        let connection = Form.rowWithViews([icon, label, Form.space(), test])
        dot = icon
        statusLabel = label
        testButton = test
        let revert = SettingsButton("Revert") { [weak self] in
            self?.reset()
            self?.onChange?()
            self?.checkLocal()
        }
        let save = SettingsButton("Use Model", primary: true) { [weak self] in self?.save() }
        let saveRow = Form.row("", revert, save)
        saveRowView = saveRow
        saveButton = save
        let notice = Form.caption(privacyNote)
        notice.preferredMaxLayoutWidth = 490
        let foot = Form.stack([Form.symbol("shield", color: .systemBlue, size: 18), notice], spacing: 9)
        var sections: [NSView] = [Form.group(rows: rows)]
        if current == .ollama {
            let open = SettingsButton("Open Ollama") { [weak self] in self?.session.openOllama() }
            let download = SettingsButton("Download Model") { [weak self] in
                guard let self else { return }
                if session.isDownloading { session.cancelDownload() } else { session.downloadModel() }
                refresh()
            }
            download.toolTip = "Apply the model tag before downloading."
            downloadButton = download
            sections.append(Form.group(connection, Form.row("", open, download)))
        } else { sections.append(Form.group(connection)) }
        sections.append(foot)
        sections.append(saveRow)
        refresh()
        return sections
    }

    private var privacyNote: String {
        switch draft.provider {
        case .ollama: "Requests and screenshots stay on this Mac with local Ollama."
        case .lmStudio: "SkyFloe sends requests to LM Studio on this Mac. Start its local server and load a vision model for screen tasks."
        case .codex: "Install Codex and run “codex login” with ChatGPT. Codex receives transcripts and app context. Screen images are optional."
        default: "The provider receives transcripts and app context. Enable images for visual tasks. API keys stay in Keychain. Testing may incur charges."
        }
    }
}
