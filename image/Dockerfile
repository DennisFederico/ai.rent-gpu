# Prebuilt box for the rented-GPU sessions: llama.cpp (CUDA, Ampere + Blackwell) + llama-swap + hf CLI.
# No model files inside: start.sh downloads the models named in QWEN4 / GLIMMER / INKLING at boot (image/README.md).
#
# Build (from the repo root; .dockerignore sends only the three scripts):
#   docker build -f image/Dockerfile -t ghcr.io/<user>/llamacpp-qwen38:b13665-v275-cuda13-r6 .
#
# CUDA 13.0 on purpose, not the newest 13.x: the base image refuses hosts older than its own CUDA version, and 13.0
# runs on every 13.x host (RunPod EU was on 13.2 on 2026-11-25). Hosts need driver 580+.

ARG CUDA_VERSION=13.0.3

# ---- build stages: llama.cpp compiled twice, in two stages that BuildKit runs at the same time (2x JOBS compile
# processes): mainline b13665 (Qwen4, Muse Glimmer 1.5) and Unsloth's fork (Inkling 2 Mini) ----
FROM nvidia/cuda:${CUDA_VERSION}-devel-ubuntu24.04 AS toolchain
# 86 = Ampere (RTX 3090, A40, A6000), 120 = Blackwell (RTX 5090, RTX PRO). Add 89 for Ada if ever needed.
ENV CUDA_ARCHS="86;120"
RUN apt-get update -qq \
 && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends \
      git curl cmake build-essential ca-certificates libcurl4-openssl-dev libssl-dev > /dev/null \
 && rm -rf /var/lib/apt/lists/*

FROM toolchain AS build-main
# b13665 (2026-12-23). Muse Glimmer 1.5 needs b13489+ for vision (PR #35153) and b13597+ for tool calls (PR #35283).
ARG LLAMA_CPP_REF=868803eb50d0c014f8c68a6ab94a877e90920416
ARG JOBS=8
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

FROM toolchain AS build-unsloth
# Unsloth's fork has banded flash attention for Inkling 2; mainline users report far larger compute buffers.
# Built from source: their CUDA 13 prebuilts use toolkit 13.3, newer than the runtime here.
ARG UNSLOTH_TAG=b12676-mix-c32dcc8
ARG UNSLOTH_SHA256=fb7f8d52f33202895aefe61612eb500dff7dd11b0f608eda828f1e19f4abdfb9
ARG JOBS=8
RUN curl -fsSL -o /tmp/unsloth.tgz \
      "https://github.com/unslothai/llama.cpp/releases/download/$UNSLOTH_TAG/llama.cpp-source-$UNSLOTH_TAG.tar.gz" \
 && echo "$UNSLOTH_SHA256  /tmp/unsloth.tgz" | sha256sum -c - \
 && mkdir /src-unsloth && tar -xzf /tmp/unsloth.tgz -C /src-unsloth --strip-components=1 \
 && cmake -S /src-unsloth -B /src-unsloth/build \
      -DGGML_CUDA=ON -DCMAKE_CUDA_ARCHITECTURES="$CUDA_ARCHS" -DGGML_NATIVE=OFF \
      -DBUILD_SHARED_LIBS=OFF -DLLAMA_BUILD_TESTS=OFF -DCMAKE_BUILD_TYPE=Release > /dev/null \
 && cmake --build /src-unsloth/build -j"$JOBS" --target llama-server llama-bench \
 && /src-unsloth/build/bin/llama-server --version 2>&1 | tail -2

# ---- runtime stage ----
FROM nvidia/cuda:${CUDA_VERSION}-runtime-ubuntu24.04
ARG LLAMA_SWAP_URL=https://github.com/mostlygeek/llama-swap/releases/download/v275/llama-swap_275_linux_amd64.tar.gz
RUN apt-get update -qq \
 && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends \
      openssh-server tmux curl ca-certificates jq procps python3 python3-venv libcurl4t64 libgomp1 > /dev/null \
 && rm -rf /var/lib/apt/lists/* \
 && rm -f /etc/ssh/ssh_host_* \
 && mkdir -p /run/sshd \
 && python3 -m venv /opt/hf && /opt/hf/bin/pip install -q --no-cache-dir -U huggingface_hub \
 && ln -s /opt/hf/bin/hf /usr/local/bin/hf \
 && curl -fsSL "$LLAMA_SWAP_URL" | tar -xz -C /usr/local/bin llama-swap
COPY --from=build-main /src/build/bin/llama-server /src/build/bin/llama-bench /opt/llama.cpp/bin/
COPY --from=build-unsloth /src-unsloth/build/bin/llama-server /src-unsloth/build/bin/llama-bench /opt/llama.cpp-unsloth/bin/
COPY image/start.sh image/gen-config.sh scripts/bench.sh /opt/qwen/
RUN sed -i 's/\r$//' /opt/qwen/*.sh && chmod +x /opt/qwen/*.sh \
 && echo "llama.cpp b13665 + unsloth b12676-mix-c32dcc8, llama-swap v275, CUDA ${CUDA_VERSION}" > /opt/qwen/VERSION
# The openssh-server package generates host keys during apt install; they are deleted above, because a key baked
# into a public image is known to everyone. start.sh creates new ones at boot (session 5 finding).
ENV PATH=/opt/llama.cpp/bin:/opt/qwen:$PATH \
    BENCH=/opt/llama.cpp/bin/llama-bench \
    HF_HUB_DISABLE_PROGRESS_BARS=1
# RunPod runs this as the container command. Vast's SSH launch mode replaces it, so pass it as --onstart-cmd there.
CMD ["/opt/qwen/start.sh"]
