#!/usr/bin/env bash
# Writes a llama-swap config (stdout) with only the presets that this box can run: the weight file must be
# downloaded and the estimated VRAM must fit the GPUs' total. No aliases: every model has exactly one name.
#
# Presets (results of test sessions 1-6; summary in image/README.md):
#   qwen38-q8-256k        Qwen3.8 UD-Q8_K_XL, 262,144, q8_0 KV. The everyday Qwen3.8 (deeper, slower). 44.2 GB.
#   qwen36-q8-256k        Qwen3.6-27B Q8_0 (MTP built in), 262,144, q8_0 KV. The fast executor (~3x fewer tokens). 41.1 GB.
#   qwen38-q8-512k-q4kv   Qwen3.8 UD-Q8_K_XL, 524,288 (YaRN x2), q4_0 KV. Only for reading huge inputs: retrieval
#                         passed at 475K, but agentic work was clearly worse than at 256K. 48.3 GB.
#   qwen38-q6-256k, qwen38-q4-256k   fallbacks for smaller boxes (2x 3090, 32 GB 5090).
#   Not offered: Q6 512K with q5_0 KV and Q4 512K with q8_0 KV (garbage output at long context, session 6).
#
#   inkling2-q8-256k, -352k, -448k, -512k (and -q4-)   Inkling 2 Mini, native 1M context (no YaRN), f16 KV if it fits,
#                         else q8_0. One GPU only (the loop layers break multi-GPU splits). Q8 256K q8_0: 29.5 GB measured.
#                         352K (drafter) and 448K (no drafter) are the largest that fit a 32 GB card; 448K never has a
#                         drafter. 512K needs ~44 GB (48 GB card, f16 KV). Nothing above 256K measured yet.
#
#   qwen4-q8-256k (and -q6-, -q5-, -q4-, -q3-)   Qwen4-35B-A3B UD-<q>_K_XL (MoE, 3B active), 262,144, f16 KV if it fits
#                         with 4 GB to spare, else q8_0. Own llama.cpp build (b13097). MTP head inside the GGUF; the engram (second file) is
#                         read from disk on demand and stays out of VRAM. Unmeasured: Q8 est. 45 GB with q8_0 KV.
#
# VRAM estimate (MiB), fitted to the measurements of sessions 2-6:
#   weights + 6108 (MTP draft, mmproj, buffers) + KV,   KV per 262,144 tokens: q8_0 8192, q4_0 4337
#   + 3522 per extra 262,144 tokens beyond 256K (compute buffers and the draft's context grow too; session 6)
#   + 6900 when the model is split over 2+ GPUs, + a safety margin of 1000 (500 for 512K, set by the measured fit).
#   e.g. Q4 256K 31.0 GiB (5090: 31.1 measured), Q8 256K 44.3 GiB (PRO 5000: 43.2), Q8 512K q4_0 47.2 GiB (47.2).
# On cards under 40 GB a Q4 variant with the mmproj on the CPU is added (qwen38-q4-256k-cpummproj).
# On 2 GPUs: -ts 56,44 (the default split overfills GPU1; session 3).
#
# Inkling 2 Mini estimate: weights + 792 (mmproj, sliding window KV, buffers) + KV of the 8 global layer passes (per
#   262,144 tokens: f16 8192, q8_0 4352) + with a drafter 2050 + its KV (f16 1024, q8_0 544) + margin 1000.
#   Fitted to the Q8 256K q8_0 measurements on an RTX PRO 4500 (2026-11-25): 26,952 MiB without drafter, 29,546
#   with the new one (peak in a Kilo task). Other contexts and f16 are extrapolated, assuming compute buffers do not
#   grow with context (unverified; on Qwen they did).
#
# Env overrides: TS (tensor split for 2 GPUs, default 56,44). QWEN4_BIN. INKLING_DRAFT = new (default, --spec-draft-n-max 3) |
# old (n-max 2) | none; INKLING_DRAFT_N overrides n-max; INKLING_BIN, INKLING_UB (ubatch, default 512).
set -euo pipefail

