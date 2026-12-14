# syntax=docker/dockerfile:1

ARG TARGET=blosc
ARG BASE_IMAGE=cuda-12.9-toolchain:ubuntu20.04-py3.15-arm64

FROM --platform=linux/arm64 ${BASE_IMAGE} AS build

WORKDIR /workspace

# Compile with LLVM 22.1.7
ENV CC=/opt/llvm/bin/clang CXX=/opt/llvm/bin/clang++

# Install Python build tooling (scikit-build, CMake, Ninja, auditwheel)
RUN uv pip install setuptools scikit-build cmake ninja py-cpuinfo wheel auditwheel patchelf && \
    uv cache clean

# Enable busting the cache
ARG GIT_BUILD_NUMBER=0
ARG GIT_REPO=https://github.com/andersensam/python-blosc.git
ARG GIT_BRANCH=1.11.4

# Clone python-blosc 1.11.4 with bundled c-blosc submodule
RUN git clone --recurse-submodules --depth 1 --branch "${GIT_BRANCH}" "${GIT_REPO}" /workspace/python-blosc
WORKDIR /workspace/python-blosc

# Build and repair the manylinux_2_31 wheel, then smoke-test in a clean venv
RUN DISABLE_BLOSC_SSE2=1 DISABLE_BLOSC_AVX2=1 \
        python3.15 -m pip wheel --no-build-isolation --no-deps -w dist . && \
    auditwheel repair --plat manylinux_2_31_aarch64 -w repaired_dist dist/*.whl && \
    /opt/python3.15/bin/python3.15 -m venv /tmp/test_venv && \
    /tmp/test_venv/bin/pip install repaired_dist/*.whl && \
    (cd /tmp && /tmp/test_venv/bin/python3.15 -c "import blosc; data = b'hello world' * 1000; assert blosc.decompress(blosc.compress(data)) == data; print('SUCCESS: blosc', blosc.__version__, 'codecs:', blosc.compressor_list())") && \
    mkdir -p /mnt/export && cp repaired_dist/*.whl /mnt/export/

FROM scratch AS blosc
COPY --from=build /mnt/export /wheels
