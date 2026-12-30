# Third-party notices

| Component | Used for | License |
| --- | --- | --- |
| [Vibe Notch](https://github.com/farouqaldori/vibe-notch), farouqaldori | the Claude Code crab, its spinner and pixel marks | Apache-2.0, [LICENSES/VibeNotch-Apache-2.0.txt](LICENSES/VibeNotch-Apache-2.0.txt) |
| [flag-icons](https://github.com/lipis/flag-icons) 7.10.0, Panayiotis Lipiridis | the flags | MIT, [LICENSES/flag-icons-MIT.txt](LICENSES/flag-icons-MIT.txt) |
| [Handjet](https://github.com/rosettatype/Handjet), The Handjet Project Authors | the letters of the country in the notch | OFL-1.1, [LICENSES/Handjet-OFL.txt](LICENSES/Handjet-OFL.txt) |
| [whisper.cpp](https://github.com/ggml-org/whisper.cpp) | speech to text | MIT, [LICENSES/whisper.cpp-MIT.txt](LICENSES/whisper.cpp-MIT.txt) |
| [ONNX Runtime](https://github.com/microsoft/onnxruntime) 1.32.0, Microsoft | running GigaAM, as a library in the app | MIT, [LICENSES/onnxruntime-MIT.txt](LICENSES/onnxruntime-MIT.txt); what it contains: [LICENSES/onnxruntime-ThirdPartyNotices.txt](LICENSES/onnxruntime-ThirdPartyNotices.txt) |
| [onnx-asr](https://github.com/istupakov/onnx-asr), Ilya Stupakov | `gigaam_v4.onnx`, which turns sound into features, and the way speech is cut into pieces | MIT, [LICENSES/onnx-asr-MIT.txt](LICENSES/onnx-asr-MIT.txt) |
| [TinyASR](https://github.com/dkaraush/tinyasr), dkaraush, built from commit c2e03f2 | hearing questions for the hints while they are being said | Apache-2.0, [LICENSES/TinyASR-Apache-2.0.txt](LICENSES/TinyASR-Apache-2.0.txt) |
| [The Rust standard library](https://github.com/rust-lang/rust), The Rust Project Developers | what TinyASR is built with, inside `ithildin-speech` | MIT OR Apache-2.0, used under Apache-2.0: the same text as [LICENSES/TinyASR-Apache-2.0.txt](LICENSES/TinyASR-Apache-2.0.txt) |
| [llama.cpp](https://github.com/ggml-org/llama.cpp) | meeting summaries | MIT, [LICENSES/llama.cpp-MIT.txt](LICENSES/llama.cpp-MIT.txt) |

Changed here: the crab and the marks are redrawn as pixel frames on one shared clock and recoloured; the flags are reduced to 16x12 pixels; of Handjet only the places of the squares in the letters A to Z are kept, as numbers, and the font itself is not included; the segmenter of onnx-asr is written anew in Swift.

The speech and language models are not part of this repository or the app. They are downloaded from huggingface.co on first use and keep their own licenses:

| Model | Used for | License |
| --- | --- | --- |
| [Whisper large-v3-turbo](https://huggingface.co/ggerganov/whisper.cpp), OpenAI, converted for whisper.cpp | speech to text | MIT |
| [Silero VAD 5.1.2](https://huggingface.co/ggml-org/whisper-vad), Silero Team, converted for whisper.cpp | finding speech | MIT |
| [GigaAM v4](https://huggingface.co/istupakov/gigaam-v4-onnx), Giga ([original](https://huggingface.co/ai-sage/GigaAM-v4)), converted to ONNX by Ilya Stupakov | speech to text | MIT, [LICENSES/GigaAM-MIT.txt](LICENSES/GigaAM-MIT.txt) |
| [Silero VAD](https://huggingface.co/istupakov/silero-vad-onnx), Silero Team, as ONNX | finding speech for GigaAM and TinyASR | MIT, [LICENSES/silero-vad-MIT.txt](LICENSES/silero-vad-MIT.txt) |
| [TinyASR en-ru-uk](https://huggingface.co/TelegramMessenger/TinyASR) | hearing questions for the hints | Apache-2.0 |
| [Qwen3-4B-Instruct-2507](https://huggingface.co/unsloth/Qwen3-4B-Instruct-2507-GGUF), Qwen, quantized by Unsloth | summaries | Apache-2.0 |

The IP address comes from [ipify](https://www.ipify.org). Its country is looked up at [ip-api.com](https://ip-api.com); the free service is for non-commercial use.

Claude and Claude Code are names and marks of Anthropic. Ithildin is not affiliated with or endorsed by Anthropic.
