# syntax=docker/dockerfile:1

ARG TARGET=tensorflow-io
ARG BASE_IMAGE=cuda-12.9-toolchain:ubuntu20.04-py3.15-arm64

# Use the CUDA 12.9 + LLVM 22.1.7 + Python 3.15 runtime image
FROM --platform=linux/arm64 ${BASE_IMAGE} AS tensorflow-io-build

WORKDIR /workspace

# Enable busting the cache and forcing a git refresh and new bazel build
ARG GIT_BUILD_NUMBER=0
ARG TF_WHEEL_URL=https://github.com/andersensam/tensorflow/releases/download/2.21.0.3/tensorflow-2.21.0.3-cp315-cp315-manylinux_2_31_aarch64.whl

ENV CC=/opt/llvm/bin/clang \
    CXX=/opt/llvm/bin/clang++ \
    HERMETIC_PYTHON_VERSION=3.15

# Fetch tensorflow-io, install our custom cp315 TensorFlow wheel (--no-deps to
# provide TF headers and libtensorflow_framework.so.2), and symlink tirpc headers.
RUN git clone --depth 1 --branch tensorflow_r2.21.0.1 https://github.com/andersensam/tensorflow-io && \
    uv pip install setuptools wheel && \
    uv pip install --no-deps --no-index "${TF_WHEEL_URL}" && \
    uv cache clean && \
    ln -s /usr/include/tirpc /workspace/tensorflow-io/third_party/tirpc

WORKDIR /workspace/tensorflow-io

# Enable busting the cache and forcing just a new bazel build
ARG BAZEL_BUILD_NUMBER=0

COPY tfio_0.37.4_ubuntu20.04_py3.15_arm64.brc .bazelrc
# Run the build with all flags we found necessary
RUN bazel build --noenable_bzlmod --copt="-fPIC" --verbose_failures --spawn_strategy=local \
    --repo_env=HERMETIC_PYTHON_VERSION=3.15 \
    --copt=-Ithird_party/tirpc --linkopt=-fuse-ld=gold \
    --per_file_copt=third_party/.*,external/.*@-Wno-error \
    --per_file_copt=third_party/.*,external/.*@-Wno-implicit-function-declaration \
    --per_file_copt=third_party/.*,external/.*@-Wno-int-conversion \
    --per_file_copt=third_party/.*,external/.*@-Wno-enum-constexpr-conversion \
    --per_file_copt=third_party/.*,external/.*@-Wno-private-header \
    -- "//tensorflow_io:python/ops/libtensorflow_io.so" "//tensorflow_io:python/ops/libtensorflow_io_plugins.so" \
    "//tensorflow_io_gcs_filesystem/..."

# Create fresh directories for the wheels and ensure we don't shadow when we build
# tensorflow-io-gcs-filesystem. Also ensure we name the wheel appropriately.
RUN rm -rf build && \
    mkdir build && \
    cp -r -L bazel-bin/tensorflow_io build/tensorflow_io && \
    python3.15 setup.py --data build bdist_wheel --plat-name manylinux_2_31_aarch64 && \
    rm -rf build && \
    mkdir build && \
    cp -r -L bazel-bin/tensorflow_io_gcs_filesystem build/tensorflow_io_gcs_filesystem && \
    python3.15 setup.py --data build bdist_wheel --project tensorflow-io-gcs-filesystem --plat-name manylinux_2_31_aarch64 && \
    mkdir -p /mnt/export && cp dist/*.whl /mnt/export

FROM scratch AS tensorflow-io
COPY --from=tensorflow-io-build /workspace/tensorflow-io/dist /wheels
