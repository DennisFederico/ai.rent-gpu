#!/usr/bin/env bash
# Boot script of the llamacpp-qwen38 image.
#   RunPod: the container command (runs as PID 1).   Vast: --onstart-cmd "QWEN38='Q8' QWEN4='Q8' /opt/qwen/start.sh"
#
# QWEN38="Q8" (default) | "Q6" | "Q4" | e.g. "Q4 Q8" | "" (none)   Qwen3.8-27B quants to download, with MTP + mmproj.
# QWEN36="Q8" | "" (default: none)                                 Qwen3.6-27B Q8_0 (MTP built in) + mmproj.
# QWEN4="Q8" | "Q6" | "Q5" | "Q4" | "Q3" | "" (default: none)     Qwen4-35B-A3B UD-<q>_K_XL (2 files: weights with
#                                                                   MTP built in, engram) + mmproj.
# INKLING="Q8" | "Q4" | "Q8 Q4" | "" (default: none)             Inkling 2 Mini UD quants + DSpark drafters + mmproj.
#   INKLING_DRAFT=new (default) | old | none                       which drafter the presets use (gen-config.sh).
# A /workspace/llama-swap.yaml uploaded before boot (or before a re-run) replaces the generated config.
# Progress: /workspace/start.log. Ends with /workspace/READY, or /workspace/FAILED and the reason in the log.
set -uo pipefail

WS="${WS:-/workspace}"
MODELS="$WS/models"
RESULTS="$WS/results"
mkdir -p "$MODELS" "$RESULTS"
rm -f "$WS/READY" "$WS/FAILED"
exec > >(tee -a "$WS/start.log") 2>&1

hold() {  # as the container command the container must stay up, so SSH still works to look at what happened
  # Plain Docker runs this as PID 1. RunPod puts docker-init in front ("docker-init -- ... /opt/qwen/start.sh"), so it
  # is PID 1's child there; exiting would restart the pod in a loop. A re-run over SSH or Vast's onstart just exits.
  if [ "$$" -eq 1 ] || { [ "$PPID" -eq 1 ] && tr '\0' ' ' < /proc/1/cmdline | grep -q '/opt/qwen/start\.sh'; }; then
    exec sleep infinity
  fi
  exit "${1:-0}"
}
fail() { echo "== FAILED: $*"; touch "$WS/FAILED"; hold 1; }

echo "== start $(date -u '+%F %T') UTC ($(cat /opt/qwen/VERSION))"

# SSH. RunPod passes the account key in PUBLIC_KEY; Vast's SSH launch mode already runs its own sshd.
if [ -n "${PUBLIC_KEY:-}" ]; then
  mkdir -p /root/.ssh && chmod 700 /root/.ssh
  grep -qxF "$PUBLIC_KEY" /root/.ssh/authorized_keys 2> /dev/null || echo "$PUBLIC_KEY" >> /root/.ssh/authorized_keys
  chmod 600 /root/.ssh/authorized_keys
fi
# Host keys must be unique per box. The first image (139997d-v260, digest 463cdc33...) shipped keys made at build time
# (comment root@buildkitsandbox); replace those, and make the running sshd reload them (SIGHUP).
if grep -qs buildkitsandbox /etc/ssh/ssh_host_ed25519_key.pub; then
  rm -f /etc/ssh/ssh_host_*
  echo "replaced the host keys baked into the image"
fi
ssh-keygen -A > /dev/null
if pgrep -x sshd > /dev/null; then
  kill -HUP "$(pgrep -o -x sshd)"
else
  /usr/sbin/sshd || echo "sshd did not start"
fi
for k in /etc/ssh/ssh_host_ed25519_key.pub; do [ -f "$k" ] && ssh-keygen -lf "$k"; done

nvidia-smi --query-gpu=name,memory.total,driver_version --format=csv,noheader || fail "no GPU visible"

Q38="${QWEN38-Q8}"
Q36="${QWEN36:-}"
QW4="${QWEN4:-}"
INK="${INKLING:-}"
echo "== download: QWEN38='$Q38' QWEN36='$Q36' QWEN4='$QW4' INKLING='$INK'"
[ -n "$(echo "$Q38$Q36$QW4$INK" | tr -d ' ')" ] || fail "nothing to download: set QWEN38, QWEN36, QWEN4 and/or INKLING"
files=()
for q in $Q38; do
  case "$q" in
    Q4 | Q6 | Q8) files+=("Qwen3.8-27B-UD-${q}_K_XL.gguf") ;;
    *) fail "unknown quant '$q' in QWEN38 (use Q4, Q6 and/or Q8)" ;;
  esac
