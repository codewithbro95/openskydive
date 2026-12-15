import SwiftUI

struct VoiceHUD: View {
    let session: Session

    var body: some View {
        VStack(spacing: 5) {
            FlightMark(voice: session.voice, phase: session.phase)
                .frame(width: 46, height: 46)
                .accessibilityLabel("Open Skydive")
            HStack(spacing: 8) {
                HUDStatus(phase: session.phase, microphoneActive: session.microphoneActive)
                Button {
                    if session.phase.isWorking || session.voiceEnabled {
                        session.stop()
                    } else {
                        session.toggleVoice()
                    }
                } label: {
                    Image(systemName: session.phase.isWorking || session.voiceEnabled ? "stop.fill" : "mic.fill")
                        .font(.system(size: 9, weight: .semibold))
                        .frame(width: 22, height: 22)
                        .foregroundStyle(FlightColors.text)
                        .background(.black.opacity(0.55), in: .circle)
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(session.phase.isWorking || session.voiceEnabled ? "Stop" : "Start listening")
            }
            .padding(.leading, 12)
            .padding(.trailing, 5)
            .padding(.vertical, 4)
            .glassCapsule()
        }
        .frame(width: 178, height: 92)
    }
}

private struct HUDStatus: View {
    let phase: Session.Phase
    let microphoneActive: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 6) {
            if microphoneActive {
                Image(systemName: "waveform")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(FlightColors.aqua)
                    .accessibilityHidden(true)
            }
            let label = Text(phase.rawValue).font(.system(size: 12, weight: .semibold))
            if phase == .thinking && !reduceMotion {
                label.foregroundStyle(FlightColors.quiet)
                    .overlay {
                        TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
                            let time = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.15) / 1.15
                            let start = UnitPoint(x: time * 1.55 - 0.55, y: 0.5)
                            let end = UnitPoint(x: start.x + 0.53, y: 0.5)
                            LinearGradient(colors: [.clear, FlightColors.aqua, .white, .clear],
                                           startPoint: start, endPoint: end)
                                .mask(label)
                        }
                        .accessibilityHidden(true)
                    }
            } else {
                label.foregroundStyle(FlightColors.text)
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: microphoneActive)
    }
}

struct ScreenNote: View {
    let session: Session

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            if let review = session.review {
                VStack(alignment: .leading, spacing: 10) {
                    ScrollView {
                        Text(review.action)
                            .font(.system(size: 16, weight: .medium))
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(maxHeight: 100)
                    HStack {
                        Text("Say “allow once” or “skip”.")
                            .font(.caption).foregroundStyle(FlightColors.quiet)
                        Spacer()
                        GlassControls {
                            Button("Skip") { session.approve(false) }.flightButton()
                            Button("Allow once") { session.approve(true) }.flightProminent()
                        }
                    }
                }
                .foregroundStyle(FlightColors.text)
                .padding(15)
                .glassCapsule(bubble: true)
            } else if let reply = session.note {
                note(reply)
            }
        }
        .padding(12)
        .frame(width: 402, height: 200, alignment: .topLeading)
    }

    private func note(_ text: String) -> some View {
        NoteText(text: text)
            .padding(.horizontal, 15)
            .padding(.vertical, 10)
            .glassCapsule(bubble: true)
    }
}

private struct NoteText: View {
    let text: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var reveal: CGFloat = 0

    var body: some View {
        Text(text)
            .font(.system(size: 17, weight: .medium))
            .foregroundStyle(FlightColors.text)
            .lineLimit(6)
            .fixedSize(horizontal: false, vertical: true)
            .mask(alignment: .leading) {
                GeometryReader { geometry in
                    Rectangle().frame(width: geometry.size.width * reveal)
                }
            }
            .accessibilityLabel(text)
            .task(id: text) {
                reveal = reduceMotion ? 1 : 0
                guard !reduceMotion else { return }
                await Task.yield()
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: min(0.5, 0.15 + Double(text.count) * 0.003))) { reveal = 1 }
            }
    }
}

extension View {
    @ViewBuilder fileprivate func glassCapsule(bubble: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: bubble ? 17 : 21)
        if #available(macOS 26, *) {
            self.background(FlightColors.base.opacity(bubble ? 0.86 : 0.67), in: shape)
                .glassEffect(.regular.tint(FlightColors.aqua.opacity(0.11)), in: shape)
        } else {
            self.background(.regularMaterial, in: shape)
                .background(FlightColors.base.opacity(0.74), in: shape)
                .overlay { shape.strokeBorder(FlightColors.line) }
        }
    }
}

struct AppLaunchTile: View {
    let icon: NSImage
    let name: String

    var body: some View {
        HStack(spacing: 9) {
            Image(nsImage: icon)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 37, height: 37)
                .accessibilityHidden(true)
            Text(name)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(FlightColors.text)
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .frame(width: 187, height: 52, alignment: .leading)
        .glassCapsule()
    }
}
