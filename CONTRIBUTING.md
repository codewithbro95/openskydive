# Contributing to Open Skydive

Use Xcode 26 or newer. Open `Package.swift` in Xcode for editing, or use the Swift CLI. Run the packaged app for microphone and desktop permission flows so macOS can identify it by its bundle ID.

```sh
swift test
./Scripts/build-app.sh
open "dist/Open Skydive.app"
```

## Testing

- **Unit tests** cover decisions, coordinates on secondary displays, spoken requests, speech pauses, arithmetic, email follow-ups, review rules, and model tag validation.
- **Model smoke test** exercises short text answers, actual image grounding, and the action schema. Start a local Ollama server with the default model installed, then run `SKYDIVE_SMOKE_PORT=11434 swift test --filter ModelSmokeTests`.
- **Mac desktop check** starts with only the menu item and listening badge visible. Use Settings to try 5 × 3 in Calculator. Check that the pointer reaches each button, the display reads 15, and the note agrees. Repeat by voice, point at Equals in Guide, and interrupt a run with **Shift–Command–Escape**. Test with Reduce Motion on and off.
- **Email checks** use a disposable account. Test missing recipient and message, changed focus, duplicate fields, and skipping the send review. Keep real addresses out of fixtures.

When changing the model or quantization, record the tag, platform, macOS version, cold and warm latency, target accuracy, completed tasks, and any interactive approvals. Small changes to the prompt can change coordinate conventions or action schemas.

## Pull requests

Explain the observed behavior, the desired change, and how you tested it. If you change capture or input, show what happens when focus changes, permissions are missing, or a run is cancelled. Use a disposable document or test fixture in screenshots and logs. See [SECURITY.md](SECURITY.md) before sharing vulnerability details.
