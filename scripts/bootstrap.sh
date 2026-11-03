#!/usr/bin/env bash
# Prepare a fresh rented GPU box (RunPod Pod or Vast.ai instance, Ubuntu + CUDA 12.8 devel image)
# for the llama.cpp long-context test: build llama.cpp with CUDA, install llama-swap, download the GGUFs.
#
# Usage (on the box, as root):
#   CUDA_ARCH=86 bash bootstrap.sh        # 86 = Ampere (A6000/A40), 89 = Ada (6000 Ada/L40S), 120 = Blackwell (5090/PRO)
#
# Versions are pinned to the home setup so results are comparable:
#   llama.cpp 139997d8e (build 11246, the same commit as the home PC's Windows build), llama-swap v260.
# Fallback only: the prebuilt image (image/) replaces this script for normal use.
set -euo pipefail

WS="${WS:-/workspace}"
CUDA_ARCH="${CUDA_ARCH:-86}"
LLAMA_CPP_REF="${LLAMA_CPP_REF:-139997d8e74255f7c7a64759f02e3ac42c2e595c}"
LLAMA_SWAP_URL="${LLAMA_SWAP_URL:-https://github.com/mostlygeek/llama-swap/releases/download/v260/llama-swap_260_linux_amd64.tar.gz}"
MODELS="$WS/models"
# nproc shows the whole host inside a container; size build jobs from the container's CPU quota instead.
if [ -z "${JOBS:-}" ]; then
  if [ -r /sys/fs/cgroup/cpu.max ]; then            # cgroup v2
    JOBS="$(awk '$1 != "max" { print int($1 / $2) }' /sys/fs/cgroup/cpu.max)"
  elif [ -r /sys/fs/cgroup/cpu/cpu.cfs_quota_us ]; then  # cgroup v1
    JOBS="$(awk 'NR == 1 { q = $1 } NR == 2 && q > 0 { print int(q / $1) }' \
      /sys/fs/cgroup/cpu/cpu.cfs_quota_us /sys/fs/cgroup/cpu/cpu.cfs_period_us)"
  fi
  JOBS="${JOBS:-$(nproc)}"
fi

echo "== [1/5] system packages"
apt-get update -qq
DEBIAN_FRONTEND=noninteractive apt-get install -y -qq \
  git cmake build-essential ccache curl libcurl4-openssl-dev libssl-dev tmux jq python3-pip > /dev/null

echo "== [2/5] GPU and CUDA compiler"
export PATH="/usr/local/cuda/bin:$PATH"
nvidia-smi --query-gpu=name,memory.total,driver_version --format=csv,noheader
if ! command -v nvcc > /dev/null; then
  echo "nvcc not found: this image has no CUDA toolkit. Use a CUDA *devel* image." >&2
  exit 1
fi
nvcc --version | tail -1

echo "== [3/5] llama.cpp @ ${LLAMA_CPP_REF} (CUDA arch ${CUDA_ARCH})"
if [ ! -d "$WS/llama.cpp/.git" ]; then
  git init -q "$WS/llama.cpp"
  git -C "$WS/llama.cpp" remote add origin https://github.com/ggml-org/llama.cpp
fi
git -C "$WS/llama.cpp" fetch -q --depth 1 origin "$LLAMA_CPP_REF"
git -C "$WS/llama.cpp" checkout -q FETCH_HEAD
cmake -S "$WS/llama.cpp" -B "$WS/llama.cpp/build" \
  -DGGML_CUDA=ON -DCMAKE_CUDA_ARCHITECTURES="$CUDA_ARCH" -DCMAKE_BUILD_TYPE=Release > /dev/null
cmake --build "$WS/llama.cpp/build" -j"$JOBS" --target llama-server llama-bench
"$WS/llama.cpp/build/bin/llama-server" --version

echo "== [4/5] llama-swap"
curl -fsSL "$LLAMA_SWAP_URL" | tar -xz -C /usr/local/bin llama-swap
llama-swap --version

echo "== [5/5] models -> $MODELS"
python3 -m pip install -q -U huggingface_hub 2> /dev/null \
  || python3 -m pip install -q -U --break-system-packages huggingface_hub
# The models used by the presets in llama-swap.yaml (Gemma was dropped after testing).
# hf download skips files that are already complete, so re-running this on a resumed box is cheap.
# On a 32 GB card only the Q4 Qwen3.6 preset fits at 256K; skip the rest with SMALL=1.
# QWEN38_ONLY="Q4" | "Q6" | "Q4 Q6": only those Qwen3.8 quants + its MTP draft + mmproj (the chosen model).
# Some Vast hosts bill downloads per GB, so fetch only what the session needs. QWEN38_Q4_ONLY=1 = QWEN38_ONLY=Q4.
[ -n "${QWEN38_Q4_ONLY:-}" ] && QWEN38_ONLY="${QWEN38_ONLY:-Q4}"
if [ -n "${QWEN38_ONLY:-}" ]; then
  files=()
  for q in $QWEN38_ONLY; do files+=("Qwen3.8-27B-UD-${q}_K_XL.gguf"); done
  hf download unsloth/Qwen3.8-27B-GGUF \
    "${files[@]}" MTP/mtp-Qwen3.8-27B-Q4_0.gguf mmproj-F16.gguf \
    --local-dir "$MODELS/Qwen3.8-27B-GGUF"
  df -h "$WS" | tail -1
  echo "== bootstrap done"
  exit 0
fi
hf download unsloth/Qwen3.6-35B-A3B-MTP-GGUF \
  Qwen3.6-35B-A3B-UD-Q4_K_XL.gguf mmproj-F16.gguf \
  --local-dir "$MODELS/Qwen3.6-35B-A3B-MTP-GGUF"
if [ -z "${SMALL:-}" ]; then
  hf download unsloth/Qwen3.6-35B-A3B-MTP-GGUF \
    Qwen3.6-35B-A3B-UD-Q6_K_XL.gguf Qwen3.6-35B-A3B-UD-Q5_K_XL.gguf \
    --local-dir "$MODELS/Qwen3.6-35B-A3B-MTP-GGUF"
  hf download unsloth/Qwen3.8-27B-GGUF \
    Qwen3.8-27B-UD-Q6_K_XL.gguf Qwen3.8-27B-UD-Q4_K_XL.gguf MTP/mtp-Qwen3.8-27B-Q4_0.gguf mmproj-F16.gguf \
    --local-dir "$MODELS/Qwen3.8-27B-GGUF"
fi

df -h "$WS" | tail -1
echo "== bootstrap done"
