# syntax=docker/dockerfile:1

ARG TARGET=jsonpath-rw
ARG BASE_IMAGE=cuda-12.9-toolchain:ubuntu20.04-py3.15-arm64

FROM --platform=linux/arm64 ${BASE_IMAGE} AS build

WORKDIR /workspace

# Install Python build tooling
RUN uv pip install setuptools wheel && \
    uv cache clean

# Download and verify jsonpath-rw 1.4.0 sdist from PyPI
ARG SDIST_URL="https://files.pythonhosted.org/packages/71/7c/45001b1f19af8c4478489fbae4fc657b21c4c669d7a5a036a86882581d85/jsonpath-rw-1.4.0.tar.gz"
ARG SDIST_SHA256="05c471281c45ae113f6103d1268ec7a4831a2e96aa80de45edc89b11fac4fbec"
RUN curl -fsSL -o jsonpath-rw-1.4.0.tar.gz "${SDIST_URL}" && \
    echo "${SDIST_SHA256}  jsonpath-rw-1.4.0.tar.gz" | sha256sum -c - && \
    tar -xzf jsonpath-rw-1.4.0.tar.gz
WORKDIR /workspace/jsonpath-rw-1.4.0

# Build the pure-Python wheel and smoke-test in a clean Python 3.15 venv
RUN python3.15 -m pip wheel --no-build-isolation --no-deps -w dist . && \
    /opt/python3.15/bin/python3.15 -m venv /tmp/test_venv && \
    uv pip install --python /tmp/test_venv/bin/python3.15 dist/*.whl && \
    (cd /tmp && /tmp/test_venv/bin/python3.15 -c 'import jsonpath_rw; expr = jsonpath_rw.parse("foo[*].baz"); assert [m.value for m in expr.find({"foo": [{"baz": 1}, {"baz": 2}]})] == [1, 2]; print("SUCCESS: jsonpath-rw 1.4.0 verified on Python 3.15!", jsonpath_rw.__file__)') && \
    mkdir -p /mnt/export && cp dist/*.whl /mnt/export/

FROM scratch AS jsonpath-rw
COPY --from=build /mnt/export /wheels
