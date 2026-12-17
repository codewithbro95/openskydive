# Security

SkyFloe is a local-first desktop agent with the macOS permissions you grant. Screen observations can contain untrusted text and sensitive content. Give the app access only while you intend to use it and keep private material off the selected display.

The microphone starts at launch by default. There is no speaker authentication or wake word. Nearby audio can trigger actions. Live captions are on by default and can appear during screen sharing. Hide them from Settings before sharing sensitive material. Pause listening with the square button or Shift–Command–Escape when you leave your desk. Use the launch preference in Settings to start paused.

The debug panel retains up to 100 entries in memory, including commands, model requests, accessible screen labels, and replies. It omits screenshot bytes and masks some common secret formats. Sensitive content can still appear in the panel or clipboard. Closing the panel keeps logging active. Disable **Debug mode** in Settings to clear the history and stop recording. Local development builds default to enabled, and public CI builds default to disabled.

Guide mode cannot inject inputs. Control acts directly without a confirmation step, including for spoken requests to send email. It checks foreground focus and targets with Accessibility and halts on detected secure fields. The model can misunderstand a request. Cancellation cannot reverse an action your target app has already received. The global shortcut and overlay stop future steps.

Model inference defaults to Ollama on loopback. Ollama remote entries and cloud tags are rejected. LM Studio also connects over loopback. Use only trusted local servers and models. For an offline-oriented Ollama setup use `OLLAMA_NO_CLOUD=1`. Whisper and Apple speech recognition run on this Mac. Selecting a missing Whisper model downloads its weights from Hugging Face and checks the expected SHA-256 digest before installation. The audio buffer stays in memory. Transcripts can appear in the debug log and flow to the selected provider.

Drawing requests use validated vector marks and text. Screen annotations require a screenshot. The click-through drawing panel cannot inject input or execute a model-supplied script.

Selecting a hosted service, a custom endpoint or Codex can send transcripts, conversation context, app names, UI labels and recent actions to that provider. Screenshot sharing for those choices defaults to off. Enabling it can expose a whole display, including unrelated windows. Blocking screenshots still permits text context. The app does not automatically fail over to another service. The connection test uses synthetic text and may incur charges.

Model API clients use ephemeral sessions, reject redirects, and require HTTPS outside loopback. API keys are stored in macOS Keychain per provider and base URL. Provider settings, including the base URL and model ID, are stored in preferences. Never place secrets in those fields. Service providers, downloads, local engines and target apps have their own network and retention policies.

Codex uses the selected CLI executable, its login and an ephemeral read-only session. Only point it at a trusted installation. The app creates a private temporary directory for the schema, optional screenshot and reply, and removes it when the invocation finishes. A crash or forced termination may leave temporary files. CLI diagnostics, account policies and provider-side retention are outside SkyFloe’s control.

Report vulnerabilities through [GitHub private vulnerability reporting](https://github.com/codewithbro95/skyfloe/security/advisories/new). Include the affected version or commit, expected behavior, and a minimal reproduction with dummy data. Keep real screen captures, private text, and credentials out of reports. Do not post unpatched vulnerabilities in public issues.

## Supported versions

Security fixes target the latest published release. During 0.x development, update
to the latest version before reporting a problem. There is no guaranteed response
time; this is an independent open-source project.
