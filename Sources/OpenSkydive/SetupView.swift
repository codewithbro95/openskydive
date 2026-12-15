import SwiftUI

struct SetupView: View {
    @Bindable var session: Session
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 19) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Set up Open Skydive").font(.title2.weight(.semibold))
                    Text("Connect a local model and choose what the app can access.")
                        .font(.subheadline).foregroundStyle(FlightColors.quiet)
                }
                Spacer()
                Button("Done") { dismiss() }.flightProminent().keyboardShortcut(.defaultAction)
            }
            GroupBox("Local model") {
                VStack(alignment: .leading, spacing: 10) {
                    TextField("Model tag", text: $session.model, prompt: Text(Ollama.defaultModel))
                    TextField("Ollama port", text: $session.port, prompt: Text("11434"))
                    Text("Default model: Qwen3-VL 2B · 1.9 GB download")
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
                            Text("macOS asks the first time you dictate. Recognition stays on-device.")
                                .font(.caption).foregroundStyle(FlightColors.quiet)
                        }
                        Spacer()
                    }
                }
                .padding(8)
            }
            Text("After changing permissions, return here to refresh. macOS may ask you to reopen the app.")
                .font(.caption).foregroundStyle(FlightColors.quiet)
        }
        .padding(23)
        .frame(width: 560)
        .background(FlightColors.base)
        .foregroundStyle(FlightColors.text)
        .task {
            while !Task.isCancelled {
                session.refreshPermissions()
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
