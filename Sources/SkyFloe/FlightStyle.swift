import SwiftUI

enum FlightColors {
    static let aqua = Color(red: 0.38, green: 0.56, blue: 0.83)
    static let text = Color(red: 0.92, green: 0.96, blue: 0.96)
    static let quiet = Color(red: 0.68, green: 0.75, blue: 0.77)
    static let dim = Color(red: 0.52, green: 0.63, blue: 0.65)
    static let line = Color.white.opacity(0.10)
    static let base = Color(red: 0.044, green: 0.067, blue: 0.081)
    static let surface = Color(red: 0.073, green: 0.103, blue: 0.121)
}

struct FlightMark: View {
    let voice: VoiceInput
    let phase: Session.Phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private static let logo: NSImage? = {
        guard let url = Bundle.main.url(forResource: "mark", withExtension: "png") else { return nil }
        return NSImage(contentsOf: url)
    }()

    var body: some View {
        let volume = reduceMotion || !voice.hearing ? 0 : voice.volume
        let live = voice.enabled || phase.isWorking
        ZStack {
            let halo = RoundedRectangle(cornerRadius: 9, style: .continuous)
            halo.fill(.white.opacity(live ? 0.14 + volume * 0.55 : 0))
                .frame(width: 36, height: 36)
                .blur(radius: 4 + volume * 3)
                .scaleEffect(1 + volume * 0.26)
            halo.stroke(.white.opacity(volume * 0.52), lineWidth: 1.15)
                .frame(width: 36, height: 36)
                .scaleEffect(1 + volume * 0.31)
            Group {
                if let logo = Self.logo {
                    Image(nsImage: logo).resizable().scaledToFit()
                } else {
                    Image(systemName: "cloud.fill").resizable().scaledToFit()
                        .foregroundStyle(FlightColors.aqua).padding(6)
                }
            }
            .scaleEffect(0.94 + volume * 0.07)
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
