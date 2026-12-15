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
    let voice: VoiceInput
    let phase: Session.Phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let volume = reduceMotion ? 0 : voice.volume
        let live = voice.enabled || phase.isWorking
        ZStack {
            Circle()
                .fill(FlightColors.aqua.opacity(live ? 0.33 + volume * 0.22 : 0.06))
                .blur(radius: 7)
                .scaleEffect(1 + volume * 0.21)
            Circle()
                .fill(RadialGradient(colors: [
                    Color(red: 0.81, green: 1, blue: 0.94),
                    FlightColors.aqua, Color(red: 0.06, green: 0.62, blue: 0.68),
                    Color(red: 0.025, green: 0.24, blue: 0.32)
                ], center: UnitPoint(x: 0.33, y: 0.22), startRadius: 0, endRadius: 38))
                .overlay {
                    Circle().strokeBorder(LinearGradient(colors: [.white.opacity(0.9), .white.opacity(0.1), .cyan.opacity(0.8)],
                                                          startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1.4)
                }
                .shadow(color: .black.opacity(0.23), radius: 3, y: 2)
                .scaleEffect(0.94 + volume * 0.09)
            DiveGlyph()
                .fill(LinearGradient(colors: [FlightColors.surface, Color(red: 0.01, green: 0.24, blue: 0.31)],
                                     startPoint: .top, endPoint: .bottom))
                .padding(10)
                .shadow(color: .white.opacity(0.45), radius: 0.6, y: 1)
                .rotationEffect(.degrees(!reduceMotion && phase == .acting ? 12 : 0))
        }
        .saturation(live ? 1 : 0.2)
        .animation(reduceMotion ? nil : .smooth(duration: 0.18), value: volume)
        .animation(reduceMotion ? nil : .smooth(duration: 0.21), value: phase)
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

}