done
if [ ${#files[@]} -gt 0 ]; then
  hf download unsloth/Qwen3.8-27B-GGUF \
    "${files[@]}" MTP/mtp-Qwen3.8-27B-Q4_0.gguf mmproj-F16.gguf \
    --local-dir "$MODELS/Qwen3.8-27B-GGUF" > /dev/null || fail "hf download Qwen3.8"
fi
case "$Q36" in
  "") ;;
  Q8)
    # Its own mmproj: not the same file as Qwen3.8's (other hash).
    hf download unsloth/Qwen3.6-27B-MTP-GGUF Qwen3.6-27B-Q8_0.gguf mmproj-F16.gguf \
      --local-dir "$MODELS/Qwen3.6-27B-MTP-GGUF" > /dev/null || fail "hf download Qwen3.6"
    ;;
  *) fail "unknown quant '$Q36' in QWEN36 (only Q8)" ;;
esac
files=()
for q in $QW4; do
  case "$q" in
    # The second file is the engram (per-layer token embeddings, 11.5-21.8 GB): llama-server opens it with the first
    # and reads it from disk on demand (--lazy-mode on), so it needs disk, not VRAM.
    Q3 | Q4 | Q5 | Q6 | Q8)
      d="UD-${q}_K_XL"
      files+=("$d/Qwen4-35B-A3B-$d-00001-of-00002.gguf" "$d/Qwen4-35B-A3B-$d-00002-of-00002.gguf")
      ;;
    *) fail "unknown quant '$q' in QWEN4 (use Q8, Q6, Q5, Q4 and/or Q3)" ;;
  esac
done
if [ ${#files[@]} -gt 0 ]; then
  hf download unsloth/Qwen4-35B-A3B-GGUF "${files[@]}" mmproj-BF16.gguf \
    --local-dir "$MODELS/Qwen4-35B-A3B-GGUF" > /dev/null || fail "hf download Qwen4"
fi
files=()
for q in $INK; do
  case "$q" in
    Q4 | Q8) files+=("Inkling-2-Mini-UD-${q}_K_XL.gguf") ;;
    *) fail "unknown quant '$q' in INKLING (use Q8 and/or Q4)" ;;
  esac
done
if [ ${#files[@]} -gt 0 ]; then
  # Both drafters, so they can be compared on the box (gen-config.sh has the measurements).
  hf download unsloth/Inkling-2-Mini-GGUF \
    "${files[@]}" mmproj-F16.gguf dspark-Inkling-2-Mini-Q8_0_Old.gguf dspark-Inkling-2-Mini-Q8_0.gguf \
    --local-dir "$MODELS/Inkling-2-Mini-GGUF" > /dev/null || fail "hf download Inkling 2 Mini"
fi
ls -l "$MODELS"/*/*.gguf "$MODELS"/*/MTP/*.gguf "$MODELS"/*/UD-*/*.gguf 2> /dev/null
df -h "$WS" | tail -1

CONF="$WS/llama-swap.yaml"
if [ -f "$CONF" ]; then
  echo "== config: uploaded $CONF"
else
  CONF="$WS/llama-swap.generated.yaml"
  /opt/qwen/gen-config.sh "$MODELS" > "$CONF" || fail "gen-config"
  grep -q "^  [a-z0-9.-]*:$" "$CONF" || fail "no preset fits this box's VRAM with the downloaded files (see $CONF)"
  echo "== config: generated $CONF"
fi

echo "== llama-swap on 127.0.0.1:9090"
tmux kill-session -t swap 2> /dev/null
tmux new -d -s swap "llama-swap --config '$CONF' -listen 127.0.0.1:9090 2>&1 | tee -a '$RESULTS/llama-swap.log'"
for _ in $(seq 60); do curl -sf localhost:9090/v1/models > /dev/null && break; sleep 1; done
models="$(curl -sf localhost:9090/v1/models | jq -r '.data[].id' | tr '\n' ' ')" || fail "llama-swap did not answer"
echo "models: $models"

# Whole llama-server output, continuously (llama-swap keeps only a small buffer); used for the t/s analysis.
# Note: on connect llama-swap first replays its buffered history, so a new capture file can start with old lines.
tmux kill-session -t cap 2> /dev/null
tmux new -d -s cap "curl -s -N localhost:9090/logs/stream/upstream >> '$RESULTS/capture.log'"

touch "$WS/READY"
echo "== ready $(date -u '+%F %T') UTC"
hold 0
