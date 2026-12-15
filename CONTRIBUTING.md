# Contributing to SkyFloe

Use Xcode 26 or newer. Open `Package.swift` in Xcode for editing, or use the Swift CLI. Run the packaged app for microphone and desktop permission flows so macOS can identify it by its bundle ID.

```sh
swift test
./Scripts/build-app.sh
open "dist/SkyFloe.app"
```

## Testing

- **Unit tests** cover decisions, coordinates on secondary displays, spoken requests, speech pauses, arithmetic, email follow-ups, review rules, and model tag validation.
- **Model smoke test** exercises short text answers, actual image grounding, and the action schema. Start a local Ollama server with the default model installed, then run `SKYFLOE_SMOKE_PORT=11434 swift test --filter ModelSmokeTests`.
- **Mac desktop check** starts with only the menu item and listening badge visible. Use Settings to try 5 × 3 in Calculator. Check that the pointer reaches each button, the display reads 15, and the note agrees. Repeat by voice, point at Equals in Guide, and interrupt a run with **Shift–Command–Escape**. Test with Reduce Motion on and off.
- **Email checks** use a disposable account. Test missing recipient and message, changed focus, duplicate fields, and skipping the send review. Keep real addresses out of fixtures.

When changing the model or quantization, record the tag, platform, macOS version, cold and warm latency, target accuracy, completed tasks, and any interactive approvals. Small changes to the prompt can change coordinate conventions or action schemas.

### Reproduce the speech test

On macOS 26+ with the English (US) speech model installed, create a synthetic clip and run the test below. It puts the phrase on channel 5 of simulated 48 kHz, 10-channel audio and runs two turns through the on-device recognizer. It never opens the mic or posts desktop events.

```sh
fixture="$(mktemp -d)/calculator.aiff"
say -v Samantha -o "$fixture" "Can you calculate what is five times three?"
SKYFLOE_SPEECH_FIXTURE="$fixture" swift test --filter SpeechTests
```

## Pull requests

Explain the observed behavior, the desired change, and how you tested it. If you change capture or input, show what happens when focus changes, permissions are missing, or a run is cancelled. Use a disposable document or test fixture in screenshots and logs. See [SECURITY.md](SECURITY.md) before sharing vulnerability details.

## Release changes

Use the SkyFloe name for UI and code references, and keep capability descriptions
tied to the implementation. Follow [the brand guide](Docs/brand.md). User-facing
changes should include a changelog entry. Maintainers publish version tags using
the [release process](Docs/releases.md); merging a PR does not publish an app.