M="${1:-/workspace/models}"
D38="$M/Qwen3.8-27B-GGUF"
D36="$M/Qwen3.6-27B-MTP-GGUF"
D4="$M/Qwen4-35B-A3B-GGUF"
DINK="$M/Inkling-2-Mini-GGUF"
BIN=/opt/llama.cpp/bin/llama-server
read -r NGPU VRAM < <(nvidia-smi --query-gpu=memory.total --format=csv,noheader,nounits |
  awk '{ n++; s += $1 } END { print n, s }')
TS="${TS:-56,44}"
YARN2="--rope-scaling yarn --rope-scale 2 --yarn-orig-ctx 262144"
# Sampling from each model card: Qwen3.8 'thinking'; Qwen3.6 'thinking, precise coding'.
S38="--temp 1.0 --top-k 20 --top-p 0.95 --min-p 0 --presence-penalty 0 --repeat-last-n 0"
S36="--temp 0.6 --top-k 20 --top-p 0.95 --min-p 0 --presence-penalty 0 --repeat-last-n 0"

f38() { echo "$D38/Qwen3.8-27B-UD-$1_K_XL.gguf"; }
F36="$D36/Qwen3.6-27B-Q8_0.gguf"
weights_mib() { echo $(($(stat -c %s "$1") / 1048576)); }
need_mib() { # <weights file> <ctx> <kv>
  local kv=8192 margin=1000 extra=0
  [ "$3" = q4_0 ] && kv=4337
  [ "$2" -gt 262144 ] && extra=$((3522 * ($2 - 262144) / 262144)) && margin=500
  local n=$(($(weights_mib "$1") + 6108 + kv * $2 / 262144 + extra + margin))
  [ "$NGPU" -ge 2 ] && n=$((n + 6900))
  echo "$n"
}
fits() { [ "$(need_mib "$@")" -le "$VRAM" ]; }
split() { [ "$NGPU" -ge 2 ] && echo "-ts $TS" || true; }

# preset <id> <weights file> <ctx> <kv> <-md draft or ""> <mmproj> <sampling> <extra args>
preset() {
  cat << EOF

  # est. $(need_mib "$2" "$3" "$4") MiB (incl. margin) of $VRAM
  $1:
    cmd: >
      $BIN
      -m $2
      $5 -mm $6
      --image-min-tokens 1024
      -c $3 -b 2048 -ub 1024
      -cram 8192 -t 8
      -ngl 999 -fa on -kvo --op-offload $8
      $7
      -rea auto --jinja
      -ctk $4 -ctv $4 --kv-unified
      --spec-draft-n-max 2 --spec-type draft-mtp -ctkd q8_0 -ctvd q8_0
      --host 127.0.0.1 --port \${PORT} -a $1
      -np 1 -cb --cache-prompt --cache-idle-slots --slots -to 3600
      --no-webui -sps 0 -lv 3 --log-colors auto --warmup
EOF
}

cat << EOF
# Generated by /opt/qwen/gen-config.sh on $(date -u '+%F %T') UTC for $NGPU GPU(s), $VRAM MiB VRAM in total.
# globalTTL 0 = never unload (llama-swap v260 has no top-level 'ttl'). One model is loaded at a time; asking for
# another swaps it (~20-30 s). Loading 30 GB from a network disk can be slow, hence the long health-check timeout.
healthCheckTimeout: 900
globalTTL: 0

models:
EOF

