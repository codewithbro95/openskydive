import SwiftUI
import Carbon.HIToolbox

@main
struct SkyFloeApp: App {
    @NSApplicationDelegateAdaptor(SkyFloeDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra("SkyFloe", systemImage: delegate.session.microphoneActive ? "waveform.circle.fill" : "location.north.circle") {
            Button("About SkyFloe") {
                NSApplication.shared.orderFrontStandardAboutPanel(nil)
                NSApp.activate()
            }
            Divider()
            Button(delegate.session.voiceEnabled ? "Pause Listening" : "Start Listening") {
                delegate.session.toggleVoice()
            }
            .keyboardShortcut("l", modifiers: [.command, .shift])
            Button("Stop Task") { delegate.session.receive("cancel") }
                .disabled(!delegate.session.phase.isWorking)
            Button("Clear Note and Sketch") { delegate.session.clearNote() }
            Button("Show Debug Log") { delegate.session.showDebugLog() }
            Divider()
            Button("Settings…") { delegate.showPreferences() }
                .keyboardShortcut(",", modifiers: .command)
            Divider()
            Button("Quit SkyFloe") { NSApplication.shared.terminate(nil) }.keyboardShortcut("q")
        }
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { delegate.showPreferences() }.keyboardShortcut(",", modifiers: .command)
            }
        }
    }
}

@MainActor
private final class SkyFloeDelegate: NSObject, NSApplicationDelegate {
    let session = Session()
    private let shortcuts = DesktopShortcuts()
    private lazy var preferences = SettingsWindow(session: session)

    func showPreferences() { preferences.present() }

    func applicationDidFinishLaunching(_ notification: Notification) {
        shortcuts.install { [weak self] in
            self?.session.toggleVoice()
        } stop: { [weak self] in
            self?.session.stop()
        }
        session.launch()
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        session.showHUD()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        session.stop()
        // Release Metal resources before the whisper runtime shuts down.
        Task {
            await WhisperDecoder.shared.unload()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        session.showHUD()
        showPreferences()
        return false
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
