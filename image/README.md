# llamacpp-qwen38 image

A prebuilt box for rented GPUs: "rent, wait ~5–8 min, connect" instead of building llama.cpp every time. It serves
Qwen3.8-27B, Qwen3.6-27B, Qwen4-35B-A3B and Inkling 2 Mini through llama-swap. To rent one on demand, use `RENT_PROMPT.md` (repo root).

## Contents

Tag `b12728-v275-cuda13-r4` (tag `b12728-v275-cuda13` **restarts in a loop on RunPod**: do not use it; tag `139997d-v260`
has llama.cpp `139997d`, CUDA 12.8.1 and llama-swap v260, and no Inkling):

- llama.cpp b12728 for Qwen3.8 / 3.6, b13097 for Qwen4 (`/opt/llama.cpp-qwen4`, first build with Qwen4) and Unsloth's fork `b12676-mix-c32dcc8` for Inkling 2 Mini, both built for Ampere (sm_86:
  RTX 3090, A40) and Blackwell (sm_120: RTX 5090, RTX PRO), with CUDA 13.0.3. Hosts need CUDA 13.0+ (driver 580+).
- llama-swap v275.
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
   | `QWEN4` | `Q8`, `Q6`, `Q5`, `Q4`, `Q3` (several allowed), or unset (default: none) | `unsloth/Qwen4-35B-A3B-GGUF` UD-<q>_K_XL (2 files: weights with the MTP head, and the engram, read from disk on demand) + mmproj-BF16 | Q8 ~63 GB (40.5 + 21.8 engram), Q6 ~53 GB, Q5 ~44 GB, Q4 ~37 GB, Q3 ~32 GB |
   | `INKLING` | `Q8`, `Q4`, both (`"Q8 Q4"`), or unset (default: none) | `unsloth/Inkling-2-Mini-GGUF` UD-<q>_K_XL + both DSpark drafters + mmproj; `INKLING_DRAFT` = `new` (default) / `old` / `none` picks the drafter | Q8 ~24 GB, Q4 ~19 GB |

   Disk: 60 GB for one model; **100 GB for two** (`QWEN38=Q8 INKLING=Q8` ~57 GB of models, `QWEN38=Q8 QWEN36=Q8`
   ~63 GB); 140 GB for three 27B-class models; **160 GB for `QWEN38=Q8 QWEN4=Q8 INKLING=Q8`** (~121 GB of models).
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
| `qwen4-q8-256k` | Qwen4-35B-A3B (MoE, 3B active), q8_0 KV on 48 GB, f16 where it fits | 262144 | est. 45.0 GB (unmeasured) | – (use `QWEN4=Q4`, est. 30.2 GB) | yes (`-ts 56,44`) | yes (f16 KV) |
| `inkling2-q8-256k` | Inkling 2 Mini, fits one 32 GB card | 262144 | yes (f16 KV) | **29.5 GB measured** (PRO 4500, q8_0 KV) | – (one GPU only) | yes, one card |
| `inkling2-q8-352k` | Inkling, longest with the drafter on 32 GB | 360448 | yes (f16 KV) | est. 31.4 GB | – | yes |
| `inkling2-q8-448k` | Inkling, longest on 32 GB; **no drafter** | 458752 | yes (f16 KV) | est. 30.2 GB | – | yes |
| `inkling2-q8-512k` | Inkling 512K | 524288 | est. 43.1 GB (f16 KV) | – | – | yes |

Evidence (test session 6), same Kilo task, same prompt and MCPs:
- `qwen36-q8-256k`: 93 requests, 38K tokens, ~25 min. `qwen38-q8-256k`: 120 requests, 130K tokens, 82 min, a bit
  better result. Both reached the goal. Generation speed is the same (~44 t/s; same architecture).
- 512K: retrieval passed (8/8 needles at 200K and 475K), but the Kilo task went badly (half the thinking per step,
  many more failed steps). Reading a full 475K context takes ~17 min.
- Removed after testing: the `-medium` / `-low` effort aliases (low effort took *more* tokens and time on agentic
  work, as the Qwen model card warns), Q6 512K with q5_0 KV and Q4 512K with q8_0 KV (garbage output at long context).

