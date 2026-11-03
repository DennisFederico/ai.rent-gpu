# llamacpp-qwen38 image

A prebuilt box for rented GPUs: "rent, wait ~5–8 min, connect" instead of building llama.cpp every time. It serves
Qwen3.8-27B and Qwen3.6-27B through llama-swap. To rent one on demand, use `RENT_PROMPT.md` (repo root).

## Contents

- llama.cpp `139997d`, built for Ampere (sm_86: RTX 3090, A40) and Blackwell (sm_120: RTX 5090, RTX PRO), with
  CUDA 12.8.1.
- llama-swap v260.
- The Hugging Face `hf` CLI, sshd, tmux, curl and jq.
- `scripts/bench.sh`, copied to `/opt/qwen/bench.sh`.
- No model files and no secrets.

## What happens at boot (`/opt/qwen/start.sh`)

1. **SSH.** On RunPod it installs `PUBLIC_KEY` and starts sshd; Vast runs its own sshd. It creates unique host keys
   and prints the fingerprint to `/workspace/start.log`.
2. **Download.** From Hugging Face, into `/workspace/models`:

   | Variable | Values | Files | Download |
   |---|---|---|---:|
   | `QWEN38` | `Q8` (default), `Q6`, `Q4`, several (`"Q4 Q8"`), or `""` | `unsloth/Qwen3.8-27B-GGUF` UD-<q>_K_XL + MTP draft + mmproj | Q8 ~33 GB, Q6 ~27 GB, Q4 ~19 GB |
   | `QWEN36` | `Q8`, or unset (default: none) | `unsloth/Qwen3.6-27B-MTP-GGUF` Q8_0 (MTP built in) + its own mmproj | ~30 GB |

   Disk: 60 GB for one model; **100 GB for `QWEN38=Q8 QWEN36=Q8`** (~63 GB of models).
3. **Config.** `gen-config.sh` writes `/workspace/llama-swap.generated.yaml` with only the presets whose files are
   downloaded and whose estimated VRAM fits (formula in the script header). An uploaded `/workspace/llama-swap.yaml`
   is used instead, if present. If nothing fits, the boot fails with that reason.
4. **Serve.** llama-swap listens on `127.0.0.1:9090` only (reach it through an SSH tunnel; nothing is public). One
   model is loaded at a time; asking for another swaps it in ~20–30 s. The llama-server output streams to
   `/workspace/results/capture.log`, llama-swap's own log to `results/llama-swap.log`.
5. **Done.** `/workspace/READY`, or `/workspace/FAILED` with the reason at the end of `start.log`.

## Presets

Every preset has exactly one name (no aliases). All have the vision mmproj on the GPU and MTP speculative decoding.

| Preset | Use it for | Kilo context | 1× 48 GB (PRO 5000) | 32 GB (5090) | 2× 3090 | 64 GB+ |
|---|---|---:|---|---|---|---|
| `qwen38-q8-256k` | everyday Qwen3.8: deeper reasoning, slightly better results, ~3× the tokens and time | 262144 | **44.2 GB measured** | – | – | yes |
| `qwen36-q8-256k` | fast executor: same quality on routine agentic work in ~⅓ the time | 262144 | **41.1 GB measured** | – | – | yes |
| `qwen38-q8-512k-q4kv` | only for reading huge inputs (codebases, logs); not for agentic work | 524288 | **48.3 GB measured** | – | – | yes |
| `qwen38-q6-256k` | fallback | 262144 | yes | – | yes (`-ts 56,44`) | yes |
| `qwen38-q4-256k` | fallback for one 32 GB card | 262144 | yes | yes (+ `-cpummproj`) | yes | yes |

Evidence (test session 6), same Kilo task, same prompt and MCPs:
- `qwen36-q8-256k`: 93 requests, 38K tokens, ~25 min. `qwen38-q8-256k`: 120 requests, 130K tokens, 82 min, a bit
  better result. Both reached the goal. Generation speed is the same (~44 t/s; same architecture).
- 512K: retrieval passed (8/8 needles at 200K and 475K), but the Kilo task went badly (half the thinking per step,
  many more failed steps). Reading a full 475K context takes ~17 min.
- Removed after testing: the `-medium` / `-low` effort aliases (low effort took *more* tokens and time on agentic
  work, as the Qwen model card warns), Q6 512K with q5_0 KV and Q4 512K with q8_0 KV (garbage output at long context).

Sampling is each model card's: Qwen3.8 thinking (temp 1.0, top_p 0.95, top_k 20, min_p 0, presence 0); Qwen3.6
thinking / precise coding (temp 0.6, same rest). Qwen3.8 runs at its default reasoning effort (xhigh).

## Renting with it

- **RunPod.** Image `ghcr.io/dennisfederico/llamacpp-qwen38:139997d-v260`; env `QWEN38=Q8`, `QWEN36=Q8`; port
  `22/tcp`; `startSsh`; container disk 20 GB plus a volume disk of 100 GB at `/workspace`. The container command is
  the image default.
- **Vast.**
  ```
  vastai create instance <offer> --image ghcr.io/dennisfederico/llamacpp-qwen38:139997d-v260 --disk 100 \
    --ssh --direct --cancel-unavail --label qwen-box --onstart-cmd "QWEN38='Q8' QWEN36='Q8' /opt/qwen/start.sh"
  ```
  Vast's SSH mode replaces the image command, hence `--onstart-cmd`.
- **Watch the boot:** `ssh ... 'tail -f /workspace/start.log'`. Re-run `/opt/qwen/start.sh` (with other variables, or
  after uploading a config) at any time; files already downloaded are skipped.

## Versions

| Date | Digest | Change |
|---|---|---|
| 2026-11-01 | `463cdc33…` (deleted) | first push; had build-time SSH host keys |
| 2026-11-01 | `690c0be2…` | host keys made at boot |
| 2026-11-02 | `4095dbdd…` (tag `139997d-v260-20261102`) | `QWEN38` accepts Q8; VRAM-based presets; effort aliases |
| 2026-11-02 | `c130343e…` (superseded the next day: same scripts) | final presets after session 6; `QWEN36`; default `QWEN38=Q8`; no aliases; 512K estimate fixed (+3,522 MiB per extra 256K) |
| 2026-11-03 | `f431042b…` (tags `139997d-v260`, `139997d-v260-20261102b`) | comments only (no private paths or log references) for the public GitHub repo |

## Rebuild

Only needed when the scripts, llama.cpp or llama-swap change:

```
docker build -f image/Dockerfile -t ghcr.io/dennisfederico/llamacpp-qwen38:<llama.cpp commit>-<llama-swap version> .
docker push ghcr.io/dennisfederico/llamacpp-qwen38:<tag>
```

First build on the home PC (Docker Desktop, 24 CPUs, `JOBS=12`): ~5 min, 4.5 of them compiling CUDA; a script-only
change rebuilds in seconds. The image is 6.2 GB uncompressed.

Dry-run the config generator without a GPU: in the image, put a fake `nvidia-smi` that prints the VRAM in MiB (one
line per GPU) first on `PATH`, create the weight files at their real sizes with `truncate -s`, and run
`gen-config.sh <models dir>`.
