import SwiftUI

enum FlightColors {
    static let aqua = Color(red: 0.41, green: 0.95, blue: 0.83)
    static let text = Color(red: 0.92, green: 0.96, blue: 0.96)
    static let quiet = Color(red: 0.68, green: 0.75, blue: 0.77)
    static let dim = Color(red: 0.52, green: 0.63, blue: 0.65)
    static let line = Color.white.opacity(0.10)
    static let base = Color(red: 0.044, green: 0.067, blue: 0.081)
    static let surface = Color(red: 0.073, green: 0.103, blue: 0.121)
}

struct ConsoleView: View {
    let session: Session
    @State private var setupOpen = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(FlightColors.line)
            HStack(spacing: 0) {
                DeskPane(session: session)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                Divider().overlay(FlightColors.line)
                ActivityPane(session: session)
                    .frame(width: 269)
            }
            Divider().overlay(FlightColors.line)
            footer
        }
        .background(FlightColors.base)
        .foregroundStyle(FlightColors.text)
        .frame(minWidth: 785, minHeight: 575)
        .sheet(isPresented: $setupOpen) { SetupView(session: session) }
        .task {
            session.refreshPermissions()
            if session.runtime == .unchecked { await session.checkRuntime() }
        }
        .onChange(of: scenePhase) { _, value in
            if value == .active { session.refreshPermissions() }
        }
    }

    private var header: some View {
        HStack(spacing: 13) {
            FlightMark().frame(width: 40, height: 40)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Open Skydive").font(.system(size: 16, weight: .semibold))
                Text("Desktop assistant").font(.system(size: 11)).foregroundStyle(FlightColors.quiet)
            }
            Spacer()
            Button("Setup", systemImage: "slider.horizontal.3") { setupOpen = true }
                .flightButton()
                .accessibilityIdentifier("setup")
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
    }

    private var footer: some View {
        HStack(spacing: 13) {
            Image(systemName: "lock.shield").foregroundStyle(FlightColors.aqua)
            Text("Local processing")
            Spacer()
            Text("Open console  ⇧⌘Space")
            Text("Stop  ⇧⌘Esc")
        }
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(FlightColors.quiet)
        .padding(.horizontal, 24)
        .frame(height: 37)
    }
}

private struct DeskPane: View {
    let session: Session

    var body: some View {
        VStack(alignment: .leading, spacing: 19) {
            HeroView()
            ComposerView(session: session)
            HStack(spacing: 8) {
                Text("Try").font(.system(size: 11, weight: .medium)).foregroundStyle(FlightColors.dim)
                Button("Open Calculator", systemImage: "plus.forwardslash.minus") {
                    session.mode = .control
                    session.draft = "Open Calculator"
                }
                .flightButton()
                Button("Show me where to click", systemImage: "scope") {
                    session.mode = .guide
                    session.draft = "Point to the main action in the current window."
                }
                .flightButton()
            }
            .disabled(session.phase.isWorking || session.phase == .listening)
            Spacer(minLength: 0)
        }
        .padding(23)
        .frame(maxWidth: 870)
    }
}

private struct HeroView: View {
    var body: some View {
        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 19).fill(FlightColors.surface)
            RoundedRectangle(cornerRadius: 19)
                .fill(RadialGradient(colors: [FlightColors.aqua.opacity(0.19), .clear],
                                     center: .trailing, startRadius: 12, endRadius: 329))
            FlightLines()
                .clipShape(.rect(cornerRadius: 19))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 11) {
                Text("Your Mac,\nby voice or text.")
                    .font(.system(size: 37, weight: .semibold))
                    .tracking(-1.75)
                    .lineSpacing(-1)
                    .accessibilityAddTraits(.isHeader)
                Text("Ask for a pointer or hand off a task.")
                    .font(.system(size: 13))
                    .foregroundStyle(FlightColors.quiet)
            }
            .padding(.horizontal, 25)
        }
        .frame(minHeight: 182, idealHeight: 204, maxHeight: 240)
        .overlay {
            RoundedRectangle(cornerRadius: 19).strokeBorder(FlightColors.line)
        }
    }
}

