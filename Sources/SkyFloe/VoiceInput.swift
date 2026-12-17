import Foundation
import Observation

@MainActor
@Observable
final class VoiceInput {
    private(set) var enabled = false
    private(set) var active = false
    private(set) var volume = 0.0
    private(set) var transcript = ""
    private(set) var caption = ""
    private(set) var hearing = false
    private(set) var diagnostic: String? {
        didSet { if let diagnostic, oldValue != diagnostic { onDiagnostic?(diagnostic) } }
    }
    private(set) var backend = ""
    private(set) var inputs = [Microphone]()
    private(set) var input: Microphone?
    private(set) var channel = 1

    private(set) var speechModel = SpeechModel.preferred
    private(set) var speechDownload: String?
    @ObservationIgnored private var speechTask: Task<Void, Never>?

    func selectSpeech(_ model: SpeechModel) {
        speechTask?.cancel()
        speechDownload = nil
        if !model.installed {
            speechDownload = "Downloading \(model.rawValue) · \(model.size / 1_000_000) MB"
            speechTask = Task { [weak self] in
                do {
                    try await model.download()
                    try Task.checkCancellation()
                    self?.activateSpeech(model)
                } catch {
                    if !Task.isCancelled { self?.speechDownload = error.localizedDescription }
                }
            }
        } else { activateSpeech(model) }
    }

    private func activateSpeech(_ model: SpeechModel) {
        speechDownload = nil
        speechModel = model
        defaults.set(model.rawValue, forKey: "speechModel")
        if enabled { beginTurn() }
    }

    var pickup: VoicePickup {
        didSet {
            defaults.set(pickup.rawValue, forKey: "voicePickup")
            if enabled, oldValue != pickup { beginTurn() }
        }
    }

    var showCaptions: Bool {
        didSet {
            defaults.set(showCaptions, forKey: "liveCaptions")
            if !showCaptions { clearCaption() }
            else { caption = transcript }
        }
    }

    var localeID: String {
        didSet {
            defaults.set(localeID, forKey: "speechLocale")
            if enabled { beginTurn() }
        }
    }

    var deviceID: String {
        didSet {
            defaults.set(deviceID, forKey: "voiceDevice")
            refreshInputs()
            if enabled { beginTurn() }
        }
    }

    @ObservationIgnored var onDiagnostic: ((String) -> Void)?
    @ObservationIgnored var onPrefix: ((String) -> Void)?
    @ObservationIgnored private var startedClauses = [String]()
    @ObservationIgnored var onUtterance: ((String) -> Void)?
    @ObservationIgnored var onError: ((String) -> Void)?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let recognizer: any SpeechInput
    @ObservationIgnored private let microphones: () -> [Microphone]
    @ObservationIgnored private var startTask: Task<Void, Never>?
    @ObservationIgnored private var silence: Task<Void, Never>?
    @ObservationIgnored private var clearTask: Task<Void, Never>?
    @ObservationIgnored private var watchdog: Task<Void, Never>?
    @ObservationIgnored private var turn: UUID?
    @ObservationIgnored private var failures = 0
    @ObservationIgnored private var lastBuffer = ContinuousClock.now
    @ObservationIgnored private var lastSignal = ContinuousClock.now
    @ObservationIgnored private var lastVoice: ContinuousClock.Instant?
    @ObservationIgnored private var firstVoice: ContinuousClock.Instant?

    init(recognizer: (any SpeechInput)? = nil, defaults: UserDefaults = .standard,
         microphones: @escaping () -> [Microphone] = Microphone.available) {
        self.defaults = defaults
        self.recognizer = recognizer ?? Dictation()
        self.microphones = microphones
        pickup = VoicePickup(rawValue: defaults.string(forKey: "voicePickup") ?? "") ?? .nearby
        showCaptions = defaults.object(forKey: "liveCaptions") as? Bool ?? true
        localeID = defaults.string(forKey: "speechLocale") ?? "en-US"
        deviceID = defaults.string(forKey: "voiceDevice") ?? ""
    }

