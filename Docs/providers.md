# Model providers

Open **SkyFloe → Settings → Models**. The first launch uses Ollama on this Mac. Each provider has separate options. A draft stays inactive until you choose **Use Model**.

1. Choose a provider. Enter the endpoint or port first, then its key if needed.
2. Use the refresh button to load available models, or type the model ID exactly as the service expects. The model list may include text-only or non-chat models.
3. For screen questions and visual control, choose a model with image input. On remote providers, Codex and custom servers, turn on **Share screen images** if you want to send screenshots.
4. Choose **Test Connection**. This sends a short synthetic text request and checks the JSON response. A service may bill for the test. It does not check image support or grant macOS permissions.
5. Choose **Use Model** to apply changed settings. This stops active desktop work and clears queued commands and prior conversational context. **Revert** restores the active profile.

## Setup

| Provider | What to use |
| --- | --- |
| [Ollama](https://docs.ollama.com/capabilities/structured-outputs) | Default port `11434`. Use a local model such as `qwen3-vl:2b-instruct`. For a new tag, apply it and choose **Download Model**. Cloud tags and remote entries are filtered. |
| [LM Studio](https://lmstudio.ai/docs/developer/openai-compat/structured-output) | Start its server, normally on port `1234`. Load a model, refresh the list, and choose its ID. Enter a token if authentication is enabled. |
| [OpenAI API](https://developers.openai.com/api/docs/quickstart) | Enter an OpenAI API key. This uses the Responses API and separate API billing. Pick an image-capable model that supports structured responses. |
| [ChatGPT via Codex CLI](https://developers.openai.com/codex/auth/) | Install a current Codex CLI and run `codex login` in Terminal to sign in with ChatGPT. Choose an available model from the list, leave Model blank for the CLI default, or enter a supported ID. If detection fails, paste the absolute path from `which codex`. The CLI uses its own credentials and account limits. |
| [Anthropic](https://platform.claude.com/docs/en/build-with-claude/structured-outputs) | Enter an Anthropic API key and a Claude model ID. SkyFloe uses Messages with JSON outputs. |
| [OpenRouter](https://openrouter.ai/docs/guides/features/structured-outputs) | Enter your OpenRouter key and the full model slug, including the organization. Check support for structured outputs and image input on your chosen route. |
| OpenAI-compatible server | Point SkyFloe at your server’s Chat Completions base, such as `https://gpu.example.com/v1`. A bearer key is optional. For a local server you can use `http://127.0.0.1:8000/v1`. |

### ChatGPT via Codex CLI

When you select Codex, SkyFloe reads the local model cache and requests the signed-in catalog through [Codex App Server](https://developers.openai.com/codex/app-server/) using `model/list`. This does not start a conversation. If you enter a custom executable path, use the refresh button to query that installation. The dropdown lists visible models only.

Choose a model and check **Reasoning effort**. Selecting **Low** when offered can reduce latency and token use. Options vary by model and account. **Model default** leaves the effort to Codex. Apply changes with **Use Model**.

### Self-hosted models

For a custom service, SkyFloe appends `/models` for discovery and `/chat/completions` for generation. A bare host defaults to `/v1`. A service can omit model discovery if you enter an ID manually. Remote servers must use HTTPS. Use a valid certificate and the final address, with no redirects, query parameters, fragments or embedded credentials.

**Structured outputs** asks the provider to enforce a JSON schema. If a compatible model rejects it, turn this setting off. SkyFloe will include the schema in the prompt and still check the response locally. A model must follow the requested JSON format for desktop control. Text conversation is available without image input.

## Privacy and troubleshooting

- Speech recognition runs on the Mac. Remote inference can send transcripts, previous turns, app names, control labels and recent actions. Image sharing is a separate choice. Each screenshot can include the entire active display. Check **Privacy** for the active provider and permissions.
- Keys are stored in the macOS Keychain per provider and endpoint. Leave the key field blank to reuse a saved key. The trash button removes that credential immediately. Changing a custom address clears a pasted key and resets image sharing.
- The [noninteractive Codex CLI](https://developers.openai.com/codex/noninteractive/) runs once per inference, so it can have higher startup latency. SkyFloe requests read-only, ephemeral execution with tools restricted and no project config. Install the latest CLI if older flags are rejected. Only use a trusted installation.
- A successful text test followed by an image error usually means the selected model or upstream route lacks vision support. A model missing from the list may still work by ID. If the task fails, check **Developer → Show Log** and retry with non-sensitive sample data.
- SkyFloe never automatically switches providers when a request fails. See [Security](../SECURITY.md) for what may be retained.
