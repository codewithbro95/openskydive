# Changelog

User-facing changes are recorded here. SkyFloe uses `MAJOR.MINOR.PATCH` versions;
0.x releases are early development releases and may change behavior between updates.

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
