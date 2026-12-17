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
on-device speech, native macOS actions, and your choice of local or hosted models together
in a menu bar app built with SwiftUI and AppKit.

Our ambition is natural, real-time interaction between humans, AI, and their
computers: **computing at the speed of thought**. That is a direction, not a latency
claim. SkyFloe is in early development. The capabilities and limits below describe this checkout.

If you are looking for **Open SkyDive**, an **OpenAI SkyDive alternative**, or
**open-source computer use**, SkyFloe takes a local approach to building a
**real-time AI assistant**. It is an independent implementation, **not affiliated
with, endorsed by, or sponsored by OpenAI**. Ollama is the default. OpenAI and other hosted services are optional.

## What it does today

| Capability | Implementation |
| --- | --- |
| Spoken requests | On-device Whisper or Apple Speech, progressive command detection, live captions, and microphone/channel selection. No wake word is required. |
| Everyday desktop actions | Native app launching, current-tab navigation, in-page search, model-selected button sequences with display verification, and typing into focused editable fields. |
| Find and point | Named controls resolved through Accessibility labels and Apple Vision text recognition; a desktop ring highlights the target. |
| Questions and screen understanding | Your chosen model answers questions and proposes one structured desktop action at a time. See [model setup](Docs/providers.md). |
| Drawing | Ask for a sketch, diagram, labels or a screen annotation. The transparent canvas lets you keep using the apps underneath. |
| Guide and Control modes | Guide explains and points. Control can click, type, scroll, and use a small set of keyboard shortcuts. Requested actions run directly. |
| Email drafting | Experimental Apple Mail and Gmail flows ask for missing details. Explicit send requests send directly when the address and message are available. |
| Interruption | Move the pointer freely. A fast shake stops desktop control immediately. |

