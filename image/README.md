# llamacpp-qwen38 image

A prebuilt box for rented GPUs: "rent, wait ~5–8 min, connect" instead of building llama.cpp every time. It serves
Qwen4-35B-A3B, Muse Glimmer 1.5 30B and Inkling 2 Mini through llama-swap, each with at least 256K context and vision. To rent one on demand, use `RENT_PROMPT.md` (repo root).

## Contents

Tag `b13665-v275-cuda13-r6` (see Versions for its state). Tag `b12728-v275-cuda13` **restarts in a loop on RunPod**: do not
use it. Tags up to `-r4` have Qwen3.8 / Qwen3.6 and no Glimmer.

- llama.cpp b13665 for Qwen4 and Muse Glimmer 1.5 (`/opt/llama.cpp`) and Unsloth's fork `b12676-mix-c32dcc8` for Inkling
  2 Mini (`/opt/llama.cpp-unsloth`), both built for Ampere (sm_86: RTX 3090, A40) and Blackwell (sm_120: RTX 5090, RTX
  PRO), with CUDA 13.0.3. Hosts need CUDA 13.0+ (driver 580+).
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
   | `QWEN4` | `auto`, `Q8`, `Q5`, `Q4` (or `"Q5 Q8"`), `""` | `unsloth/Qwen4-35B-A3B-GGUF` UD-Q8_K_XL / UD-Q5_K_M / UD-Q4_K_XL (2 files: weights with the MTP head, and the engram, read from disk on demand) + mmproj-BF16 | Q8 ~63 GB (40.5 + 21.8 engram), Q5 ~43 GB, Q4 ~37 GB |
   | `GLIMMER` | `auto`, `Q8`, `""` | `unsloth/Muse-Glimmer-1.5-30B-GGUF` Q8_0 + mmproj Q8_0 (48 GB) and Q4_K_M (32 GB) | ~33 GB |
   | `INKLING` | `auto`, `Q8`, `""` | `unsloth/Inkling-2-Mini-GGUF` UD-Q8_K_XL + both DSpark drafters + mmproj; `INKLING_DRAFT` = `new` (default) / `old` / `none` picks the drafter | ~24 GB |

   `auto` is the best quantization up to Q8 that fits the box at 256K. With none of the three set, all three are `auto`;
   as soon as one is set, the others default to none. `QWEN38` / `QWEN36` are ignored with a warning.

   Disk: all three on a 48 GB card ~121 GB of models, **160 GB disk**; all three on 32 GB ~100 GB, **130 GB disk**; Glimmer +
   Inkling ~57 GB, 100 GB disk; one model 60 GB (Qwen4 Q8: 100 GB).
3. **Config.** `gen-config.sh` writes `/workspace/llama-swap.generated.yaml` with only the presets whose files are
   downloaded and whose estimated VRAM fits (formula in the script header). An uploaded `/workspace/llama-swap.yaml`
   is used instead, if present. If nothing fits, the boot fails with that reason.
4. **Serve.** llama-swap listens on `127.0.0.1:9090` only (reach it through an SSH tunnel; nothing is public). One
   model is loaded at a time; asking for another swaps it in ~20–30 s. The llama-server output streams to
   `/workspace/results/capture.log`, llama-swap's own log to `results/llama-swap.log`.
5. **Done.** `/workspace/READY`, or `/workspace/FAILED` with the reason at the end of `start.log`.

## Presets

Every preset has exactly one name (no aliases), at least 256K context and the vision mmproj on the GPU.

| Preset | Kilo context | 48 GB (PRO 5000, A6000) | 32 GB (5090, PRO 4500) |
|---|---:|---|---|
| `qwen4-q8-256k` | 262144 | **46.7 GB measured** (A6000, b13097), q8_0 KV | – |
| `qwen4-q5-256k` | 262144 | (Q8 fits) | **31.9 GB measured** (5090, 233K tokens in context), q8_0 KV, ubatch 512 |
| `glimmer15-q8-256k` | 262144 | est. 33.9 GB, f16 KV | **31.7 GB measured** (5090, 203K tokens in context), q8_0 KV, ubatch 256, small mmproj |
| `inkling2-q8-256k` | 262144 | yes (f16 KV) | **29.8 GB measured** (5090; 29.5 on a PRO 4500), q8_0 KV |
| `inkling2-q8-352k` | 360448 | yes (f16 KV) | **32.2 GB measured** (5090, short prompts): only 0.4 GB free |
| `inkling2-q8-448k` (no drafter) | 458752 | yes (f16 KV) | **30.7 GB measured** (5090, short prompts) |
| `inkling2-q8-512k` | 524288 | est. 43.1 GB (f16 KV) | – |

GB here means MiB / 1000, without the generator's safety margin. "est." has never run on such a card: check the VRAM after
the first load. An A40 reports only 46,068 MiB, so it gets Qwen4 Q5. 24 GB cards get nothing. Inkling needs a single GPU.

