# syntax=docker/dockerfile:1

ARG TARGET=tensorflow
ARG BASE_IMAGE=cuda-12.9-toolchain:py315-ubuntu20.04-arm64

FROM --platform=linux/arm64 ${BASE_IMAGE} AS build

WORKDIR /workspace/tensorflow

# Enable busting the cache and forcing a git refresh
ARG GIT_BUILD_NUMBER 0

# Initialize the TensorFlow repo
RUN git init /workspace/tensorflow && git config --global --add safe.directory /workspace/tensorflow && \
    git remote add origin https://github.com/andersensam/tensorflow && \
    git -c protocol.version=2 fetch --no-tags --prune --no-recurse-submodules --depth=1 origin && \
    git checkout r2.21

ARG BAZEL_BUILD_NUMBER 0

COPY tf_r2.21.0.3_py315_ubuntu20.04_arm64.brc .tf_configure.bazelrc
ENV HERMETIC_PYTHON_VERSION=3.15
RUN --mount=type=cache,target=/root/.cache/bazel,id=bazel-cache-r2.21.0.3-py315-ubuntu20.04-arm64 \
    bazel clean --expunge
