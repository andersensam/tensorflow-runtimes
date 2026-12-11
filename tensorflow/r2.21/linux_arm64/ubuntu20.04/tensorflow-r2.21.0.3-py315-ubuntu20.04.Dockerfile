# syntax=docker/dockerfile:1

ARG TARGET=tensorflow
ARG BASE_IMAGE=cuda-12.9-toolchain:py315-ubuntu20.04-arm64

# Use the CUDA 12.9 + LLVM 22.1.7 + Python 3.15 runtime image
# (common/linux_arm64/ubuntu20.04/cuda-12.9-toolchain-py315)
FROM --platform=linux/arm64 ${BASE_IMAGE} AS build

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

# Copy the CUDA + Python 3.15 config into the image
COPY tf_r2.21.0.3_py315_ubuntu20.04_arm64.brc .tf_configure.bazelrc
ENV HERMETIC_PYTHON_VERSION=3.15
RUN --mount=type=cache,target=/root/.cache/bazel,id=bazel-cache-r2.21.0.3-py315-ubuntu20.04-arm64 \
    bazel build //tensorflow/tools/pip_package:wheel --repo_env=WHEEL_NAME=tensorflow --config=cuda --config=cuda_wheel \
        --copt=-Wno-gnu-offsetof-extensions --copt=-Wno-error --copt=-Wno-c23-extensions --verbose_failures \
        --copt=-Wno-macro-redefined --features=-layering_check --features=-use_header_modules --copt=-DBORINGSSL_PREFIX=TF \
        --linkopt=--rtlib=compiler-rt \
        --linkopt=--unwindlib=libgcc \
        --host_linkopt=--rtlib=compiler-rt \
        --host_linkopt=--unwindlib=libgcc

# Export the wheels
RUN --mount=type=cache,target=/root/.cache/bazel,id=bazel-cache-r2.21.0.3-py315-ubuntu20.04-arm64 \
    cp /workspace/tensorflow/bazel-bin/tensorflow/tools/pip_package/wheel_house/*.whl /workspace && \
    chmod u+w /workspace/tensorflow-*.whl && \
    wheel tags --platform-tag=manylinux_2_31_aarch64 --remove /workspace/tensorflow-*.whl && \
    mkdir -p /mnt/export && cp -rf /workspace/*.whl /mnt/export

FROM scratch AS tensorflow
COPY --from=build /mnt/export /wheels
