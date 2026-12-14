# syntax=docker/dockerfile:1

ARG TARGET=dm-tree
ARG BASE_IMAGE=cuda-12.9-toolchain:ubuntu20.04-py3.15-arm64

FROM --platform=linux/arm64 ${BASE_IMAGE} AS build

WORKDIR /workspace

# Compile with LLVM 22.1.7
ENV CC=/opt/llvm/bin/clang CXX=/opt/llvm/bin/clang++

# Install CMake >= 3.24 (required by dm-tree CMakeLists.txt) and wheel tooling
RUN uv pip install cmake setuptools wheel auditwheel patchelf && \
    uv cache clean

# Enable busting the cache and forcing a git refresh
ARG GIT_BUILD_NUMBER=0

# Clone dm-tree 0.1.10
RUN git clone --depth 1 --branch 0.1.10 https://github.com/google-deepmind/tree.git /workspace/tree
WORKDIR /workspace/tree

# Build and repair the manylinux_2_31 wheel, then smoke-test in a clean venv
RUN CMAKE_BUILD_PARALLEL_LEVEL=$(nproc) \
        python3.15 -m pip wheel --no-build-isolation --no-deps -w dist . && \
    auditwheel repair --plat manylinux_2_31_aarch64 -w repaired_dist dist/*.whl && \
    /opt/python3.15/bin/python3.15 -m venv /tmp/test_venv && \
    /tmp/test_venv/bin/pip install repaired_dist/*.whl && \
    (cd /tmp && /tmp/test_venv/bin/python3.15 -c "import tree; assert tree.flatten({'a': [1, 2], 'b': 3}) == [1, 2, 3]; print('SUCCESS: dm-tree', tree.__version__)") && \
    mkdir -p /mnt/export && cp repaired_dist/*.whl /mnt/export/

FROM scratch AS dm-tree
COPY --from=build /mnt/export /wheels
