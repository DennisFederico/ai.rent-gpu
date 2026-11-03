# Prebuilt box for the rented-GPU Qwen sessions: llama.cpp (CUDA, Ampere + Blackwell) + llama-swap + hf CLI.
# No model files inside: start.sh downloads the models named in QWEN38 / QWEN36 at boot (see image/README.md).
#
# Build (from the repo root; .dockerignore sends only the three scripts):
#   docker build -f image/Dockerfile -t ghcr.io/<user>/llamacpp-qwen38:139997d-v260 .
# Versions are pinned to the home setup so results stay comparable with sessions 1-4.

ARG CUDA_VERSION=12.8.1

# ---- build stage: compile llama.cpp ----
FROM nvidia/cuda:${CUDA_VERSION}-devel-ubuntu24.04 AS build
ARG LLAMA_CPP_REF=139997d8e74255f7c7a64759f02e3ac42c2e595c
# 86 = Ampere (RTX 3090, A40, A6000), 120 = Blackwell (RTX 5090, RTX PRO). Add 89 for Ada if ever needed.
ARG CUDA_ARCHS="86;120"
ARG JOBS=8
RUN apt-get update -qq \
 && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends \
      git cmake build-essential ca-certificates libcurl4-openssl-dev libssl-dev > /dev/null \
 && rm -rf /var/lib/apt/lists/*
RUN git init -q /src \
 && git -C /src remote add origin https://github.com/ggml-org/llama.cpp \
 && git -C /src fetch -q --depth 1 origin "$LLAMA_CPP_REF" \
 && git -C /src checkout -q FETCH_HEAD
# GGML_NATIVE=OFF: do not tune the CPU code for the build PC, or it can crash on the rented hosts' CPUs.
# BUILD_SHARED_LIBS=OFF: self-contained binaries that can be copied to the runtime stage.
RUN cmake -S /src -B /src/build \
      -DGGML_CUDA=ON -DCMAKE_CUDA_ARCHITECTURES="$CUDA_ARCHS" -DGGML_NATIVE=OFF \
      -DBUILD_SHARED_LIBS=OFF -DLLAMA_BUILD_TESTS=OFF -DCMAKE_BUILD_TYPE=Release > /dev/null \
 && cmake --build /src/build -j"$JOBS" --target llama-server llama-bench \
 && /src/build/bin/llama-server --version 2>&1 | tail -2

# ---- runtime stage ----
FROM nvidia/cuda:${CUDA_VERSION}-runtime-ubuntu24.04
ARG LLAMA_SWAP_URL=https://github.com/mostlygeek/llama-swap/releases/download/v260/llama-swap_260_linux_amd64.tar.gz
RUN apt-get update -qq \
 && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends \
      openssh-server tmux curl ca-certificates jq procps python3 python3-venv libcurl4t64 libgomp1 > /dev/null \
 && rm -rf /var/lib/apt/lists/* \
 && rm -f /etc/ssh/ssh_host_* \
 && mkdir -p /run/sshd \
 && python3 -m venv /opt/hf && /opt/hf/bin/pip install -q --no-cache-dir -U huggingface_hub \
 && ln -s /opt/hf/bin/hf /usr/local/bin/hf \
 && curl -fsSL "$LLAMA_SWAP_URL" | tar -xz -C /usr/local/bin llama-swap
COPY --from=build /src/build/bin/llama-server /src/build/bin/llama-bench /opt/llama.cpp/bin/
COPY image/start.sh image/gen-config.sh scripts/bench.sh /opt/qwen/
RUN sed -i 's/\r$//' /opt/qwen/*.sh && chmod +x /opt/qwen/*.sh \
 && echo "llama.cpp 139997d, llama-swap v260, CUDA ${CUDA_VERSION}" > /opt/qwen/VERSION
# The openssh-server package generates host keys during apt install; they are deleted above, because a key baked
# into a public image is known to everyone. start.sh creates new ones at boot (session 5 finding).
ENV PATH=/opt/llama.cpp/bin:/opt/qwen:$PATH \
    BENCH=/opt/llama.cpp/bin/llama-bench \
    HF_HUB_DISABLE_PROGRESS_BARS=1
# RunPod runs this as the container command. Vast's SSH launch mode replaces it, so pass it as --onstart-cmd there.
CMD ["/opt/qwen/start.sh"]
