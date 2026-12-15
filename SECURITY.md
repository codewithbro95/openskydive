# Security

Open Skydive is a local desktop agent with the macOS permissions you grant. Screen observations can contain untrusted text and sensitive content. Give the app access only while you intend to use it and keep private material off the selected display.

The microphone starts at launch by default. There is no speaker authentication or wake word. Nearby audio can trigger actions and spoken approvals. Pause listening with the square button or Shift–Command–Escape when you leave your desk. Use the launch preference in Settings to start paused.

Guide mode cannot inject inputs. Control verifies the frontmost app and coordinates against Accessibility, asks for review of actions such as coordinate-only or cross-app clicks, and halts on detected secure fields. Review is a conservative heuristic around a small action set. It cannot infer every effect of a click or stop an action your target app has already received. The global shortcut and overlay stop future steps.

The model client only connects to loopback, refuses redirects, and declines cloud tags and remote model entries. Run the local Ollama instance yourself and use `OLLAMA_NO_CLOUD=1` for an offline-oriented setup. Logging and the model cache belong to your Ollama installation. The app itself stores model, port, mode, language, and launch preferences and keeps run details only in memory.

Use the repository host’s private vulnerability disclosure channel if the project is published there. Include the affected commit, expected behavior, and a minimal reproduction with dummy data. Keep real screen captures, private text, and credentials out of reports.
