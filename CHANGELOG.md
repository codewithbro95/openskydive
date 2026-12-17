# Changelog

User-facing changes are recorded here. SkyFloe uses `MAJOR.MINOR.PATCH` versions;
0.x releases are early development releases and may change behavior between updates.

## Unreleased

- Added local and hosted model selection, Keychain credentials, connection tests, model discovery and an OpenAI-compatible custom endpoint. Remote screenshots require opt-in.
- Added a live Codex model list, cached fallback and per-model reasoning effort options.
- Added on-device Whisper streaming with Small English, Base English and Large v3 Turbo, plus Apple Speech.
- Added a click-through canvas for model-generated sketches, diagram revisions and screen annotations.
- Local rebuilds reuse an available Apple Development signing identity to keep macOS permission grants stable.
- Rebuilt Settings with AppKit, native glass controls, five sidebar sections, and support for light and dark appearances.
- Normal mouse movement no longer prompts for takeover. Shake the pointer rapidly to stop control.
- Common greetings reply locally. Conversation defaults to text only and screen questions use a separate answer format.
- Added per-action model responses, plan and verification logs, target identity checks and a second label check for text matches.
- Expanded spoken app lookup and verified activation. Replaced the fixed Calculator sequence with model-selected keypad controls and display feedback.
- Launch and navigation clauses can start during speech. Follow-ups queue in order. Browser searches use the current tab and page search field.
- Control performs requested actions directly, including explicit email sends. Guide remains read-only.

## [0.0.2] — 2026-12-15

- Added a movable debug panel with copyable Ollama requests, model output, elapsed time, actions, and errors. It starts enabled in local development builds and disabled in CI packages.
- Ordinary mouse movement pauses desktop input and asks whether to take over. Say “no” to continue. A quick back-and-forth shake still stops the task.
- Added three voice pickup settings and filtered low-level audio before recognition. The filter cannot authenticate speakers.
- Updated the cursor with a black fill, white outline and blue glow. The badge now pulses white and distinguishes thinking from acting.
- SkyFloe cross-checks the model’s first click or pointer target against unique, explicitly requested Accessibility labels.

## [0.0.1] — 2026-12-15

First public release of SkyFloe: an independent, open-source macOS desktop AI agent.

### Included

- Voice-driven menu bar app with on-device speech recognition, microphone/channel selection, input metering, and optional live captions.
- Desktop status and replies, a separate animated cursor, and Guide and Control modes.
- Native app launching, website navigation, Calculator operations, and focused-field typing.
- Named-control targeting through macOS Accessibility and text recognition.
- Optional local Ollama integration for questions, screen understanding, and structured desktop actions.
- Experimental Apple Mail and Gmail drafting with a review before sending.
- Keyboard and manual-input interruption, target/focus checks, and per-action review when required.
- Versioned Apple silicon and Intel macOS downloads with SHA-256 checksums, published through GitHub Actions.

### Installation and limitations

Download the `arm64` ZIP for Apple silicon or `x86_64` ZIP for Intel. Extract
`SkyFloe.app` and move it to Applications. Requires macOS 14 or newer. Model-assisted
requests also require a local Ollama installation and a compatible model.

These builds are ad hoc signed, **not Developer ID signed or notarized**. macOS
Gatekeeper may block the first launch; see the installation section in the README.
The command grammar is currently English. Model-assisted actions can select the
wrong control. Mail drafting depends on accessible fields and is experimental.
There is no in-app auto-updater; install later releases from GitHub Releases.

SkyFloe is independent and is not affiliated with, endorsed by, or sponsored by OpenAI.