Inkling 2 Mini (one RTX PRO 4500 32 GB, `inkling2-q8-256k`, DSpark drafter):
- 2026-11-25: one Kilo task, 217 requests, ~93K output tokens, 31 min of model time. The user rated the result almost
  a tie with Qwen3.8.
- 2026-12-01: a day of Kilo work, 943 requests, 108.8M input tokens (97% reused from the prompt cache), 561K output
  tokens, ~2 h 50 min of model time over ~8.8 h, 60.8 t/s average generation, contexts up to 231K. The user rated it
  somewhat better than Qwen3.8 overall, with much better result quality.

Neither is a controlled comparison, but Inkling does it on a 32 GB card where Qwen3.8 Q8 needs 48 GB.

Qwen4-35B-A3B (added 2026-12-09, untested): a hybrid MoE, 41 layers of which 11 have full attention, so its KV is
small (est. per 256K: f16 5.5 GiB, q8_0 2.9 GiB, plus 0.7 GiB of indexer keys). Native context 1M (no YaRN). Settings follow
Unsloth's guide: thinking sampling (temp 1.0, top_p 0.95, top_k 20, min_p 0), built-in MTP head with
`--spec-draft-n-max 2`, `-lm mmap --lazy-mode on -ot per_layer_token_embd=CPU` so the 11.5–21.8 GB engram stays on
disk. Reasoning effort is the template's default `high` (xhigh / low / off via `chat_template_kwargs.reasoning_effort`).

Sampling is each model card's: Qwen3.8 thinking (temp 1.0, top_p 0.95, top_k 20, min_p 0, presence 0); Qwen3.6
thinking / precise coding (temp 0.6, same rest). Qwen3.8 runs at its default reasoning effort (xhigh).

## Renting with it

- **RunPod.** Image `ghcr.io/dennisfederico/llamacpp-qwen38:b12728-v275-cuda13-r4`; env `QWEN38=Q8`, `INKLING=Q8` (and `QWEN4=Q8`); port
  `22/tcp`; `startSsh`; container disk 20 GB plus a volume disk of 100 GB at `/workspace`. The container command is
  the image default.
- **Vast.**
  ```
  vastai create instance <offer> --image ghcr.io/dennisfederico/llamacpp-qwen38:b12728-v275-cuda13-r4 --disk 100 \
    --ssh --direct --cancel-unavail --label qwen-box --onstart-cmd "QWEN38='Q8' INKLING='Q8' /opt/qwen/start.sh"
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
| 2026-11-25 | `3bc01cf5…` (tag `b12728-v275-cuda13`) | CUDA 13.0.3, llama.cpp b12728, llama-swap v275, Inkling 2 Mini (Unsloth build, DSpark). Restarts in a loop on RunPod (docker-init): override the command with `/bin/bash -c '/opt/qwen/start.sh; exec sleep infinity'` |
| 2026-11-25 | `9e97806d…` (tag `b12728-v275-cuda13-r2`) | RunPod restart fix (checked locally with `docker run --init`, not yet on RunPod); Inkling drafter default and VRAM estimate from the 2026-11-25 test. Qwen presets not re-measured on this llama.cpp |
| 2026-11-30 | `fccc6247…` (tag `b12728-v275-cuda13-r3`) | Inkling presets 352K (drafter) and 448K (no drafter) for 32 GB cards; Inkling VRAM estimate refitted to the with/without drafter measurements. Above 256K unmeasured. First real boot 2026-12-01 on Vast (Inkling only): READY in 15 min, worked |
| 2026-12-09 | `061e6c88…` (tag `b12728-v275-cuda13-r4`) | Qwen4-35B-A3B (`QWEN4`, preset `qwen4-<q>-256k`) on its own llama.cpp b13097 build; Qwen4 VRAM estimate from the GGUF metadata. First boot 2026-12-09 on a Vast RTX A6000: READY in 17.5 min, qwen4-q8-256k 46,662 MiB measured (est. 46,048), 137 t/s; image input (`scripts/vision.py`) 14/14 on every preset except qwen38-q8-512k-q4kv (11/14) |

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
