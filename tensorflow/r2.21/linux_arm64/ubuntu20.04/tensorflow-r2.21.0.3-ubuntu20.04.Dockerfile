# syntax=docker/dockerfile:1

ARG TARGET=tensorflow
ARG BASE_IMAGE=cuda-12.9-toolchain:ubuntu20.04-arm64
    
# Use the CUDA 12.9 runtime image (for TensorFlow) (cuda-12.9-toolchain-ubuntu20.04.Dockerfile)
# to greatly speed up build time.
FROM ${BASE_IMAGE} AS build

WORKDIR /workspace/tensorflow

# Enable busting the cache and forcing a git refresh and new bazel build
ARG GIT_BUILD_NUMBER 0

# Initialize the TensorFlow repo
RUN git init /workspace/tensorflow && git config --global --add safe.directory /workspace/tensorflow && \
    git remote add origin https://github.com/andersensam/tensorflow && \
    git -c protocol.version=2 fetch --no-tags --prune --no-recurse-submodules --depth=1 origin && \
    git checkout r2.21

# Enable busting the cache and forcing just a new bazel build
ARG BAZEL_BUILD_NUMBER 0
ARG WHEELS_INDEX_URL="https://storage.googleapis.com/axlearn-wheels/wheels.html"

# Copy the CUDA config into the image
COPY tf_r2.21.0.3_ubuntu20.04_arm64.brc .tf_configure.bazelrc
ENV HERMETIC_PYTHON_VERSION=3.12
RUN --mount=type=cache,target=/root/.cache/bazel,id=bazel-cache-r2.21.0.3-ubuntu20.04-arm64 \
    bazel build //tensorflow/tools/pip_package:wheel --repo_env=WHEEL_NAME=tensorflow --repo_env=WHEELS_INDEX_URL=${WHEELS_INDEX_URL} --config=cuda --config=cuda_wheel \
        --copt=-Wno-gnu-offsetof-extensions --copt=-Wno-error --copt=-Wno-c23-extensions --verbose_failures \
        --copt=-Wno-macro-redefined --features=-layering_check --features=-use_header_modules --copt=-DBORINGSSL_PREFIX=TF \
        --linkopt=--rtlib=compiler-rt \
        --linkopt=--unwindlib=libgcc \
        --host_linkopt=--rtlib=compiler-rt \
        --host_linkopt=--unwindlib=libgcc

# Export the wheels
RUN --mount=type=cache,target=/root/.cache/bazel,id=bazel-cache-r2.21.0.3-ubuntu20.04-arm64 \
    cp /workspace/tensorflow/bazel-bin/tensorflow/tools/pip_package/wheel_house/*.whl /workspace && \
    mkdir -p /mnt/export && cp -rf /workspace/*.whl /mnt/export

FROM scratch AS tensorflow
COPY --from=build /mnt/export /wheels
