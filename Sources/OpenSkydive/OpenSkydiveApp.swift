import SwiftUI
import Carbon.HIToolbox

@main
struct OpenSkydiveApp: App {
    @State private var session = Session()
    @State private var shortcuts = DesktopShortcuts()
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        WindowGroup("Open Skydive", id: "console") {
            ConsoleView(session: session)
                .preferredColorScheme(.dark)
                .background(WindowReader { window in
                    session.console = window
                    window.tabbingMode = .disallowed
                    shortcuts.install {
                        if session.console == nil { openWindow(id: "console") }
                        session.showConsole()
                    } stop: {
                        session.stop()
                        session.clearPointer()
                    }
                })
        }
        .defaultSize(width: 940, height: 610)
        .windowToolbarStyle(.unifiedCompact)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandMenu("Session") {
                Button("Stop session") { session.stop() }.keyboardShortcut(.escape, modifiers: [.command, .shift])
                Button("Clear pointer") { session.clearPointer() }
            }
        }

        MenuBarExtra("Open Skydive", systemImage: "location.north.circle") {
            Button("Open Console") {
                if session.console == nil { openWindow(id: "console") }
                session.showConsole()
            }
            Button("Stop Session") { session.stop() }.disabled(!session.phase.isWorking)
            Button("Clear Pointer") { session.clearPointer() }
            Divider()
            Button("Quit Open Skydive") { NSApplication.shared.terminate(nil) }.keyboardShortcut("q")
        }
    }
}

private struct WindowReader: NSViewRepresentable {
    let found: (NSWindow) -> Void

    func makeNSView(context: Context) -> Reader {
        Reader(found)
    }

    func updateNSView(_ nsView: Reader, context: Context) {
        nsView.found = found
    }

    final class Reader: NSView {
        var found: (NSWindow) -> Void

        init(_ found: @escaping (NSWindow) -> Void) {
            self.found = found
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { found(window) }
        }
    }
}

@MainActor
private final class DesktopShortcuts {
    private var handler: EventHandlerRef?
    private var showKey: EventHotKeyRef?
    private var stopKey: EventHotKeyRef?
    private var show: (() -> Void)?
    private var stop: (() -> Void)?

    func install(show: @escaping () -> Void, stop: @escaping () -> Void) {
        self.show = show
        self.stop = stop
        guard handler == nil else { return }
        var events = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let eventTarget = GetApplicationEventTarget()
        InstallEventHandler(eventTarget, { _, event, context in
            guard let context, let event else { return OSStatus(eventNotHandledErr) }
            var key = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                           EventParamType(typeEventHotKeyID), nil,
                                           MemoryLayout<EventHotKeyID>.size, nil, &key)
            guard status == noErr, key.signature == 0x4F534B59 else { return OSStatus(eventNotHandledErr) }
            MainActor.assumeIsolated {
                let shortcuts = Unmanaged<DesktopShortcuts>.fromOpaque(context).takeUnretainedValue()
                if key.id == 1 { shortcuts.show?() } else { shortcuts.stop?() }
            }
            return noErr
        }, 1, &events, Unmanaged.passUnretained(self).toOpaque(), &handler)
        let modifiers = UInt32(cmdKey | shiftKey)
        RegisterEventHotKey(UInt32(kVK_Space), modifiers, EventHotKeyID(signature: 0x4F534B59, id: 1), eventTarget, 0, &showKey)
        RegisterEventHotKey(UInt32(kVK_Escape), modifiers, EventHotKeyID(signature: 0x4F534B59, id: 2), eventTarget, 0, &stopKey)
    }
}
