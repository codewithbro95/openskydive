<p align="center">
  <img src="Resources/mark.png" alt="SkyFloe logo" width="170" height="170">
</p>
<h1 align="center">SkyFloe</h1>
<p align="center"><b>Computing at the speed of thought</b></p>
<p align="center">
  <a href="https://github.com/codewithbro95/skyfloe/actions/workflows/ci.yml"><img src="https://github.com/codewithbro95/skyfloe/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
  <a href="https://github.com/codewithbro95/skyfloe/releases"><img src="https://img.shields.io/github/v/release/codewithbro95/skyfloe?color=608fd4&label=release" alt="Latest release"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-608fd4" alt="MIT license"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-102630" alt="macOS 14 or newer">
</p>
<p align="center">
  <b>Think it, say it, done.</b><br>
  An independent, open-source alternative to OpenAI SkyDive.
</p>
<p align="center">
  <a href="#install">Install</a> ·
  <a href="#what-it-does-today">Capabilities</a> ·
  <a href="#architecture">Architecture</a> ·
  <a href="CONTRIBUTING.md">Contribute</a> ·
  <a href="https://github.com/codewithbro95/skyfloe/releases">Releases</a>
</p>

## Meet SkyFloe

SkyFloe is a voice-driven **desktop AI agent for macOS**. Speak a request, see short
replies above your windows, and watch a separate cursor move to controls. It brings
on-device speech, native macOS actions, and optional local vision models together
in a menu bar app built with SwiftUI and AppKit.

Our ambition is natural, real-time interaction between humans, AI, and their
computers: **computing at the speed of thought**. That is a direction, not a latency
claim. Version **0.0.1** is an early release with the capabilities and limits below.

If you are looking for **Open SkyDive**, an **OpenAI SkyDive alternative**, or
**open-source computer use**, SkyFloe takes a local approach to building a
**real-time AI assistant**. It is an independent implementation, **not affiliated
with, endorsed by, or sponsored by OpenAI**. It uses no OpenAI services or models.

## What it does today

| Capability | Implementation |
| --- | --- |
| Spoken requests | On-device speech recognition, silence-based turn detection, live captions, and microphone/channel selection. No wake word is required. |
| Everyday desktop actions | Native app launching, website navigation, Calculator button presses with display verification, and typing into focused editable fields. |
| Find and point | Named controls resolved through Accessibility labels and Apple Vision text recognition; a desktop ring highlights the target. |
| Questions and screen understanding | An optional local Ollama model answers questions and proposes one structured desktop action at a time. |
| Guide and Control modes | Guide explains and points. Control can click, type, scroll, and use a small set of keyboard shortcuts. Some actions require review. |
| Email drafting | Experimental Apple Mail and Gmail flows ask for missing details and request review before Send. |
| Interruption | Global shortcuts and manual mouse or keyboard input can stop further action steps. |

No third-party Swift dependencies. No SkyFloe account, API key, Python runtime, or
bundled model weights. macOS 26+ uses native Liquid Glass and, where matching
speech assets are installed, SpeechAnalyzer. Older systems use the on-device
SFSpeechRecognizer fallback.

## Install

Requires **macOS 14+** and an available on-device speech language. The command
grammar and control labels are currently English. Apple silicon is recommended
for local model use; memory requirements depend on the chosen model.

### Download the app

