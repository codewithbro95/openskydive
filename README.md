<p align="center">
  <img src="Resources/mark.png" alt="Open Skydive logo" width="100" height="100">
</p>
<h1 align="center">Open Skydive</h1>
<p align="center">Speak a request. Watch it happen on your Mac.</p>
<p align="center">
  <a href="#quickstart">Quickstart</a> ·
  <a href="#try-it">Try it</a> ·
  <a href="Docs/architecture.md">Architecture</a> ·
  <a href="CONTRIBUTING.md">Contribute</a> ·
  <a href="LICENSE">MIT license</a>
</p>

Open Skydive is a voice-controlled macOS menu bar app. A small badge listens above your windows, a separate cursor travels to controls, and short replies appear directly on the desktop. Settings is the only regular window.

Built in SwiftUI and AppKit with native Liquid Glass on macOS 26+. No third-party Swift dependencies. Speech recognition runs on-device. Common actions use macOS APIs directly. For open-ended questions and screen understanding, connect a local vision model.

## Quickstart

Requires macOS 14+, an on-device Speech language, and Xcode 26+ to build. Apple silicon is recommended. The command grammar and control labels are currently English.

1. Build and launch from this checkout.

   ```sh
   ./Scripts/build-app.sh
   open "dist/Open Skydive.app"
   ```

2. Allow **Microphone** and **Speech Recognition**. The badge shows **Listening** once the microphone is active. Speak normally and pause at the end. There’s no wake word or Run button.
3. Choose **Open Skydive → Settings** in the menu bar. Enable **Accessibility** for desktop control and **Screen Recording** for visual tasks. Restart if macOS asks. Try **5 × 3 in Calculator** to check control without speech or a model.
4. For model-assisted tasks, install [Ollama](https://ollama.com/download/mac), then use **Open Ollama → Check connection → Download model**. The default download is 1.9 GB. With an existing Ollama server, run `ollama pull qwen3-vl:2b-instruct`.

The build produces a local app and `dist/Open-Skydive-macOS.zip`. Ad hoc signing is the default. macOS can invalidate permissions after a rebuild even if the old switches still appear on. Set `CODESIGN_IDENTITY` to a consistent signing identity if available.

## Try it

| Say | What happens |
| --- | --- |
| “Can you hear me?” | A brief reply appears above your apps. |
| “Open Calculator.” | The cursor travels to the visible Dock icon or a temporary launch tile. |
| “What’s five times three?” | In Basic mode, the agent presses Calculator’s buttons and checks its display before showing the answer. |
| “Go to example dot com in Chrome.” | Open Skydive activates Chrome and passes it the address. |
| “Point to the Equals button.” | A ring highlights the visible target. |
| “What’s on this screen?” | The local vision model inspects the active display. |
| “Draft an email.” | The app asks who to write to, then what to say. Drafting is experimental and depends on accessible compose fields. |

**Control** is the default. **Guide** permits explanations and pointers only. When asked to review, check the selected target and say **“allow once”** or **“skip”**. The email flow asks before pressing Send.

| Control | Effect |
| --- | --- |
| “Stop” or “cancel” | Cancel the task and stay available for the next request. |
| “Stop listening”, the square button, or **⇧⌘Esc** | Stop the task, pause the microphone, and clear the conversation. |
| **⇧⌘Space** or the mic button | Toggle listening. |

You can also interrupt a desktop action by moving your mouse, clicking, scrolling, or typing. Turn off **Start listening when Open Skydive launches** in Settings if you prefer manual activation.

## Model and scope

[Qwen3-VL-2B-Instruct](https://huggingface.co/Qwen/Qwen3-VL-2B-Instruct) runs through [Ollama](https://ollama.com/library/qwen3-vl:2b-instruct) on loopback. Change the model tag or port in Settings. See the [research notes](Docs/research.md) for alternatives, JEPA, and the original [OpenAI Skydive](https://openai.com/index/meet-skydive/) reference.

Native actions work best with unambiguous English labels. The model samples desktop frames between actions and may take several seconds or choose the wrong control. Keep the target app visible. Email supports Apple Mail and Gmail when the browser exposes a verified Gmail document and uniquely labeled fields. UI changes, multiple drafts, or an inaccessible text editor can interrupt the flow. Drag gestures and general screen drawing are outside this release.

## Privacy and control

While listening, nearby speech can trigger requests. Pause in shared spaces. Audio, screen frames, and conversation history stay in memory in Open Skydive. Websites, mail clients, model downloads, and your Ollama installation have their own network and storage behavior. Read [SECURITY.md](SECURITY.md) before granting desktop access.

## Contributing

Run `swift test` before submitting changes. [CONTRIBUTING.md](CONTRIBUTING.md) covers model tests, desktop checks, and pull requests. The app and original icon are [MIT licensed](LICENSE). Model weights and Ollama have their own licenses.

Open Skydive is an independent project unaffiliated with OpenAI.
