# Security

SkyFloe is a local desktop agent with the macOS permissions you grant. Screen observations can contain untrusted text and sensitive content. Give the app access only while you intend to use it and keep private material off the selected display.

The microphone starts at launch by default. There is no speaker authentication or wake word. Nearby audio can trigger actions and spoken approvals. Live captions are on by default and can appear during screen sharing. Hide them from Settings before sharing sensitive material. Pause listening with the square button or Shift–Command–Escape when you leave your desk. Use the launch preference in Settings to start paused.

Guide mode cannot inject inputs. Control verifies the frontmost app and coordinates against Accessibility, asks for review of actions such as coordinate-only or cross-app clicks, and halts on detected secure fields. Review is a conservative heuristic around a small action set. It cannot infer every effect of a click or stop an action your target app has already received. The global shortcut and overlay stop future steps.

The model client only connects to loopback, refuses redirects, and declines cloud tags and remote model entries. Run the local Ollama instance yourself and use `OLLAMA_NO_CLOUD=1` for an offline-oriented setup. Logging and the model cache belong to your Ollama installation. The app itself stores model, port, mode, microphone, channel, caption, language, and launch preferences and keeps run details only in memory.

Report vulnerabilities through [GitHub private vulnerability reporting](https://github.com/codewithbro95/skyfloe/security/advisories/new). Include the affected version or commit, expected behavior, and a minimal reproduction with dummy data. Keep real screen captures, private text, and credentials out of reports. Do not post unpatched vulnerabilities in public issues.

## Supported versions

Security fixes target the latest published release. During 0.x development, update
to the latest version before reporting a problem. There is no guaranteed response
time; this is an independent open-source project.