MTP38="-md $D38/MTP/mtp-Qwen3.8-27B-Q4_0.gguf"
MM38="$D38/mmproj-F16.gguf"
for Q in Q8 Q6 Q4; do
  F="$(f38 "$Q")"
  [ -f "$F" ] || continue
  q="${Q,,}"
  if fits "$F" 262144 q8_0; then
    preset "qwen38-$q-256k" "$F" 262144 q8_0 "$MTP38" "$MM38" "$S38" "$(split)"
    if [ "$Q" = Q4 ] && [ "$VRAM" -lt 40000 ]; then
      preset qwen38-q4-256k-cpummproj "$F" 262144 q8_0 "$MTP38" "$MM38" "$S38" "" |
        sed 's|-mm \(.*mmproj-F16.gguf\)|-mm \1 --no-mmproj-offload|'
    fi
  fi
  if [ "$Q" = Q8 ] && fits "$F" 524288 q4_0; then
    preset qwen38-q8-512k-q4kv "$F" 524288 q4_0 "$MTP38" "$MM38" "$S38" "$(split) $YARN2"
  fi
done
if [ -f "$F36" ] && fits "$F36" 262144 q8_0; then
  # MTP head is inside the GGUF: no -md.
  preset qwen36-q8-256k "$F36" 262144 q8_0 "" "$D36/mmproj-F16.gguf" "$S36" "$(split)"
fi

# ---- Qwen4-35B-A3B (mainline b13097 build). Settings from Unsloth's Qwen4 guide (2026-12-08).
# Estimate (unmeasured, from the GGUF metadata): weights of the first file + 2700 (mmproj BF16 870, compute buffers,
# MTP draft context) + KV of the 11 full-attention layers (per 262,144 tokens: f16 5632, q8_0 2992) + indexer keys 704
# + margin 1000, + 6900 on 2+ GPUs. The 30 linear-attention layers have a small fixed state.
QBIN="${QWEN4_BIN:-/opt/llama.cpp-qwen4/bin/llama-server}"
S4="--temp 1.0 --top-k 20 --top-p 0.95 --min-p 0 --presence-penalty 0 --repeat-last-n 0"
qw4_need_mib() { # <weights file> <ctx> <kv>
  local kv=5632
  [ "$3" = q8_0 ] && kv=2992
  local n=$(($(weights_mib "$1") + 2700 + (kv + 704) * $2 / 262144 + 1000))
  [ "$NGPU" -ge 2 ] && n=$((n + 6900))
  echo "$n"
}
# Thinking on, reasoning effort high (the template's default; xhigh / low / off via chat_template_kwargs
# reasoning_effort). -ot keeps the engram on the CPU side; --lazy-mode on reads its rows from disk when used.
qw4_preset() { # <id> <weights file> <ctx> <kv>
  cat << EOF

  # est. $(qw4_need_mib "$2" "$3" "$4") MiB (incl. margin) of $VRAM; KV $4 (unmeasured)
  $1:
    cmd: >
      $QBIN
      -m $2
      -mm $D4/mmproj-BF16.gguf
      --image-min-tokens 1024
      -c $3 -b 2048 -ub 1024
      -cram 8192 -t 8
      -lm mmap --lazy-mode on -ot per_layer_token_embd=CPU
      -ngl 999 -fa on -kvo --op-offload $(split)
      $S4
      -rea auto --jinja
      -ctk $4 -ctv $4 --kv-unified
      --spec-type draft-mtp --spec-draft-n-max 2 -ctkd $4 -ctvd $4
      --host 127.0.0.1 --port \${PORT} -a $1
      -np 1 -cb --cache-prompt --cache-idle-slots --slots -to 3600
      --no-webui -sps 0 -lv 3 --log-colors auto --warmup
EOF
}
for Q in Q8 Q6 Q5 Q4 Q3; do
  F="$D4/UD-${Q}_K_XL/Qwen4-35B-A3B-UD-${Q}_K_XL-00001-of-00002.gguf"
  [ -f "$F" ] || continue
  # f16 only with 4 GB to spare: the estimate is unmeasured (on 48 GB, Q8 gets q8_0, like qwen38-q8-256k).
  for KV in f16 q8_0; do
    head=0
    [ "$KV" = f16 ] && head=4096
    if [ $(($(qw4_need_mib "$F" 262144 "$KV") + head)) -le "$VRAM" ]; then
      qw4_preset "qwen4-${Q,,}-256k" "$F" 262144 "$KV"
      break
    fi
  done
