# syntax=docker/dockerfile:1

ARG TARGET=editdistance
ARG BASE_IMAGE=cuda-12.9-toolchain:ubuntu20.04-py3.15-arm64

FROM --platform=linux/arm64 ${BASE_IMAGE} AS build

WORKDIR /workspace

# Compile with LLVM 22.1.7
ENV CC=/opt/llvm/bin/clang CXX=/opt/llvm/bin/clang++

# Install Python build tooling (pdm-backend, Cython, setuptools, auditwheel, patchelf)
RUN uv pip install pdm-backend "Cython>=3.0" setuptools wheel auditwheel patchelf && \
    uv cache clean

# Enable busting the cache
ARG GIT_BUILD_NUMBER=0
ARG GIT_REPO=https://github.com/roy-ht/editdistance.git
ARG GIT_BRANCH=v0.8.1

# Clone editdistance 0.8.1
RUN git clone --depth 1 --branch "${GIT_BRANCH}" "${GIT_REPO}" /workspace/editdistance
WORKDIR /workspace/editdistance

# Build and repair the manylinux_2_31 wheel, then smoke-test in a clean venv
RUN python3.15 -m pip wheel --no-build-isolation --no-deps -w dist . && \
    auditwheel repair --plat manylinux_2_31_aarch64 -w repaired_dist dist/*.whl && \
    /opt/python3.15/bin/python3.15 -m venv /tmp/test_venv && \
    /tmp/test_venv/bin/pip install repaired_dist/*.whl && \
    (cd /tmp && /tmp/test_venv/bin/python3.15 -c "import editdistance; assert editdistance.eval('banana', 'bahama') == 2; assert editdistance.eval(['spam', 'egg'], ['spam', 'ham']) == 1; assert editdistance.distance('kitten', 'sitting') == 3; print('SUCCESS: editdistance 0.8.1 verified on Python 3.15!')") && \
    mkdir -p /mnt/export && cp repaired_dist/*.whl /mnt/export/

FROM scratch AS editdistance
COPY --from=build /mnt/export /wheels