1. Open [GitHub Releases](https://github.com/codewithbro95/skyfloe/releases/latest).
2. Download `SkyFloe-<version>-macOS-arm64.zip` for **Apple silicon**, or
   `SkyFloe-<version>-macOS-x86_64.zip` for **Intel**.
3. Extract the ZIP, move **SkyFloe.app** to **Applications**, and open it.

The first release is **ad hoc signed, not Developer ID signed or notarized**.
Gatekeeper may block it. After verifying the source and download, follow
[Apple's instructions for opening an app from an unidentified developer](https://support.apple.com/en-us/102445)
using **System Settings → Privacy & Security → Open Anyway**. You can also build
from source. Do not disable Gatekeeper globally.

Each ZIP has a matching `.sha256` file. In the download directory, verify it with:

```sh
shasum -a 256 -c SkyFloe-0.0.1-macOS-arm64.zip.sha256
```

Updates are installed manually from Releases; there is no in-app auto-updater.
When replacing an older development build named Open Skydive, grant permissions
again under the new **SkyFloe** identity.

### Build from source

Requires **Xcode 26+** selected as the active developer directory, including its
macOS SDK and Swift toolchain.

```sh
git clone https://github.com/codewithbro95/skyfloe.git
cd skyfloe
swift test
./Scripts/build-app.sh
open dist/SkyFloe.app
```

The script creates `dist/SkyFloe.app`, an architecture-specific versioned ZIP, and
its checksum. It defaults to your Mac's architecture. Use `BUILD_ARCH=arm64` or
`BUILD_ARCH=x86_64` to cross-compile. Local builds use ad hoc signing by default;
`CODESIGN_IDENTITY` can select an existing signing identity. See
[release maintenance](Docs/releases.md) for what the public pipeline does.

### First run

1. Allow **Microphone** and **Speech Recognition**. The desktop badge shows
   **Listening** when audio is arriving. Speak normally and pause at the end.
2. Open **SkyFloe → Settings** in the menu bar. Enable **Accessibility** for
   desktop control and **Screen Recording** for visual tasks. Restart if macOS
   requests it. Use **Try 5 × 3 in Calculator** to test control without speech or a model.
3. For model-assisted tasks, install [Ollama](https://ollama.com/download/mac).
   In SkyFloe Settings, choose **Open Ollama → Check connection → Download model**,
   or run:

   ```sh
   ollama pull qwen3-vl:2b-instruct
   ```

SkyFloe connects to Ollama on loopback, by default at `127.0.0.1:11434`. Change the
local port and model tag in Settings. Native actions do not need Ollama.

## Try it

| Say | What happens |
| --- | --- |
| “Can you hear me?” | A brief reply appears above your apps. |
| “Open Calculator.” | SkyFloe opens Calculator, showing the destination with its separate cursor. |
| “What's five times three?” | In Basic mode, it presses Calculator's buttons and checks the display. |
| “Go to example dot com in Chrome.” | It activates Chrome and passes it the address. |
| “Point to the Equals button.” | A ring highlights the visible target. |
| “What's on this screen?” | The local vision model inspects a frame from the active display. |
| “Draft an email.” | It asks who to write to and what to say. This flow is experimental. |

**Control** is the default. Choose **Guide** for explanations and pointers only.
At a review prompt, check the selected target and say **“allow once”** or **“skip”**.

| Control | Effect |
| --- | --- |
| “Stop” or “cancel” | Cancel the task and stay available for the next request. |
| “Stop listening”, the square button, or **⇧⌘Esc** | Stop the task, pause the microphone, and clear the conversation. |
| **⇧⌘Space** or the mic button | Toggle listening. |
| Move the mouse, click, scroll, or type | Interrupt further desktop action steps. |

Listening starts at launch by default. Change **Start listening when SkyFloe
launches** in Settings if you prefer manual activation. Nearby speech can trigger
requests and spoken approvals; pause listening when you leave your desk.

## Architecture

```mermaid
flowchart LR
    Voice[On-device speech] --> Session[Session orchestration]
    Screen[ScreenCaptureKit frame] --> Session
    AX[Accessibility tree] --> Session
    Session --> Native[Native actions and named controls]
    Session --> Model[Local Ollama model]
    Model --> Decision[Validated action]
    Native --> Review[Focus checks and review]
    Decision --> Review
    Review --> Input[Accessibility / Quartz input]
    Session --> Overlay[Desktop replies and separate cursor]
```

The app keeps speech recognition separate from desktop execution. Common requests
use native actions. Screen-dependent requests combine a sampled frame and a
bounded Accessibility tree. The model returns one JSON action, which is validated
before execution. The session checks focus and targets between steps and ends on
completion, cancellation, repeated actions, or a 14-decision limit.

See the [architecture guide](Docs/architecture.md) for source responsibilities and
the [research notes](Docs/research.md) for model evaluation context.

## Scope and troubleshooting

- **Early release:** Model-assisted actions can take several seconds or choose the
  wrong control. Keep the target app visible and review actions. Drag gestures and
  general screen drawing are outside this release.
- **Email:** Apple Mail and Gmail require accessible, uniquely labeled compose
  fields. Browser UI changes, multiple drafts, or an inaccessible editor can
  interrupt the flow.
- **Microphone:** Open **Settings → Voice and control** and watch the input meter.
  Select a microphone and channel without changing system sound settings. Vocaster
  One/Two defaults to the host microphone on channel 5; other devices start on
  channel 1. Avoid loopback channels carrying computer playback.
- **Captions:** Toggle **Show live captions on the desktop** to hide them, including
  before screen sharing. Commands still work with captions hidden.
- **Permissions after rebuilding:** Ad hoc builds can invalidate macOS permission
  grants. Re-enable SkyFloe in Privacy & Security if controls stop working.
- **Isolate a problem:** Try “Can you hear me?” first, then Calculator, then a
  screen question. These check speech, Accessibility, and the model separately.

## Privacy and security

Speech recognition runs on-device. SkyFloe holds audio buffers, screen frames,
and conversation history in memory, and saves preferences locally. The model
client accepts only local Ollama connections and rejects redirects and cloud model
tags. Ollama's model cache and logs, model downloads, browsers, and mail clients
have their own network and storage behavior.

Desktop permissions are powerful, and review heuristics cannot predict every
application side effect. Read [SECURITY.md](SECURITY.md) for boundaries and private
vulnerability reporting.

## Contributing

Bug reports, focused fixes, accessibility improvements, and reproducible model
evaluations are welcome. Read [CONTRIBUTING.md](CONTRIBUTING.md), run `swift test`,
and explain the observed behavior and validation in your pull request. Use dummy
data for screenshots, email fixtures, and logs.

[Changelog](CHANGELOG.md) · [Release process](Docs/releases.md) ·
[Brand guide](Docs/brand.md) · [Report a bug](https://github.com/codewithbro95/skyfloe/issues/new/choose)

## The name

**Sky** represents freedom and limitless possibilities. **Floe**, pronounced
“flow”, represents fluid, continuous, effortless interaction. Together, SkyFloe
names the experience we want to build.

## License and independence

SkyFloe is [MIT licensed](LICENSE). Ollama and model
weights have their own licenses. OpenAI and SkyDive are names of their respective
owners, used only to describe project positioning. SkyFloe is an independent
open-source project and has no affiliation with OpenAI.