    func refreshInputs() {
        let devices = microphones()
        if inputs != devices { inputs = devices }
        let selected = deviceID.isEmpty
            ? devices.first { $0.device == Microphone.systemDefault }
            : devices.first { $0.id == deviceID }
        input = selected
        if let selected {
            let saved = defaults.integer(forKey: "voiceChannel.\(selected.id)")
            channel = (1...selected.channels).contains(saved) ? saved : selected.defaultChannel
        }
    }

    func selectChannel(_ number: Int) {
        guard let input, (1...input.channels).contains(number), number != channel else { return }
        channel = number
        defaults.set(number, forKey: "voiceChannel.\(input.id)")
        if enabled { beginTurn() }
    }

    func start() {
        guard !enabled else { return }
        failures = 0
        enabled = true
        beginTurn()
    }

    func stop() {
        enabled = false
        endTurn()
        clearCaption()
    }

    func clearCaption() {
        clearTask?.cancel()
        caption = ""
    }

    private func endTurn() {
        startTask?.cancel()
        silence?.cancel()
        watchdog?.cancel()
        turn = nil
        active = false
        hearing = false
        firstVoice = nil
        lastVoice = nil
        diagnostic = nil
        volume = 0
        transcript = ""
        startedClauses.removeAll()
        backend = ""
        recognizer.stop()
    }

    private func beginTurn(delay: Int = 0) {
        endTurn()
        let id = UUID()
        turn = id
        startTask = Task { [self] in
            do {
                if delay > 0 { try await Task.sleep(for: .milliseconds(delay)) }
                try Task.checkCancellation()
                refreshInputs()
                guard let input else {
                    throw SkyFloeError.voiceUnavailable("Microphone disconnected. Choose an input in Settings.")
                }
                let name = try await recognizer.start(
                    locale: localeID == "system" ? .current : Locale(identifier: localeID),
                    microphone: input, channel: channel, pickup: pickup
                ) { [weak self] partial in
                    self?.receive(partial, id: id)
                } level: { [weak self] rms, passedGate in
                    self?.updateMeter(rms, passedGate: passedGate, id: id)
                } finish: { [weak self] error in
                    self?.finished(error, id: id)
                }
                guard turn == id else { return }
                backend = name
                onDiagnostic?("\(input.name) · channel \(channel) · \(pickup.rawValue) · \(name)")
                lastBuffer = .now
                lastSignal = .now
                watchdog = Task { [weak self] in
                    while !Task.isCancelled {
                        do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
                        guard let self, self.turn == id else { return }
                        self.checkAudio(id: id)
                    }
                }
            } catch {
                guard !Task.isCancelled, turn == id else { return }
                fail(error.localizedDescription)
            }
        }
    }

    private func updateMeter(_ rms: Float, passedGate: Bool, id: UUID) {
        guard turn == id else { return }
        let now = ContinuousClock.now
        lastBuffer = now
        if !active { active = true }
        let amplitude = max(Double(rms), 0.0000001)
        if amplitude > 0.00001 {
            if lastSignal.duration(to: now) > .seconds(6) { diagnostic = nil }
            lastSignal = now
        }
        let level = min(1, max(0, (20 * log10(amplitude) + 60) / 46))
        if abs(level - volume) > 0.012 || (level == 0 && volume != 0) { volume = level }
        if passedGate, amplitude >= Double(pickup.threshold) * 0.63 {
            if firstVoice == nil { firstVoice = now }
            lastVoice = now
            if !hearing { hearing = true }
        } else if let lastVoice, lastVoice.duration(to: now) > .milliseconds(800), transcript.isEmpty, hearing {
            hearing = false
        }
    }

    private func checkAudio(id: UUID) {
        let now = ContinuousClock.now
        if lastBuffer.duration(to: now) > .seconds(2) {
            finished(SkyFloeError.voiceUnavailable("No audio buffers. Check the microphone in Settings."), id: id)
        } else if lastSignal.duration(to: now) > .seconds(6) {
            diagnostic = "No signal · Check \(input?.name ?? "microphone"), channel \(channel)"
        } else if let firstVoice, firstVoice.duration(to: now) > .seconds(4), transcript.isEmpty {
            diagnostic = "I hear audio but can’t make out words. Check the mic and language."
            self.firstVoice = nil
        } else if let lastVoice, lastVoice.duration(to: now) > .seconds(7) {
            diagnostic = nil
        }
    }

