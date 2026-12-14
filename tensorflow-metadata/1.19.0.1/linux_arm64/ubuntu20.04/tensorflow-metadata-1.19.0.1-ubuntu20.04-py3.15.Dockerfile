# syntax=docker/dockerfile:1

ARG TARGET=tensorflow-metadata
ARG BASE_IMAGE=cuda-12.9-toolchain:ubuntu20.04-py3.15-arm64

# Use the CUDA 12.9 + LLVM 22.1.7 + Python 3.15 runtime image
FROM --platform=linux/arm64 ${BASE_IMAGE} AS tensorflow-metadata-build

WORKDIR /workspace

# Enable busting the cache and forcing a git refresh and new bazel build
ARG GIT_BUILD_NUMBER 0

# Fetch TensorFlow Metadata
RUN git clone --depth 1 --branch tensorflow_r2.21.0.1 https://github.com/andersensam/tensorflow-metadata
WORKDIR /workspace/tensorflow-metadata

# Enable busting the cache and forcing just a new bazel build
ARG BAZEL_BUILD_NUMBER 0

# Build the wheel
RUN python3.15 setup.py bdist_wheel && \
    mkdir -p /mnt/export && cp dist/*.whl /mnt/export

FROM scratch AS tensorflow-metadata
COPY --from=tensorflow-metadata-build /mnt/export /wheels