private struct FlightLines: View {
    var body: some View {
        Canvas { context, size in
            let center = CGPoint(x: size.width * 0.84, y: size.height * 0.52)
            for index in 0..<7 {
                let radius = CGFloat(37 + index * 19)
                let ring = CGRect(x: center.x - radius, y: center.y - radius,
                                  width: radius * 2, height: radius * 2)
                context.stroke(Path(ellipseIn: ring), with: .color(FlightColors.aqua.opacity(0.22 - Double(index) * 0.021)), lineWidth: 0.8)
            }
            var axis = Path()
            axis.move(to: CGPoint(x: center.x, y: 0))
            axis.addLine(to: CGPoint(x: center.x, y: size.height))
            axis.move(to: CGPoint(x: center.x - 156, y: center.y))
            axis.addLine(to: CGPoint(x: size.width, y: center.y))
            context.stroke(axis, with: .color(FlightColors.aqua.opacity(0.25)),
                           style: StrokeStyle(lineWidth: 0.8, dash: [3, 5]))
            let flight = DiveGlyph().path(in: CGRect(x: center.x - 29, y: center.y - 30, width: 58, height: 60))
            context.fill(flight, with: .linearGradient(Gradient(colors: [.white, FlightColors.aqua]),
                                                      startPoint: CGPoint(x: center.x - 18, y: center.y - 26),
                                                      endPoint: CGPoint(x: center.x + 14, y: center.y + 31)))
        }
    }
}

struct DiveGlyph: Shape {
    func path(in rect: CGRect) -> Path {
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * rect.width, y: rect.minY + y * rect.height)
        }
        return Path { path in
            path.move(to: p(0.03, 0.23))
            path.addQuadCurve(to: p(0.95, 0.16), control: p(0.47, -0.07))
            path.addLine(to: p(0.72, 0.39))
            path.addQuadCurve(to: p(0.36, 0.41), control: p(0.54, 0.30))
            path.closeSubpath()
            path.move(to: p(0.39, 0.52))
            path.addLine(to: p(0.93, 0.26))
            path.addLine(to: p(0.53, 0.92))
            path.addQuadCurve(to: p(0.47, 0.91), control: p(0.49, 0.98))
            path.addLine(to: p(0.42, 0.68))
            path.addLine(to: p(0.68, 0.45))
            path.addLine(to: p(0.39, 0.60))
            path.addLine(to: p(0.24, 0.58))
            path.closeSubpath()
        }
    }
}

struct FlightMark: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 11)
            .fill(LinearGradient(colors: [Color(red: 0.12, green: 0.30, blue: 0.34), FlightColors.base],
                                 startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay {
                DiveGlyph()
                    .fill(LinearGradient(colors: [.white, FlightColors.aqua], startPoint: .top, endPoint: .bottom))
                    .padding(8)
            }
            .overlay { RoundedRectangle(cornerRadius: 11).strokeBorder(FlightColors.aqua.opacity(0.30)) }
    }
}