Dropped on 2026-12-23: Qwen3.8, Qwen3.6, Qwen4 Q6 / Q3 and Inkling Q4. Qwen4 Q4 is only downloaded on request
(`QWEN4=Q4`). The measurements below that mention them are kept as history.

Muse Glimmer 1.5 30B (added 2026-12-23): dense, 13 of 52 layers with full attention, 1M native context, image and video
input. Q8 fits both card sizes. On a rented RTX 5090 (2026-12-23, Q8 256K): 52 t/s, 35 t/s with 203K tokens in context, 4 of 4
facts found there, tool calls correct, `scripts/vision.py` 13/14. Not used for real work yet. It runs **without its DFlash-2 drafter**: with it llama.cpp crashes on CUDA (#35476,
#33871) and corrupted tool calls on Metal (#35393). Its ubatch stays at 512 or below because larger ones lose accuracy at
long context (#35562). Reasoning effort is the template's default, xhigh; output is capped at 32,768 tokens.

Evidence from the dropped models (test session 6), same Kilo task, same prompt and MCPs:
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

Qwen4-35B-A3B (added 2026-12-09): a hybrid MoE, 41 layers of which 11 have full attention, so its KV is
small (est. per 256K: f16 5.5 GiB, q8_0 2.9 GiB, plus 0.7 GiB of indexer keys). Native context 1M (no YaRN). Settings follow
Unsloth's guide: thinking sampling (temp 1.0, top_p 0.95, top_k 20, min_p 0), built-in MTP head with
`--spec-draft-n-max 2`, `-lm mmap --lazy-mode on -ot per_layer_token_embd=CPU` so the 11.5–21.8 GB engram stays on
disk. Reasoning effort is the template's default `high` (xhigh / low / off via `chat_template_kwargs.reasoning_effort`). A
request with effort `medium` is rejected with a 400: the template only knows low, high and xhigh.
- 2026-12-23, one RTX 5090 32 GB, `qwen4-q5-256k` (UD-Q5_K_M): one Kilo session of 84.5 min, 822 requests, 54.5M input tokens
  (98.1% reused from the prompt cache, 1.03M newly read), 493K output tokens incl. thinking, 35 min of model time, contexts up
  to 209K. No failed or truncated request, no out-of-memory. Average 258 t/s generation, 5,272 t/s prompt processing.

  | Context | Requests | Generation | Prompt processing |
  |---|---:|---:|---:|
  | < 32K | 146 | 314 t/s | 6,669 t/s |
  | 32-64K | 312 | 281 t/s | 5,302 t/s |
  | 64-128K | 307 | 253 t/s | 3,783 t/s |
  | 128-192K | 47 | 238 t/s | 3,359 t/s |
  | > 192K | 10 | 231 t/s | 1,823 t/s |

  The user rated the result pretty good. **Not comparable with the earlier verdicts:** the supervisor model, the harness and the
  task details were also different, and the user is sure that this contributed to the better quality.

Sampling is each model card's: Qwen4 as above; Glimmer temp 1.0, top_p 0.95, top_k 64; Inkling temp 1.0, top_p 1.0, top_k 0.

## Renting with it

- **RunPod.** Image `ghcr.io/dennisfederico/llamacpp-qwen38:b13665-v275-cuda13-r6`; env `QWEN4=auto`, `GLIMMER=auto`,
  `INKLING=auto`; port `22/tcp`; `startSsh`; container disk 20 GB plus a volume disk (sizes above) at `/workspace`. The
  container command is the image default.
- **Vast.**
  ```
  vastai create instance <offer> --image ghcr.io/dennisfederico/llamacpp-qwen38:b13665-v275-cuda13-r6 --disk 160 \
    --ssh --direct --cancel-unavail --label model-box \
    --onstart-cmd "QWEN4=auto GLIMMER=auto INKLING=auto /opt/qwen/start.sh"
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
| 2026-12-23 | `ab1c6109…` (tag `b13665-v275-cuda13-r5`) | Muse Glimmer 1.5 added; Qwen3.8, Qwen3.6 and the smaller Qwen4 / Inkling quants dropped; `auto` quants; one mainline llama.cpp (b13665) instead of b12728 + b13097, built in parallel with Unsloth's. First boot 2026-12-23 on a Vast RTX 5090: READY in 14 min, all presets worked |
| 2026-12-23 | `5df71445…` (tag `b13665-v275-cuda13-r6`) | Scripts only: Qwen4 UD-Q5_K_M instead of Q4 on 32 GB cards (mean KLD 0.0292 against 0.0375), Qwen4 estimate refitted to the 5090, and re-running `start.sh` no longer leaves the old llama-server holding the VRAM. Both scripts were run on the 5090 box. Measured there: Qwen4 Q5 300 t/s (268 at 233K), Glimmer Q8 52 (35 at 203K), Inkling Q8 126 at 48K (90 at 217K); each found 4 of 4 facts in its longest prompt; tool calls correct; images 14, 13 and 14 of 14 |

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
