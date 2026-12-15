# syntax=docker/dockerfile:1

ARG TARGET=mlcroissant
ARG BASE_IMAGE=cuda-12.9-toolchain:ubuntu20.04-py3.15-arm64

FROM --platform=linux/arm64 ${BASE_IMAGE} AS build

WORKDIR /workspace

# Install Python build tooling
RUN uv pip install setuptools wheel && \
    uv cache clean

# Enable busting the cache
ARG GIT_BUILD_NUMBER=0
ARG GIT_REPO=https://github.com/mlcommons/croissant.git
ARG GIT_BRANCH=v1.1.1

# Clone mlcommons/croissant v1.1.1
RUN git clone --depth 1 --branch "${GIT_BRANCH}" "${GIT_REPO}" /workspace/croissant
WORKDIR /workspace/croissant/python/mlcroissant

# Build the pure-Python wheel and smoke-test in a clean Python 3.15 venv
RUN python3.15 -m pip wheel --no-build-isolation --no-deps -w dist . && \
    /opt/python3.15/bin/python3.15 -m venv /tmp/test_venv && \
    uv pip install --python /tmp/test_venv/bin/python3.15 dist/*.whl && \
    (cd /tmp && /tmp/test_venv/bin/python3.15 -c 'import mlcroissant as mlc; assert hasattr(mlc, "Dataset") and hasattr(mlc, "Metadata"); print("SUCCESS: mlcroissant 1.1.1 verified on Python 3.15!", mlc.__file__)') && \
    mkdir -p /mnt/export && cp dist/*.whl /mnt/export/

FROM scratch AS mlcroissant
COPY --from=build /mnt/export /wheels