The default local setup needs no account or API key. SkyFloe links the
[whisper.cpp runtime](https://github.com/ggml-org/whisper.cpp/releases/tag/b5907)
and downloads model weights separately. macOS 26+ uses native Liquid Glass controls.

## Install

Requires **macOS 14+** and a Whisper model or an available Apple speech language. The command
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

Each ZIP has a matching `.sha256` file. To verify the download, substitute the version and architecture you downloaded in the following command.

```sh
shasum -a 256 -c SkyFloe-0.0.2-macOS-arm64.zip.sha256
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
`BUILD_ARCH=x86_64` to cross-compile. For local builds the script reuses an Apple Development
identity when available and stores its fingerprint in `dist/.development-identity`.
You can set `CODESIGN_IDENTITY` explicitly. Without an identity the script warns and uses ad hoc signing. See
[release maintenance](Docs/releases.md) for what the public pipeline does.

### First run

1. Allow **Microphone** and choose **Settings → Voice → Transcription**. Apple Speech also needs **Speech Recognition** access. The badge shows **Listening** when audio is arriving.
2. Open **SkyFloe → Settings → Privacy** in the menu bar. Enable **Accessibility** for
   desktop control and **Screen Recording** for visual tasks. Restart if macOS
   requests it. The **General** pane includes a Calculator test for desktop control without speech.
3. Open **Models** to choose a provider. For the default setup, install [Ollama](https://ollama.com/download/mac).
   Choose **Open Ollama** and **Download Model** if the model is missing. You can also run

   ```sh
   ollama pull qwen3-vl:2b-instruct
   ```

SkyFloe connects to Ollama on loopback, by default at `127.0.0.1:11434`. Change the
local port and model tag in Settings. Native actions do not need Ollama.

### Choose a transcription model

Under **Settings → Voice → Transcription**, choose a model to download and use it. SkyFloe verifies the file before switching. The models run on this Mac, independently of your selected chat provider.

| Engine | Download | Best fit |
| --- | ---: | --- |
| Whisper Small English | 190 MB | Recommended balance for English speech |
| Whisper Base English | 60 MB | Lower latency and memory use |
| Whisper Large v3 Turbo | 574 MB | Multilingual speech with more compute |
| Apple Speech | System assets | On-device fallback when no Whisper model is installed |

SkyFloe remembers your selection. With no saved choice, it prefers Small when installed.
Only one Whisper model is loaded at a time. Files live under `~/Library/Application Support/SkyFloe/Speech/`. To remove an unused model, quit SkyFloe and delete its file there. For long instructions, pause between phrases before reaching 28 seconds.

### Choose a provider

**Models** supports Ollama, LM Studio, OpenAI API, ChatGPT via Codex CLI,
Anthropic, OpenRouter and OpenAI-compatible servers. Refresh the model list
or enter a model ID, select **Test Connection**, then **Use Model**.
The test uses synthetic text. For remote visual control, choose a vision model
and explicitly enable **Share screen images**. See the [provider guide](Docs/providers.md)
for credentials, server URLs, supported formats and privacy details.

## Try it

| Say | What happens |
| --- | --- |
| “Hey, how you doing?” | A local greeting appears without using the screen or the model. Other conversation uses text only. |
| “Can you hear me?” | A brief reply appears above your apps. |
| “Open Calculator.” | SkyFloe opens Calculator, showing the destination with its separate cursor. |
| “What's five times three?” | The model plans the operation from visible buttons. SkyFloe reads the resulting display. |
| “Open Safari, go to YouTube and search for piano lessons.” | SkyFloe opens the browser, navigates in the current tab and looks for the search field inside the page. |
| “Go to example dot com in Chrome.” | It activates Chrome and passes it the address. |
| “Point to the Equals button.” | A ring highlights the visible target. |
| “What's on this screen?” | The selected vision model inspects a frame from the active display. |
| “Draw a diagram of the water cycle.” | SkyFloe creates a sketch without looking at your screen. Say “Add a label to it” to revise it. |
| “Circle the Save button.” | A vision model draws over the current display without clicking. Say “Clear canvas” to dismiss the sketch. |
| “Draft an email.” | It asks who to write to and what to say. This flow is experimental. |

**Control** is the default. Choose **Guide** for explanations and pointers only.
SkyFloe can start a complete launch or navigation clause while you continue
speaking. Subsequent requests wait in order. Say “stop” to cancel the current
task and discard queued commands. If a target is ambiguous, SkyFloe may ask which one you mean.

| Control | Effect |
| --- | --- |
| “Stop” or “cancel” | Cancel the task and stay available for the next request. |
| “Stop listening”, the square button, or **⇧⌘Esc** | Stop the task, pause the microphone, and clear the conversation. |
| **⇧⌘Space** or the mic button | Toggle listening. |
| Move the mouse normally | SkyFloe continues without asking you to take over. |
| Quickly shake the mouse back and forth, click, scroll, or press a key | Stop desktop control immediately. |

Listening starts at launch by default. Change **Settings → General → Listen when SkyFloe launches** if you prefer manual activation. Nearby speech can trigger
requests; pause listening when you leave your desk.

## See what SkyFloe is doing

**Checking** appears while SkyFloe looks up a model or reads the desktop.
**Thinking** means a model request is in progress. **Acting** appears for
desktop actions and **Waiting** for a requested delay. SkyFloe checks focus and the target again before sending input.

Open **Settings → Developer → Debug mode** for a small, movable log in the
lower-right corner. Local development builds start with this enabled. Public
CI packages start with it disabled. The setting persists across launches.

- **Details** shows a provider-independent preview with the prompt,
  visible controls and response schema. A byte count replaces the screenshot.
- The timer tracks the current call. **Plan** shows the observation, steps and expected result in Details. **Verify** shows what was checked. **Action** identifies the control and location when available.
  Direct app launches and exact named controls can skip model inference. Model plans and actions have separate entries.
- Use **Copy all** or the copy icon on a row. Turn off **Follow** to inspect
  an older event. Close the window and choose **Show Debug Log** in the menu
  bar to reopen it. **Clear** discards the history.
- Turn debug mode off to stop logging and erase the in-memory entries.
  Logs can contain private text. Check them before sharing.

Under **Settings → Voice → Voice pickup**, start with **Nearby**.
Choose **Close** to reject more distant conversation or **Quiet voice** for
a low-level microphone. The filter uses signal strength and background noise.
Another loud voice can still trigger a command.

## Architecture

```mermaid
flowchart LR
    Voice[On-device speech] --> Session[Session orchestration]
    Screen[ScreenCaptureKit frame] --> Session
    AX[Accessibility tree] --> Session
    Session --> Native[Native actions and named controls]
    Session --> Model[Selected model provider]
    Model --> Decision[Validated action]
    Native --> Checks[Focus and target checks]
    Decision --> Checks
    Checks --> Input[Accessibility / Quartz input]
    Session --> Overlay[Desktop replies and separate cursor]
```

The app keeps speech recognition separate from desktop execution. Common requests
use native actions. Screen-dependent requests combine a sampled frame and a
bounded Accessibility tree. The selected model plans ordered goals and selects tools. For screen actions it proposes one structured step with an expected result. Model clicks must identify a numbered control and its label. An exact label found by text recognition is checked again before the click. The session checks focus and targets between steps and ends on
completion, cancellation, repeated actions, or a 14-decision limit.

See the [architecture guide](Docs/architecture.md) for source responsibilities and
the [research notes](Docs/research.md) for model evaluation context.

## Scope and troubleshooting

- **Early release:** Model-assisted actions can take several seconds or choose the
  wrong control. Keep the target app visible and review actions. Sketches use vector shapes and labels. They can be inaccurate and do not track moving windows. Drag gestures are outside this release.
- **Email:** Apple Mail and Gmail require accessible, uniquely labeled compose
  fields. Browser UI changes, multiple drafts, or an inaccessible editor can
  interrupt the flow.
- **Microphone:** Open **Settings → Voice** and watch the input meter.
  Select a microphone and channel without changing system sound settings. Vocaster
  One/Two defaults to the host microphone on channel 5; other devices start on
  channel 1. Avoid loopback channels carrying computer playback.
- **Captions:** Toggle **Live captions** to hide them, including
  before screen sharing. Commands still work with captions hidden.
- **Permissions after rebuilding:** Keep using the same signed app at the same path. A switch from ad hoc signing to a development certificate can require a fresh grant. macOS controls permission renewals. See [Apple’s code signing guide](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements).
- **Isolate a problem:** Try “Can you hear me?” first, then Calculator, then a
  screen question. These check speech, Accessibility, and the model separately.

## Privacy and security

Speech recognition runs on-device. Ollama and LM Studio connect over loopback.
Choosing a remote provider can send transcripts and app context off this Mac.
Sharing screenshots with remote providers, Codex or custom servers is opt-in.
API keys are kept in Keychain. Codex uses its own login and temporary files.
Provider retention and billing terms apply. Read the [provider guide](Docs/providers.md).

Desktop permissions are powerful, and the model cannot predict every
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

SkyFloe is [MIT licensed](LICENSE). See the [Whisper license notices](Resources/Whisper-LICENSE.txt). Ollama and model
weights have their own licenses. OpenAI and SkyDive are names of their respective
owners, used only to describe project positioning. SkyFloe is an independent
open-source project and has no affiliation with OpenAI.
