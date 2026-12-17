import AppKit
import SwiftUI

@MainActor
final class DebugWindow {
    private var panel: NSPanel?

    func show(_ log: DebugLog) {
        if let panel {
            if !NSScreen.screens.contains(where: { $0.visibleFrame.intersects(panel.frame) }) {
                position(panel)
            }
            panel.orderFrontRegardless()
            return
        }
        let panel = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 398, height: 282),
                            styleMask: [.titled, .closable, .resizable, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.title = "SkyFloe · Debug"
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.appearance = NSAppearance(named: .darkAqua)
        let host = NSHostingView(rootView: DebugView(log: log).preferredColorScheme(.dark))
        host.sizingOptions = []
        panel.contentView = host
        panel.contentMinSize = NSSize(width: 336, height: 180)
        position(panel)
        self.panel = panel
        panel.orderFrontRegardless()
    }

    private func position(_ panel: NSPanel) {
        guard let frame = NSScreen.main?.visibleFrame else { return }
        panel.setFrameOrigin(CGPoint(x: frame.maxX - panel.frame.width - 16, y: frame.minY + 16))
    }

    func hide() { panel?.orderOut(nil) }

    func contains(_ point: CGPoint) -> Bool {
        guard let panel, panel.isVisible else { return false }
        return panel.frame.contains(point)
    }
}

private struct DebugView: View {
    let log: DebugLog
    @State private var follow = true
    @State private var copied = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                if let since = log.waitingSince {
                    TimelineView(.periodic(from: since, by: 1)) { context in
                        Label("\(log.provider) · \(max(0, Int(context.date.timeIntervalSince(since))))s",
                              systemImage: "hourglass")
                            .foregroundStyle(.orange).monospacedDigit()
                    }
                } else {
                    Label(log.provider, systemImage: "circle.fill")
                        .foregroundStyle(.mint)
                }
                Spacer()
                Toggle("Follow", isOn: $follow).toggleStyle(.checkbox)
                Button(copied ? "Copied" : "Copy all") {
                    copyLog(log.text)
                    copied = true
                }
                .disabled(log.entries.isEmpty)
                .task(id: copied) {
                    if copied {
                        try? await Task.sleep(for: .seconds(1))
                        copied = false
                    }
                }
                Button("Clear") { log.clear() }.disabled(log.entries.isEmpty)
            }
            .font(.caption.weight(.medium)).controlSize(.small)
            .padding(.horizontal, 12).padding(.vertical, 9)
            Divider()
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        if log.entries.isEmpty {
                            Text("Ask a question to see the model request and response. Desktop actions appear here too.")
                                .foregroundStyle(.secondary)
                                .font(.callout)
                                .padding(.vertical, 8)
                        }
                        ForEach(log.entries) { entry in
                            DebugRow(entry: entry)
                                .id(entry.id)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                }
                .onChange(of: log.entries.last?.id, initial: true) { _, last in
                    if follow, let last { reader.scrollTo(last, anchor: .bottom) }
                }
                .onChange(of: follow) {
                    if follow, let last = log.entries.last { reader.scrollTo(last.id, anchor: .bottom) }
                }
            }
            .background(FlightColors.base)
        }
    }
}

private struct DebugRow: View {
    let entry: DebugLog.Entry
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 7) {
                Text(entry.date, format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute().second())
                    .monospacedDigit().foregroundStyle(.secondary)
                Text(entry.kind.rawValue).fontWeight(.semibold)
                    .foregroundStyle(entry.kind == .error ? Color.orange : Color(red: 0.60, green: 0.78, blue: 1))
                Spacer()
                if entry.detail != nil {
                    Button(expanded ? "Hide" : "Details") { expanded.toggle() }
                }
                Button {
                    copyLog(entry.line)
                } label: {
                    Image(systemName: "doc.on.doc")
                }
                .accessibilityLabel("Copy \(entry.kind.rawValue)")
            }
            .buttonStyle(.borderless)
            .font(.caption)
            Text(verbatim: entry.summary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            if expanded, let detail = entry.detail {
                Text(verbatim: detail)
                    .textSelection(.enabled)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.system(size: 11.5, design: .monospaced))
        .padding(.bottom, 6)
        .overlay(alignment: .bottom) { Divider() }
    }
}

@MainActor
private func copyLog(_ text: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
}
