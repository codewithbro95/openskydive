<p align="center">
  <img src="Resources/mark.png" alt="Open Skydive logo" width="100" height="100">
</p>
<h1 align="center">Open Skydive</h1>
<p align="center">Operate your Mac by voice or text with a local vision model.</p>
<p align="center">
  <a href="#quickstart">Quickstart</a> ·
  <a href="#try-it">Try it</a> ·
  <a href="Docs/architecture.md">Architecture</a> ·
  <a href="CONTRIBUTING.md">Contribute</a> ·
  <a href="LICENSE">MIT license</a>
</p>

Open Skydive is an independent, open-source take on [OpenAI Skydive](https://openai.com/index/meet-skydive/). It uses SwiftUI, native Liquid Glass controls on macOS 26 and later, and a 1.9 GB vision model served by Ollama on your Mac.

- **Guide** points to a visible control or explains what’s on your screen.
- **Control** opens apps, clicks, scrolls, types, and presses supported shortcuts. A separate cyan cursor glides to targets and pulses as it clicks. The desktop overlay shows progress and pauses for review of sensitive or uncertain actions.
- **Voice** transcribes a request with Apple Speech on-device. Edit the transcript or run it when you’re ready.
- **Takeover** lets you stop the run from the overlay or with **Shift–Command–Escape**. Manual mouse and keyboard input also interrupts a running session.

## Quickstart

Requires macOS 14 or later and [Ollama](https://ollama.com/download/mac). Apple silicon is recommended. Building from source requires Xcode 26 or later with its command-line tools selected.

1. Build and open the app from this checkout.

   ```sh
   ./Scripts/build-app.sh
   open "dist/Open Skydive.app"
   ```

2. Open **Setup**, start Ollama, then select **Check connection** and **Download model**. The terminal equivalent is `ollama pull qwen3-vl:2b-instruct` with Ollama running.
3. Allow **Screen Recording** for Guide. Also allow **Accessibility** for Control and richer target labels. Restart the app if macOS asks. The microphone and Speech Recognition prompts appear on first dictation.

The build script also produces `dist/Open-Skydive-macOS.zip`. It uses ad hoc signing by default for local development. Set `CODESIGN_IDENTITY` to use your own signing identity.

## Try it

| Mode | Request |
| --- | --- |
| Control | **Open Calculator.** This built-in route works without a model or capture permissions. |
| Guide | With Calculator open, ask **Point to the Equals button.** |
| Control | With Calculator open, ask **Click All Clear, then click 7, then click Multiply, then click 8, then click Equals.** |
| Voice | Press **Command–D**, dictate a request, select the microphone again, then select **Run**. |

**Shift–Command–Space** opens the console. **Command–Return** runs the current request. For screen-aware requests, bring the target app to the front before opening the console. Keep that app visible while the agent works.

## Model and scope

The default is [Qwen3-VL-2B-Instruct](https://huggingface.co/Qwen/Qwen3-VL-2B-Instruct), packaged as [`qwen3-vl:2b-instruct`](https://ollama.com/library/qwen3-vl:2b-instruct). Setup accepts a different locally installed Ollama vision model. The [research notes](Docs/research.md) explain the model choice, alternatives, and the role of JEPA.

ScreenCaptureKit maintains the latest frame during a run. Exact named-control requests can resolve directly against Accessibility or Apple Vision text recognition. The model receives one sampled image and a bounded set of accessible labels when the request needs inference. Audio becomes text before inference. Open Skydive currently works best with short tasks on one visible display. It supports point markers and status text. Co-streamed audio and video tokens, general drawing, drag gestures, and frontier-model speed and reliability are outside the current release.

## Privacy and control

Open Skydive sends observations to Ollama on `127.0.0.1`, clears captured frames when a run ends, and keeps activity in memory. It never writes screenshots, microphone audio, or the activity log to disk. The app expects an Ollama server you control. See the [security notes](SECURITY.md) for what the approval rules cover and where they can fall short.

## Contributing

Run `swift test` before opening a change. [CONTRIBUTING.md](CONTRIBUTING.md) covers the test model, manual desktop checks, and how to add model support. The app source and original icon are available under the [MIT license](LICENSE). Model weights and Ollama have their own licenses.

Open Skydive is a community project and is unaffiliated with OpenAI.
