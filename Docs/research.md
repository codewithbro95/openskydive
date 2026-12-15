# Product and model research

## What Skydive does

OpenAI’s macOS app takes spoken or typed requests, observes the desktop while actions run, and clicks, types, or navigates. Users can redirect it while it works, see text and annotation overlays, and stop it or take control. The original implementation passes a continuous desktop video feed and streaming audio tokens to GPT‑6.1 Terra. OpenAI also describes separate low-latency monitoring and approval components. [Product announcement](https://openai.com/index/meet-skydive/) · [Mac usage guide](https://help.openai.com/en/articles/20001745-using-skydive-on-your-mac) · [System card appendix](https://deploymentsafety.openai.com/gpt-6-1-terra/skydive#10-1-introducing-skydive)

Open Skydive keeps a local capture running during screen-dependent tasks, samples the newest frame for each decision, and transcribes the microphone independently. Native Accessibility avoids asking the model to infer pixel positions for many controls. Replacing the cloud stack with these pieces makes deployment practical on one Mac. The product’s internal training data, model stack, safety systems, and reported performance are outside the scope of this implementation.

## Model selection

| Model | Role in this project | Source |
| --- | --- | --- |
| **Qwen3-VL-2B-Instruct**, Apache-2.0 | Default. 1.9 GB in Ollama’s Q4_K_M package. It handles screenshots, language instructions, and the structured response contract with one model. | [Model card](https://huggingface.co/Qwen/Qwen3-VL-2B-Instruct) · [Ollama package](https://ollama.com/library/qwen3-vl:2b-instruct) |
| **Qwen3.5-2B**, Apache-2.0 | General vision and language alternative. The displayed default Ollama package is larger, so the 2B label alone does not make it the lighter choice. | [Model card](https://huggingface.co/Qwen/Qwen3.5-2B) · [Ollama package](https://ollama.com/library/qwen3.5:2b) |
| **UI-Venus-1.5-2B**, Apache-2.0 | GUI-specialized candidate. Evaluate desktop grounding and add a decoder for its action format before making it a supported preset. | [Model card](https://huggingface.co/inclusionAI/UI-Venus-1.5-2B) · [Technical report](https://arxiv.org/abs/2602.09082) |
| **GUI-Owl-1.5-2B-Instruct**, MIT | Another compact GUI-specialized candidate. Useful for comparing pixel grounding with and without macOS Accessibility IDs. | [Model card](https://huggingface.co/mPLUG/GUI-Owl-1.5-2B-Instruct) |
| **V-JEPA 2 / VL-JEPA** | JEPA stands for Joint Embedding Predictive Architecture. Meta uses it for predictive visual representations, video-language understanding, and research on robot planning. Its published interfaces do not provide a ready-to-use macOS action policy. | [Meta V-JEPA 2](https://ai.meta.com/research/vjepa) · [VL-JEPA paper](https://arxiv.org/abs/2512.10942) |

Published grounding scores vary by dataset and preprocessing. In particular, a benchmark that measures one target’s location answers a different question from whether several clicks produced the requested change on a Mac. The default here is a deployment decision. In testing, the generic Ollama 2B tag resolved to a reasoning variant that sometimes used its entire output budget before returning an action. The explicit Instruct variant returned structured decisions, but its raw pixel coordinates sometimes missed simple targets. That is why named controls use native Accessibility or text recognition first. Model comparisons should record per-step latency, target accuracy, end-to-end success, and human interventions on the same macOS tasks. [Example grounding benchmarks](https://arxiv.org/abs/2607.28227)
