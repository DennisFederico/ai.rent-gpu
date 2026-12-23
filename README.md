# rent-gpu

Rent a GPU box in Europe on demand (Vast.ai or RunPod) and serve local-style LLMs to a coding agent (Kilo Code)
through an SSH tunnel, using a prebuilt Docker image. Built for Unity game development with Qwen4-35B-A3B, Muse Glimmer 1.5
30B and Inkling 2 Mini, as a stopgap until buying a local AI server makes sense.

## How it works

1. A prebuilt image, [`ghcr.io/dennisfederico/llamacpp-qwen38`](image/README.md), has llama.cpp (CUDA, Ampere and
   Blackwell), llama-swap and the Hugging Face CLI. At boot it downloads the chosen models and writes a llama-swap
   config with only the presets that fit the box's VRAM. Rent to ready takes ~5–8 min.
2. llama-swap listens on `127.0.0.1:9090` on the box only. You reach it through an SSH tunnel at
   `http://127.0.0.1:19091/v1` (OpenAI-compatible), so nothing is exposed publicly.
3. Renting, verifying, tunnelling and tearing down are done by Claude Code from one copy-paste prompt,
   [`RENT_PROMPT.md`](RENT_PROMPT.md). It keeps a ledger of rentals in `~/.rent-gpu/RENTALS.md`, outside this repo
   (template: [`RENTALS.template.md`](RENTALS.template.md)).

## Models (one 48 GB or 32 GB card)

Every model has vision and at least 256K context, at the best quantization up to Q8 that fits the card.

| Model | 48 GB (e.g. RTX PRO 5000) | 32 GB (e.g. RTX 5090) | Notes |
|---|---|---|---|
| Qwen4-35B-A3B | `qwen4-q8-256k` | `qwen4-q5-256k` | MoE, the fastest |
| Muse Glimmer 1.5 30B | `glimmer15-q8-256k` | `glimmer15-q8-256k` | dense; best published benchmarks of the three |
| Inkling 2 Mini | `inkling2-q8-256k` to `-512k` | `inkling2-q8-256k` to `-448k` | proven in a full day of Kilo work |

One model is loaded at a time; llama-swap swaps in ~20–30 s. Measurements and the reasons behind each choice are in
[`image/README.md`](image/README.md).

## Repository

| Path | What |
|---|---|
| `RENT_PROMPT.md` | the prompt to rent, connect and destroy a box (paste into a new Claude Code chat in this folder) |
| `RENTALS.template.md` | template of the rental ledger (`~/.rent-gpu/RENTALS.md`) |
| `image/` | Dockerfile, boot script, config generator and docs of the image |
| `scripts/bench.sh` | llama-bench matrix at several context depths (also in the image) |
| `scripts/niah.py` | multi-needle "needle in a haystack" test against llama-swap |
| `scripts/vision.py` | image-input check: a synthetic Unity Game-view screenshot, scored against its known layout |
| `scripts/bootstrap.sh`, `scripts/llama-swap*.yaml` | the setup used before the image existed (build on the box) |

## Requirements

- Claude Code, with the Vast.ai CLI (`vastai`, API key set) and/or the RunPod MCP server.
- SSH keys registered with the providers (the prompt uses `~/.ssh/vast-ia` and `~/.ssh/runpod-io`).
- An OpenAI-compatible client such as Kilo Code. Set the context window for every model name, or it overflows
  instead of compacting.

## Security notes

- Each box gets its own SSH host key at boot. The prompt checks it against the box's own log before trusting it,
  then uses `StrictHostKeyChecking=yes` with a per-box known_hosts file in `~/.rent-gpu/known_hosts/`.
- The image contains no models, keys or tokens. Nothing about a live box (IP, ports, host keys) belongs in this repo;
  `.gitignore` blocks the usual files.

## License

[MIT](LICENSE). The models served by the image have their own licences (see their Hugging Face pages).
