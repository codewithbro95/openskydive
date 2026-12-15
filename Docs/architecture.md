# Architecture

Open Skydive is a Swift Package Manager executable bundled as a macOS application. It has no third-party Swift dependencies.

```mermaid
flowchart LR
    Request["SwiftUI console / Apple Speech"] --> Session
    Display["ScreenCaptureKit latest frame"] --> Session
    Access["Frontmost app Accessibility tree"] --> Session
    Session --> Ollama["Local Ollama · vision model"]
    Ollama --> Decision["Validated single action"]
    Decision --> Review["Review when required"]
    Review --> Desktop["Accessibility / Quartz input"]
    Desktop --> Display
    Decision --> Overlay["Status, animated cursor, or guide pointer"]
```

1. **Session** checks permissions and the model. A short exact app-launch request can take the direct NSWorkspace path. Other requests find the frontmost app and capture its display while excluding Open Skydive’s windows.
2. **DesktopCapture** keeps one latest pixel buffer on a serial queue, up to 8 updates per second. It JPEG-encodes only on request, at a maximum of 1,440 pixels on the long edge.
3. **DesktopAccess** walks a bounded subset of the focused window’s Accessibility tree. Numbered targets belong to one observation. The client also supplies text labels and recent actions to the model.
4. **NamedControl** resolves exact requests against unique Accessibility labels. Apple Vision text recognition can resolve a visible label when the Accessibility tree omits it. The model handles flexible requests and unresolved single-control requests.
5. **Ollama** sends an image and a JSON schema over loopback. The model is kept warm for two minutes and uses a 4,096-token context.
6. **Session** validates the action, checks the frontmost process and target, and requests review when needed. A separate mouse-transparent overlay animates the cursor before an action and highlights the click. Accessibility presses and process-targeted pointer events avoid warping the system cursor. The session marks injected events so its manual-input monitor ignores them. The loop ends on completion, cancellation, repeated actions, or a 14-decision limit.

The app never needs an inbound server, account, API key, Python runtime, or bundled weights. The optional CLI smoke test uses the same loopback model client without screen or input permissions.
