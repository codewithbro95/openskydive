# Architecture

SkyFloe is a Swift Package Manager executable bundled as a macOS application. It has no third-party Swift dependencies.

```mermaid
flowchart LR
    Request["On-device Speech / silence detection"] --> Session
    Display["ScreenCaptureKit latest frame"] --> Session
    Access["Frontmost app Accessibility tree"] --> Session
    Session --> Native["Dock, Calculator, mail, typing"]
    Native --> Desktop
    Session --> Ollama["Local Ollama · vision model"]
    Ollama --> Decision["Validated single action"]
    Decision --> Review["Review when required"]
    Review --> Desktop["Accessibility / Quartz input"]
    Desktop --> Display
    Decision --> Overlay["Status, animated cursor, or guide pointer"]
```

1. **VoiceInput** tracks one listening session. A serial audio tap selects a single input channel, meters it, and converts it to the recognizer’s mono format. On macOS 26+ with matching installed assets, [SpeechAnalyzer](https://developer.apple.com/documentation/speech/speechanalyzer) streams progressive results across turns. The fallback uses on-device SFSpeechRecognizer per turn. Time ranges replace earlier guesses and discard stale results. A silence deadline allows extra time after unfinished phrases. The app requests final corrections before dispatch. The live caption and the pending command have separate lifetimes. **Session** handles interruptions, review responses, and pending questions before starting new work. A separate nonactivating panel presents brief text and review controls.
2. **NativeActions** looks up installed apps and visible Dock items. It presses matching Dock items using Accessibility or presents a transient icon and opens the app through NSWorkspace. Calculator requests map spoken operands to real buttons, then compare the display with the requested operation. Mail follow-ups retain a draft window and body element in memory. General questions use a text-only request with the previous two question-answer pairs.
3. Screen-dependent requests find the frontmost app and capture its display while excluding SkyFloe’s windows.
4. **DesktopCapture** keeps one latest pixel buffer on a serial queue, up to 8 updates per second. It JPEG-encodes only on request, at a maximum of 1,440 pixels on the long edge.
5. **DesktopAccess** walks a bounded subset of the focused window’s Accessibility tree. Numbered targets belong to one observation. The client also supplies text labels and recent actions to the model.
6. **NamedControl** resolves exact requests against unique Accessibility labels. Apple Vision text recognition can resolve a visible label when the Accessibility tree omits it. The model handles flexible requests and unresolved single-control requests.
7. **Ollama** sends an image and a JSON schema over loopback. The model is kept warm for two minutes and uses a 4,096-token vision context.
8. **Session** validates the action, checks the frontmost process and target, and requests review when needed. A separate mouse-transparent overlay animates the cursor before an action and highlights the click. Accessibility presses and process-targeted pointer events avoid warping the system cursor. The session marks injected events so its manual-input monitor ignores them. The loop ends on completion, cancellation, repeated actions, or a 14-decision limit.

The app never needs an inbound server, account, API key, Python runtime, or bundled weights. The optional CLI smoke test uses the same loopback model client without screen or input permissions.