done

# ---- Inkling 2 Mini (Unsloth's llama.cpp build)
# Drafter default = new, n-max 3: with thinking on (RTX PRO 4500, temp 1.0) 88.6 / 73.5 t/s on a debugging / coding
# prompt, against 69.6 / 69.7 without a drafter and 80.0 / 69.9 with the old one at 2. With thinking off no drafter is
# faster. Unsloth's own tests prefer the old drafter at 2.
IBIN="${INKLING_BIN:-/opt/llama.cpp-unsloth/bin/llama-server}"
case "${INKLING_DRAFT:-new}" in
  old) IDRAFT="$DINK/dspark-Inkling-2-Mini-Q8_0_Old.gguf"; IN="${INKLING_DRAFT_N:-2}" ;;
  new) IDRAFT="$DINK/dspark-Inkling-2-Mini-Q8_0.gguf"; IN="${INKLING_DRAFT_N:-3}" ;;
  none) IDRAFT="" ;;
  *) echo "unknown INKLING_DRAFT '$INKLING_DRAFT' (use old, new or none)" >&2; exit 1 ;;
esac
ink_need_mib() { # <weights file> <ctx> <kv> <drafter path or "">
  local kv=8192 kvd=1024 d=0
  [ "$3" = q8_0 ] && kv=4352 kvd=544
  [ -n "$4" ] && d=$((2050 + kvd * $2 / 262144))
  echo $(($(weights_mib "$1") + 792 + kv * $2 / 262144 + d + 1000))
}
# Output is capped (-n): the model card warns of endless reasoning loops, and --reasoning-budget re-arms on every new
# thinking block (llama.cpp #32836). A client that sends max_tokens may override the cap.
ink_preset() { # <id> <weights file> <ctx> <kv> <drafter path or "">
  local spec="" dname=none
  if [ -n "$5" ]; then
    spec="-md $5 -ngld 999 --spec-type draft-dspark --spec-draft-n-max $IN -ctkd $4 -ctvd $4"
    dname="${INKLING_DRAFT:-new}"
  fi
  cat << EOF

  # est. $(ink_need_mib "$2" "$3" "$4" "$5") MiB (incl. margin) of $VRAM; KV $4; drafter $dname
  $1:
    cmd: >
      $IBIN
      -m $2
      -mm $DINK/mmproj-F16.gguf
      $spec
      -c $3 -b 2048 -ub ${INKLING_UB:-512}
      -cram 8192 -t 8
      -ngl 999 -fa on -kvo --op-offload
      --temp 1.0 --top-k 0 --top-p 1.0 --min-p 0
      -n 32768 -rea auto --jinja
      -ctk $4 -ctv $4 --kv-unified
      --host 127.0.0.1 --port \${PORT} -a $1
      -np 1 -cb --cache-prompt --cache-idle-slots --slots -to 3600
      --no-webui -sps 0 -lv 3 --log-colors auto --warmup
EOF
}
for Q in Q8 Q4; do
  F="$DINK/Inkling-2-Mini-UD-${Q}_K_XL.gguf"
  if [ ! -f "$F" ] || [ "$NGPU" -ne 1 ]; then continue; fi
  # <context in K>:<drafter or "">
  for P in "256:$IDRAFT" "352:$IDRAFT" "448:" "512:$IDRAFT"; do
    K="${P%%:*}" DR="${P#*:}"
    for KV in f16 q8_0; do
      if [ "$(ink_need_mib "$F" $((K * 1024)) "$KV" "$DR")" -le "$VRAM" ]; then
        ink_preset "inkling2-${Q,,}-${K}k" "$F" $((K * 1024)) "$KV" "$DR"
        break
      fi
    done
  done
done