    private func finished(_ error: Error?, id: UUID) {
        guard turn == id else { return }
        if !transcript.isEmpty, error == nil {
            commit(id, finished: true)
            return
        }
        let idle = error == nil || (error as NSError?)?.code == 1110
        failures = idle ? 0 : failures + 1
        if failures >= 3 {
            fail(error?.localizedDescription ?? "Speech stopped. Tap the mic to reconnect.")
        } else {
            if !transcript.isEmpty { clearCaption() }
            beginTurn(delay: idle ? 100 : 450)
        }
    }

    private func fail(_ message: String) {
        stop()
        onError?(message)
    }

    private func receive(_ value: String, id: UUID) {
        guard enabled, turn == id else { return }
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text != transcript else { return }
        failures = 0
        diagnostic = nil
        hearing = true
        let command = SpokenIntent.clean(text)
        let punctuationOnly = !transcript.isEmpty && SpokenIntent.clean(transcript) == command
        transcript = text
        clearTask?.cancel()
        if showCaptions { caption = text }
        // Keep the original deadline when finalization only changes punctuation.
        // The text delivered at that deadline is always the latest revision.
        guard !punctuationOnly else { return }
        silence?.cancel()
        if ["stop listening", "skyfloe stop", "cancel"].contains(command) {
            commit(id)
            return
        }
        if let onPrefix {
            let clauses = SpokenIntent.clauses(text)
            if clauses.count > 1, clauses.map(SpokenIntent.clean).starts(with: startedClauses) {
                for clause in clauses.dropLast().dropFirst(startedClauses.count) {
                    startedClauses.append(SpokenIntent.clean(clause))
                    onPrefix(clause)
                }
            }
        }
        let normalDelay = SpokenIntent.silenceMilliseconds(after: command)
        // Whisper already includes microphone lookahead and a decode interval.
        let delay = backend.hasPrefix("Whisper") && normalDelay < 1000 ? min(340, normalDelay) : normalDelay
        silence = Task {
            do {
                try await Task.sleep(for: .milliseconds(delay))
                // Wait for ongoing speech when recognition lags behind the mic.
                // Bound this extension so room noise cannot stall a command.
                let limit = ContinuousClock.now.advanced(by: .milliseconds(1100))
                while let lastVoice, lastVoice.duration(to: .now) < .milliseconds(380),
                      ContinuousClock.now < limit, command != "stop" {
                    try await Task.sleep(for: .milliseconds(65))
                }
            } catch { return }
            guard !Task.isCancelled, turn == id else { return }
            if command != "stop" { await recognizer.flush() }
            guard !Task.isCancelled, turn == id else { return }
            commit(id)
        }
    }

    private func commit(_ id: UUID, finished: Bool = false) {
        guard turn == id, enabled, !transcript.isEmpty else { return }
        let text = transcript
        transcript = ""
        hearing = false
        firstVoice = nil
        lastVoice = nil
        silence?.cancel()
        let continuous = !finished && recognizer.commit()
        clearTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(4)) } catch { return }
            self?.caption = ""
        }
        let started = startedClauses
        startedClauses.removeAll()
        if started.isEmpty || ["stop", "cancel", "stop listening", "skyfloe stop"].contains(SpokenIntent.clean(text)) {
            onUtterance?(text)
        } else {
            let clauses = SpokenIntent.clauses(text)
            if clauses.map(SpokenIntent.clean).starts(with: started) {
                for remaining in clauses.dropFirst(started.count) { onUtterance?(remaining) }
            } else {
                onDiagnostic?("Speech changed after the first step. Stopping to avoid repeating an action.")
                onUtterance?("cancel")
            }
        }
        if !continuous, enabled, turn == id { beginTurn() }
    }
}
