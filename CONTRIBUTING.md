# Contributing to SkyFloe

Use Xcode 26 or newer. Open `Package.swift` in Xcode for editing, or use the Swift CLI. Run the packaged app for microphone and desktop permission flows so macOS can identify it by its bundle ID.

```sh
swift test
./Scripts/build-app.sh
open "dist/SkyFloe.app"
```

Set `SKYFLOE_DEVELOPMENT=0` when running the build script to package a local build with the same initial debug preference as CI. A previously saved preference takes precedence.

## Testing

- **Unit tests** cover decisions, coordinates on secondary displays, spoken requests, speech pauses, ordered plans, email follow-ups, page search, and model tag validation.
- **Model smoke test** exercises short text answers, actual image grounding, and the action schema. Start a local Ollama server with the default model installed, then run `SKYFLOE_SMOKE_PORT=11434 swift test --filter ModelSmokeTests`.
- **Provider tests** use URLProtocol fixtures and a temporary CLI stand-in. For a live local Chat Completions check, run `SKYFLOE_COMPATIBLE_PORT=11434 swift test --filter testCompatibleLocalServer` against Ollama. Override `SKYFLOE_COMPATIBLE_MODEL` for another local vision model.
- **Mac desktop check** starts with the menu item, listening badge and development log visible. Close and reopen the log from the menu bar. During a task, verify that normal mouse movement does not pause work, then test a rapid shake on a separate run. Use Settings to try 5 × 3 in Calculator. Check that the pointer reaches each button, the display reads 15, and the note agrees. Repeat by voice, point at Equals in Guide, and interrupt a run with **Shift–Command–Escape**. Test with Reduce Motion on and off.
- **Email checks** use a disposable account. Test missing recipient and message, changed focus, duplicate fields, and distinguishing draft-only requests from explicit sends. Keep real addresses out of fixtures.

When changing the model or quantization, record the tag, platform, macOS version, cold and warm latency, target accuracy, completed tasks, and any interactive approvals. Small changes to the prompt can change coordinate conventions or action schemas.

### Reproduce the speech test

On macOS 26+ with the English (US) speech model installed, create a synthetic clip and run the test below. It puts the phrase on channel 5 of simulated 48 kHz, 10-channel audio and runs a quiet copy followed by two normal turns through the on-device recognizer. The quiet copy should produce no caption or command. It never opens the mic or posts desktop events.

```sh
fixture="$(mktemp -d)/calculator.aiff"
say -v Samantha -o "$fixture" "Can you calculate what is five times three?"
SKYFLOE_SPEECH_FIXTURE="$fixture" swift test --filter SpeechTests
```

For Whisper, install all three models in **Voice**. In the same shell as the previous fixture, run the following tests. They compare three synthetic clips, then stream a multi-step command in real time, check partial results and verify that silence and stopped streams produce no commands.

```sh
navigation="$(mktemp -d)/navigation.aiff"
settings="$(mktemp -d)/settings.aiff"
say -v Samantha -o "$navigation" "Open Safari, go to YouTube and search for piano lessons."
say -v Samantha -o "$settings" "Could you open System Settings and show me the microphone permissions?"
SKYFLOE_SPEECH_FIXTURE="$fixture" SKYFLOE_SPEECH_NAVIGATION="$navigation" SKYFLOE_SPEECH_SETTINGS="$settings" swift test --filter WhisperTests
```

Set `SKYFLOE_CODEX_CATALOG=1` for a live Codex catalog check. Set `SKYFLOE_SMOKE_PORT=11434` for the local drawing test in `SketchTests`. When developing on a volume without symlinks, pass `--scratch-path "$HOME/Library/Caches/SkyFloe/tests"` to SwiftPM.

## Pull requests

Explain the observed behavior, the desired change, and how you tested it. If you change capture or input, show what happens when focus changes, permissions are missing, or a run is cancelled. Use a disposable document or test fixture in screenshots and logs. See [SECURITY.md](SECURITY.md) before sharing vulnerability details.

## Release changes

Use the SkyFloe name for UI and code references, and keep capability descriptions
tied to the implementation. Follow [the brand guide](Docs/brand.md). User-facing
changes should include a changelog entry. Maintainers publish version tags using
the [release process](Docs/releases.md); merging a PR does not publish an app.
