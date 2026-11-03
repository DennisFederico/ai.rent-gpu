#!/usr/bin/env bash
# Context-depth benchmark: the same llama-bench matrix on every rented GPU, so results compare 1:1
# with each other and with the home PC (run llama-bench there with the same flags).
# pp = prompt processing (prefill) t/s, tg = token generation t/s, each measured at the given context depth.
#
# Usage (on the box: the image has it as /opt/qwen/bench.sh, or after bootstrap.sh):   bash bench.sh
#   DEPTHS=0,65536 bash bench.sh            # quicker subset
#   ONLY=qwen38 KV=q8_0 bash bench.sh       # one model, quantized KV cache (match the llama-swap preset)
# Stop llama-swap's loaded model first (curl localhost:9090/unload), or the two compete for VRAM.
set -euo pipefail

WS="${WS:-/workspace}"
BENCH="${BENCH:-$WS/llama.cpp/build/bin/llama-bench}"   # the prebuilt image sets BENCH=/opt/llama.cpp/bin/llama-bench
MODELS="$WS/models"
DEPTHS="${DEPTHS:-0,32768,65536,131072,200000}"
KV="${KV:-f16}"
GPU="$(nvidia-smi --query-gpu=name --format=csv,noheader | head -1 | tr ' ' '_')"
OUT="$WS/results/$(date +%Y%m%d-%H%M)-$GPU"
mkdir -p "$OUT"

nvidia-smi > "$OUT/nvidia-smi.txt"
git -C "$WS/llama.cpp" rev-parse HEAD > "$OUT/llama.cpp.commit"

run() {
  local name="$1" model="$2"
  case "$name" in *"${ONLY:-}"*) ;; *) return 0 ;; esac
  echo "== $name @ depths $DEPTHS, KV $KV"
  "$BENCH" -m "$model" -ngl 99 -fa on -b 2048 -ub 1024 -ctk "$KV" -ctv "$KV" \
    -p 2048 -n 128 -d "$DEPTHS" -r 1 -o md | tee "$OUT/$name-kv$KV.md"
}

# Session 1 (A40) also ran gemma-4-26B-A4B-it-qat-UD-Q4_K_XL here; Gemma was dropped after that session.
run qwen36-35b-a3b-q4kxl "$MODELS/Qwen3.6-35B-A3B-MTP-GGUF/Qwen3.6-35B-A3B-UD-Q4_K_XL.gguf"
# Dense 27B: its f16 KV at 200K is ~12 GiB on top of 25 GB of weights, so only on a 48 GB+ card (skip with SMALL=1).
if [ -z "${SMALL:-}" ] && [ -f "$MODELS/Qwen3.8-27B-GGUF/Qwen3.8-27B-UD-Q6_K_XL.gguf" ]; then
  run qwen38-27b-q6kxl "$MODELS/Qwen3.8-27B-GGUF/Qwen3.8-27B-UD-Q6_K_XL.gguf"
fi
# 4-bit 27B (the RTX 5090 candidate): fits 32 GB at 262K only with KV=q8_0.
if [ -f "$MODELS/Qwen3.8-27B-GGUF/Qwen3.8-27B-UD-Q4_K_XL.gguf" ]; then
  run qwen38-27b-q4kxl "$MODELS/Qwen3.8-27B-GGUF/Qwen3.8-27B-UD-Q4_K_XL.gguf"
fi

echo "== results in $OUT"