private struct ComposerView: View {
    @Bindable var session: Session
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(alignment: .center) {
                Text("New request").font(.system(size: 14, weight: .semibold))
                Spacer()
                Picker("Mode", selection: $session.mode) {
                    ForEach(SessionMode.allCases) { mode in Text(mode.rawValue).tag(mode) }
                }
                .labelsHidden()
                .accessibilityLabel("Session mode")
                .pickerStyle(.segmented)
                .frame(width: 150)
                .disabled(session.phase.isWorking)
            }
            TextField("Tell Open Skydive what to do…", text: $session.draft, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 16))
                .lineLimit(2...4)
                .focused($focused)
                .disabled(session.phase.isWorking)
                .accessibilityIdentifier("request")
            HStack(alignment: .center, spacing: 9) {
                Text(session.mode == .guide ? "Points out controls and explains what’s on screen." : "Clicks, types, and navigates in your apps.")
                    .font(.system(size: 11))
                    .foregroundStyle(FlightColors.quiet)
                Spacer(minLength: 8)
                GlassControls {
                    Button {
                        session.toggleVoice()
                    } label: {
                        Image(systemName: session.phase == .listening ? "waveform" : "mic")
                            .frame(minWidth: 19)
                    }
                    .flightButton()
                    .tint(session.phase == .listening ? FlightColors.aqua : nil)
                    .help(session.phase == .listening ? "Use the transcript" : "Speak a request")
                    .accessibilityLabel(session.phase == .listening ? "Use transcript" : "Dictate request")
                    .keyboardShortcut("d", modifiers: [.command])
                    .disabled(session.phase.isWorking)
                    Button("Run", systemImage: "arrow.up") {
                        focused = false
                        session.start()
                    }
                    .flightProminent()
                    .keyboardShortcut(.return, modifiers: [.command])
                    .help("Run request (⌘Return)")
                    .disabled(session.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || session.phase.isWorking)
                    .accessibilityIdentifier("run")
                }
            }
        }
        .padding(15)
        .background(FlightColors.surface, in: .rect(cornerRadius: 15))
        .overlay { RoundedRectangle(cornerRadius: 15).strokeBorder(FlightColors.line) }
    }
}

private struct ActivityPane: View {
    let session: Session

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Activity").font(.system(size: 15, weight: .semibold)).accessibilityAddTraits(.isHeader)
                Spacer()
                Image(systemName: "waveform.path").foregroundStyle(FlightColors.dim).accessibilityHidden(true)
            }
            HStack(spacing: 7) {
                Circle().fill(session.phase == .failed ? Color.orange : FlightColors.aqua).frame(width: 6, height: 6)
                Text(session.phase.rawValue).font(.system(size: 11, weight: .semibold))
            }
            .padding(.vertical, 6)
            .padding(.horizontal, 10)
            .background(FlightColors.aqua.opacity(0.09), in: .capsule)
            if !session.currentTask.isEmpty {
                Text(session.currentTask)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(3)
            }
            Text(session.message)
                .font(.system(size: 13))
                .foregroundStyle(FlightColors.quiet)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            if !session.entries.isEmpty {
                Divider()
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 13) {
                        ForEach(session.entries) { entry in
                            HStack(alignment: .top, spacing: 9) {
                                Image(systemName: entry.icon)
                                    .foregroundStyle(FlightColors.aqua)
                                    .frame(width: 16)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(entry.title).font(.system(size: 12, weight: .medium))
                                    Text(entry.detail).font(.system(size: 11)).foregroundStyle(FlightColors.quiet)
                                }
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .defaultScrollAnchor(.bottom)
            } else {
                Spacer()
            }
            Divider()
            Label(runtimeText, systemImage: "cpu")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(FlightColors.quiet)
                .lineLimit(2)
        }
        .padding(19)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(FlightColors.surface.opacity(0.48))
    }

    private var runtimeText: String {
        switch session.runtime {
        case .ready: "\(session.model) · Local"
        case .missing: "Local model needs setup"
        case .offline: "Ollama is offline"
        case .checking: "Checking local model…"
        case .unchecked: "Local model"
        }
    }
}

struct GlassControls<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        if #available(macOS 26, *) {
            GlassEffectContainer(spacing: 8) { HStack(spacing: 8) { content } }
        } else {
            HStack(spacing: 8) { content }
        }
    }
}

extension View {
    @ViewBuilder func flightButton() -> some View {
        if #available(macOS 26, *) {
            self.buttonStyle(.glass)
        } else {
            self.buttonStyle(.bordered)
        }
    }

    @ViewBuilder func flightProminent() -> some View {
        if #available(macOS 26, *) {
            self.buttonStyle(.glassProminent).tint(FlightColors.aqua)
        } else {
            self.buttonStyle(.borderedProminent).tint(FlightColors.aqua)
        }
    }

    @ViewBuilder func flightGlass() -> some View {
        if #available(macOS 26, *) {
            self.glassEffect(.regular, in: .rect(cornerRadius: 19))
        } else {
            self.background(.regularMaterial, in: .rect(cornerRadius: 19))
        }
    }
}
