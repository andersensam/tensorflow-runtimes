# syntax=docker/dockerfile:1

ARG TARGET=cuda-12.9-toolchain-py3.15-arm64
ARG BASE_IMAGE=ubuntu:20.04

FROM --platform=linux/arm64 ${BASE_IMAGE} AS cuda-12.9-toolchain-py3.15-arm64

# Copy Python 3.15 into this image (build first with python-3.15-ubuntu20.04.Dockerfile)
RUN mkdir -p /opt/python3.15 && mkdir -p /tmp/staging
COPY --from=python:3.15-ubuntu20.04-arm64 /python3.15 /opt/python3.15

# Copy LLVM 22.1.7 into this image (build first with llvm-22.1.7-ubuntu20.04-py3.15.Dockerfile)
RUN mkdir -p /opt/llvm
COPY --from=llvm:22.1.7-ubuntu20.04-py3.15-arm64 /llvm /opt/llvm

# Disable apt prompts
ENV DEBIAN_FRONTEND=noninteractive

# Configure apt to keep downloaded packages for caching
RUN rm -f /etc/apt/apt.conf.d/docker-clean; \
    echo 'Binary::apt::APT::Keep-Downloaded-Packages "true";' > /etc/apt/apt.conf.d/keep-cache

# Enable the CUDA repository and install the required libraries for building TensorFlow and related packages
RUN --mount=type=cache,id=apt-ubuntu20.04-arm64,target=/var/cache/apt,sharing=locked \
    --mount=type=cache,id=apt-lists-ubuntu20.04-arm64,target=/var/lib/apt/lists,sharing=locked \
    apt-get update && apt-get install -y curl && \
    curl -fsSL -o cuda-keyring_1.1-1_all.deb https://developer.download.nvidia.com/compute/cuda/repos/ubuntu2004/sbsa/cuda-keyring_1.1-1_all.deb && \
    dpkg -i cuda-keyring_1.1-1_all.deb && \
    apt-get update && apt-get install -y cuda-libraries-dev-12-9 libcudnn9-dev-cuda-12 libnccl-dev ibverbs-utils \
        patchelf wget curl llvm build-essential git \
        cuda-nvvm-12-9 cuda-nvml-dev-12-9 cuda-nvrtc-dev-12-9 cuda-nvcc-12-9 libnccl2 \
        cuda-cupti-12-9 cuda-cupti-dev-12-9 pkg-config libhdf5-serial-dev libtirpc-dev libxml2-dev libssl-dev xxd nano

# Setup the virtual environment for building
ENV VIRTUAL_ENV=/opt/venv
RUN /opt/python3.15/bin/python3.15 -m venv ${VIRTUAL_ENV}
ENV PATH="$VIRTUAL_ENV/bin:/opt/llvm/bin:$PATH"
ENV LLVM_HOME=/opt/llvm CUDA_HOME=/usr/local/cuda-12.9

# Upgrade pip and install uv
RUN /opt/venv/bin/python3.15 -m pip install --upgrade pip uv && \
    pip cache purge && \
    uv pip install setuptools wheel && \
    uv cache clean

# Install Bazelisk (Bazel wrapper)
RUN curl -fsSL -o /usr/local/bin/bazel https://github.com/bazelbuild/bazelisk/releases/download/v1.29.0/bazelisk-linux-arm64 && \
    chmod +x /usr/local/bin/bazel && \
    /usr/local/bin/bazel version

# Create a workspace area
RUN mkdir -p /workspace
WORKDIR /workspace
