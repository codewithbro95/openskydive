import SwiftUI

struct SetupView: View {
    @Bindable var session: Session
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var voice = session.voice
        VStack(alignment: .leading, spacing: 19) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("SkyFloe Settings").font(.title2.weight(.semibold))
                    Text("Connect a local model and choose what the app can access.")
                        .font(.subheadline).foregroundStyle(FlightColors.quiet)
                }
                Spacer()
                Button("Done") { dismiss() }.flightProminent().keyboardShortcut(.defaultAction)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 15) {
                    GroupBox("Voice and control") {
                        VStack(alignment: .leading, spacing: 10) {
                            Toggle("Start listening when SkyFloe launches", isOn: $session.listenAtLaunch)
                            Toggle("Show live captions on the desktop", isOn: $voice.showCaptions)
                            MicrophoneSettings(voice: voice)
                            Picker("Speech language", selection: $voice.localeID) {
                                Text("English (US)").tag("en-US")
                                Text("English (UK)").tag("en-GB")
                                Text("System language").tag("system")
                            }
                            Picker("Desktop access", selection: $session.mode) {
                                ForEach(SessionMode.allCases) { mode in Text(mode.rawValue).tag(mode) }
                            }
                            .pickerStyle(.segmented)
                            HStack {
                                Text(session.mode == .control ? "Say “stop” to interrupt a task." : "Guide answers questions and points to controls.")
                                    .font(.caption).foregroundStyle(FlightColors.quiet)
                                Spacer()
                                if session.mode == .control {
                                    Button("Try 5 × 3 in Calculator") {
                                        dismiss()
                                        session.receive("Can you calculate what is five times three?")
                                    }
                                    .flightButton()
                                    .disabled(session.phase.isWorking)
                                }
                            }
                        }.padding(8)
                    }
                    GroupBox("Local model") {
                        VStack(alignment: .leading, spacing: 10) {
                            TextField("Model tag", text: $session.model, prompt: Text(Ollama.defaultModel))
                            TextField("Ollama port", text: $session.port, prompt: Text("11434"))
                            Text("Default model · Qwen3-VL 2B · 1.9 GB download")
                                .font(.caption).foregroundStyle(FlightColors.quiet)
                            if let download = session.download {
                                HStack(alignment: .top) {
                                    if session.isDownloading { ProgressView().controlSize(.small) }
                                    Text(download).font(.caption).textSelection(.enabled)
                                }
                            }
                            HStack {
                                Button("Open Ollama") { session.openOllama() }.flightButton()
                                Button("Check connection") { Task { await session.checkRuntime() } }.flightButton()
                                Spacer()
                                if session.isDownloading {
                                    Button("Cancel download") { session.cancelDownload() }.flightButton()
                                } else {
                                    Button("Download model") { session.downloadModel() }.flightProminent()
                                        .disabled(session.runtime == .ready || session.runtime == .offline)
                                }
                            }
                            Label(runtimeMessage, systemImage: session.runtime == .ready ? "checkmark.circle.fill" : "cpu")
                                .font(.caption).foregroundStyle(session.runtime == .ready ? FlightColors.aqua : FlightColors.quiet)
                        }
                        .padding(8)
                    }
                    GroupBox("macOS permissions") {
                        VStack(spacing: 10) {
                            permission("Screen Recording", icon: "display", help: "Share your screen during a session.",
                                       allowed: session.screenAllowed, request: session.requestScreen)
                            Divider()
                            permission("Accessibility", icon: "accessibility", help: "Click, type, and inspect accessible controls.",
                                       allowed: session.controlAllowed, request: session.requestControl)
                            Divider()
                            HStack {
                                Image(systemName: "mic").frame(width: 20)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("Microphone and Speech Recognition").font(.subheadline.weight(.medium))
                                    Text(session.voicePermissions ? "Allowed · Recognition stays on this Mac." : "Allow both permissions in Privacy & Security.")
                                        .font(.caption).foregroundStyle(FlightColors.quiet)
                                }
                                Spacer()
                                if !session.voicePermissions {
                                    Button("Microphone") { session.openPrivacy("Privacy_Microphone") }.flightButton()
                                    Button("Speech") { session.openPrivacy("Privacy_SpeechRecognition") }.flightButton()
                                }
                            }
                        }
                        .padding(8)
                    }
                    Text("After changing permissions, return here to refresh. macOS may ask you to reopen the app.")
                        .font(.caption).foregroundStyle(FlightColors.quiet)
                }
                .padding(.horizontal, 2)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .padding(23)
        .frame(width: 580, height: 650)
        .background(FlightColors.base)
        .foregroundStyle(FlightColors.text)
        .task {
            voice.refreshInputs()
            await session.checkRuntime()
            while !Task.isCancelled {
                session.refreshPermissions()
                if !voice.enabled { voice.refreshInputs() }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func permission(_ title: String, icon: String, help: String, allowed: Bool,
                            request: @escaping () -> Void) -> some View {
        HStack(spacing: 9) {
            Image(systemName: icon).frame(width: 20)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.subheadline.weight(.medium))
                Text(help).font(.caption).foregroundStyle(FlightColors.quiet)
            }
            Spacer()
            if allowed {
                Label("Allowed", systemImage: "checkmark").font(.caption).foregroundStyle(FlightColors.aqua)
            } else {
                Button("Allow") { request() }.flightButton().accessibilityLabel("Allow \(title)")
            }
        }
    }

    private var runtimeMessage: String {
        switch session.runtime {
        case .ready: "Model installed locally"
        case .missing: "Ollama connected. Download the model to continue."
        case .offline: "Ollama is offline or the port is incorrect."
        case .checking: "Checking…"
        case .unchecked: "Check the connection to Ollama."
        }
    }
}

private struct MicrophoneSettings: View {
    @Bindable var voice: VoiceInput

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Picker("Microphone", selection: $voice.deviceID) {
                    Text("System default").tag("")
                    ForEach(voice.inputs) { device in
                        Text(device.name).tag(device.id)
                    }
                    if !voice.deviceID.isEmpty, !voice.inputs.contains(where: { $0.id == voice.deviceID }) {
                        Text("Disconnected").tag(voice.deviceID)
                    }
                }
                if let input = voice.input, input.channels > 1 {
                    Picker("Channel", selection: Binding(get: { voice.channel }, set: voice.selectChannel)) {
                        ForEach(1...input.channels, id: \.self) { number in
                            Text("\(number)").tag(number)
                        }
                    }
                    .frame(width: 122)
                }
            }
            HStack(spacing: 8) {
                Image(systemName: voice.active ? "mic.fill" : "mic.slash")
                Text(voice.input?.name ?? "No input")
                    .lineLimit(1)
                if !voice.backend.isEmpty {
                    Text("· \(voice.backend)")
                }
                Spacer()
                MicrophoneLevel(voice: voice)
            }
            .foregroundStyle(FlightColors.quiet)
            .font(.caption)
            if let message = voice.diagnostic {
                Text(message).foregroundStyle(.orange).font(.caption)
            }
        }
        .onAppear { voice.refreshInputs() }
    }
}

private struct MicrophoneLevel: View {
    let voice: VoiceInput

    var body: some View {
        ProgressView(value: voice.volume)
            .tint(FlightColors.aqua)
            .frame(width: 105)
            .accessibilityLabel("Microphone input level")
    }
}
