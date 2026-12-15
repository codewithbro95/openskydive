import AVFoundation
import Foundation
import Observation
import Speech

/// One on-device recognition task per utterance. A fresh task prevents speech
/// from the previous turn from becoming part of the next command.
@MainActor
@Observable
final class VoiceInput {
    private(set) var enabled = false
    private(set) var active = false
    private(set) var volume = 0.0
    private(set) var transcript = ""
    var localeID = UserDefaults.standard.string(forKey: "speechLocale") ?? "en-US" {
        didSet {
            UserDefaults.standard.set(localeID, forKey: "speechLocale")
            if enabled { beginTurn() }
        }
    }

    @ObservationIgnored var onUtterance: ((String) -> Void)?
    @ObservationIgnored var onError: ((String) -> Void)?
    @ObservationIgnored private let recognizer = Dictation()
    @ObservationIgnored private var startTask: Task<Void, Never>?
    @ObservationIgnored private var silence: Task<Void, Never>?
    @ObservationIgnored private var turn: UUID?
    @ObservationIgnored private var failures = 0

    func start() {
        guard !enabled else { return }
        failures = 0
        enabled = true
        beginTurn()
    }

    func stop() {
        enabled = false
        endTurn()
    }

    private func endTurn() {
        startTask?.cancel()
        silence?.cancel()
        turn = nil
        active = false
        volume = 0
        transcript = ""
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
                try await recognizer.start(locale: localeID == "system" ? .current : Locale(identifier: localeID)) { [weak self] partial in
                    self?.receive(partial, id: id)
                } level: { [weak self] volume in
                    guard let self, self.turn == id else { return }
                    self.volume = volume
                } finish: { [weak self] error in
                    guard let self, self.turn == id else { return }
                    if !self.transcript.isEmpty, error == nil {
                        self.commit(id)
                    } else {
                        // Apple's recognizer ends idle sessions periodically.
                        let idle = error == nil || (error as NSError?)?.code == 1110
                        self.failures = idle ? 0 : self.failures + 1
                        if self.failures < 3 {
                            self.beginTurn(delay: idle ? 100 : 600)
                        } else {
                            self.fail("I lost the microphone. Tap the mic to reconnect.")
                        }
                    }
                }
                guard turn == id else { return }
                active = true
            } catch {
                guard !Task.isCancelled, turn == id else { return }
                fail(error.localizedDescription)
            }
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
        transcript = text
        silence?.cancel()
        let command = SpokenIntent.clean(text)
        if ["stop listening", "skydive stop", "cancel"].contains(command) {
            commit(id)
            return
        }
        let delay = SpokenIntent.silenceMilliseconds(after: command)
        silence = Task {
            do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
            commit(id)
        }
    }

    private func commit(_ id: UUID) {
        guard turn == id, enabled, !transcript.isEmpty else { return }
        let text = transcript
        endTurn()
        onUtterance?(text)
        if enabled { beginTurn(delay: 60) }
    }
}
