# Architecture

SkyFloe is a Swift Package Manager executable bundled as a macOS application. It pins the official whisper.cpp binary framework by URL and checksum. Packaging embeds and signs a single-architecture library.

```mermaid
flowchart LR
    Request["On-device Speech / silence detection"] --> Session
    Display["ScreenCaptureKit latest frame"] --> Session
    Access["Frontmost app Accessibility tree"] --> Session
    Session --> Native["Apps, browser, mail, typing"]
    Native --> Desktop
    Session --> Client["ModelClient · selected provider"]
    Client --> Decision["Validated single action"]
    Decision --> Checks["Focus and target checks"]
    Checks --> Desktop["Accessibility / Quartz input"]
    Desktop --> Display
    Decision --> Overlay["Status, animated cursor, or guide pointer"]
```

1. **VoiceInput** tracks one listening session. A serial audio tap selects a single input channel, meters it, and converts it to the recognizer’s mono format. WhisperStream buffers 16 kHz audio and combines pending updates while WhisperDecoder serializes inference on a single warm context. A final pass flushes pending speech and a turn counter discards stale results. With Apple Speech on macOS 26+ and matching installed assets, [SpeechAnalyzer](https://developer.apple.com/documentation/speech/speechanalyzer) streams progressive results across turns. The fallback uses on-device SFSpeechRecognizer per turn. Time ranges replace earlier guesses and discard stale results. A silence deadline allows extra time after unfinished phrases. A complete launch or navigation prefix can dispatch when the next clause begins. The recognizer keeps the original transcript until the final correction, then dispatches only the remaining text. The live caption and the pending command have separate lifetimes. **Session** queues new requests in order while work is running. Stop and takeover clear the queue. A separate nonactivating panel presents brief text and questions.
2. **NativeActions** looks up installed apps and visible Dock items. It shows the matching Dock item or a transient icon and opens the resolved bundle through NSWorkspace. The frontmost bundle is checked after launch. The model can choose a preparation button and a batch of labeled keypad presses. SkyFloe re-reads controls before each press and checks for a changed display value. Mail follow-ups retain a draft window and body element in memory. Greetings have immediate local replies. Conversation defaults to text only with up to three prior exchanges. Screen questions have an answer-only schema.
3. **TaskPlan** describes ordered goals using app launches, navigation, page search, and general UI interaction. Each goal runs before the next starts. Browser navigation uses the foreground browser and checks its address bar and destination. Page search looks inside the web area to exclude toolbar controls. Screen-dependent requests find the frontmost app and capture its display while excluding SkyFloe’s windows.
4. **DesktopCapture** keeps one latest pixel buffer on a serial queue, up to 8 updates per second. It JPEG-encodes only on request, at a maximum of 1,440 pixels on the long edge.
5. **DesktopAccess** walks a bounded subset of the focused window’s Accessibility tree. Numbered targets belong to one observation. The client also supplies text labels and recent actions to the model.
6. **NamedControl** resolves exact requests against unique Accessibility labels. Apple Vision text recognition can resolve a visible label when the Accessibility tree omits it. Missing named click targets stop the task. Duplicate labels trigger a clarification. Text recognition matches are rechecked immediately before input.
7. **ModelClient** converts a shared ModelPrompt to Ollama chat, OpenAI Responses, Anthropic Messages, compatible Chat Completions or noninteractive Codex CLI requests. ModelTasks, TaskPlan and ControlPlan own the prompts and validation. Desktop decisions include a short observation, prior-step verification, plan, one action, explanation and expected result. Each action has its own argument schema. The client allows one correction before failing closed. The default Ollama model stays warm for ten minutes with a 4,096-token vision context.
8. **Session** validates the action, checks the frontmost process and target, and stops on stale targets. A separate mouse-transparent overlay animates the cursor before an action and highlights the click. Accessibility presses and process-targeted pointer events avoid warping the system cursor. The session marks injected events so its manual-input monitor ignores them. The loop ends on completion, cancellation, repeated actions, or a 14-decision limit.

9. **Sketch** uses a separate output schema for labels and vector geometry. Standalone drawings need no screenshot. Annotations capture the active display and recheck the foreground app and window. Only standalone drawings can be recentered. **SketchView** draws in a transparent, click-through panel and respects Reduce Motion. The user can revise the current sketch or clear it by voice.

The AppKit settings window uses a native split view, system glass buttons on macOS 26 and later, and standard controls on earlier systems. The [design mockup](settings-mockup.png) and [generation prompt](settings-mockup-prompt.txt) document the initial visual direction. The status menu, voice HUD and debug panel retain their existing SwiftUI views.

Settings edit a draft ModelProfile. Testing uses synthetic text. Selecting a profile clears active work and prior session context. ModelPreferences keeps non-secret settings per provider. ProviderKeys scopes secrets to the provider and its endpoint. The [provider guide](providers.md) explains the protocols, privacy boundary and setup.

## Audio, interruption, and diagnostics

- **SpeechGate** buffers about 110 ms of mono audio. Sustained energy above the selected threshold and estimated noise floor opens the gate. A short hold preserves quiet syllables. Suppressed frames are replaced with silence at the original rate to keep the recognition clock continuous.
- **Takeover** separates ordinary movement from two rapid direction reversals. Normal movement never asks for confirmation. A fast shake, manual click, scroll or key press cancels desktop work. Conversation does not install an input monitor.
- **DebugLog** receives the chat payload before transport, replaces image data with a byte count and tracks the matching completion. A nonactivating panel presents the last 100 entries. It excludes screen images and limits each text field to 32,768 characters. Debug logging has no file or network sink.
