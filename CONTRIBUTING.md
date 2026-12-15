# Contributing to Open Skydive

Use Xcode 26 or newer. Open `Package.swift` in Xcode for editing, or use the Swift CLI. Run the packaged app for microphone and desktop permission flows so macOS can identify it by its bundle ID.

```sh
swift test
./Scripts/build-app.sh
open "dist/Open Skydive.app"
```

## Testing

- **Unit tests** cover decisions, coordinates on secondary displays, the direct-launch grammar, review rules, and model tag validation.
- **Model smoke test** exercises actual image grounding and the action schema. Start a local Ollama server with the default model installed, then run `SKYDIVE_SMOKE_PORT=11434 swift test --filter ModelSmokeTests`.
- **Mac desktop check** opens Calculator from Control, points to Equals in Guide, runs the five-click Calculator example in Control while watching the cyan cursor, and interrupts a working run with **Shift–Command–Escape**. Check Setup and restart behavior after changing permissions. Test voice with an on-device Speech locale.

When changing the model or quantization, record the tag, platform, macOS version, cold and warm latency, target accuracy, completed tasks, and any interactive approvals. Small changes to the prompt can change coordinate conventions or action schemas.

## Pull requests

Explain the observed behavior, the desired change, and how you tested it. If you change capture or input, show what happens when focus changes, permissions are missing, or a run is cancelled. Use a disposable document or test fixture in screenshots and logs. See [SECURITY.md](SECURITY.md) before sharing vulnerability details.
