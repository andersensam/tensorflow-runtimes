# syntax=docker/dockerfile:1

ARG TARGET=pyiceberg
ARG BASE_IMAGE=cuda-12.9-toolchain:ubuntu20.04-py3.15-arm64

FROM --platform=linux/arm64 ${BASE_IMAGE} AS build

WORKDIR /workspace

# Compile Cython fast Avro decoder extension with LLVM 22.1.7; fail loudly if Cython fails
ENV CC=/opt/llvm/bin/clang CXX=/opt/llvm/bin/clang++ CIBUILDWHEEL=1

# Install Python 3.15 build tooling (pyproject.toml: setuptools>=80, wheel, Cython>=3.0.0)
RUN uv pip install "setuptools>=80" wheel "cython>=3.0.0,<4" auditwheel patchelf && \
    uv cache clean

# Download and verify pyiceberg 0.11.1 sdist from PyPI
ARG SDIST_URL="https://files.pythonhosted.org/packages/ce/f0/7616676603fdbd05ab97816337a9b31be08a5f9e1ffd636260812b217e0f/pyiceberg-0.11.1.tar.gz"
ARG SDIST_SHA256="366fe0d5a74e3cf1d4e7cbf3c49e308da60e7835ea268667be9185388f05d7a5"
RUN curl -fsSL -o pyiceberg-0.11.1.tar.gz "${SDIST_URL}" && \
    echo "${SDIST_SHA256}  pyiceberg-0.11.1.tar.gz" | sha256sum -c - && \
    tar -xzf pyiceberg-0.11.1.tar.gz
WORKDIR /workspace/pyiceberg-0.11.1

# Build Cython extension wheel, repair for manylinux_2_31, and smoke-test in a clean venv
RUN python3.15 -m pip wheel --no-build-isolation --no-deps -w dist . && \
    auditwheel repair --plat manylinux_2_31_aarch64 -w repaired_dist dist/*.whl && \
    /opt/python3.15/bin/python3.15 -m venv /tmp/test_venv && \
    uv pip install --python /tmp/test_venv/bin/python3.15 --only-binary=:all: repaired_dist/*.whl && \
    (cd /tmp && /tmp/test_venv/bin/python3.15 -c 'import pyiceberg; from pyiceberg.avro import decoder_fast; from pyiceberg.schema import Schema; from pyiceberg.types import NestedField, LongType; assert decoder_fast.__file__.endswith(".so"), f"Expected compiled Cython ext, got {decoder_fast.__file__}"; dec = decoder_fast.CythonBinaryDecoder(b"\x00\x01\x02\x2a"); assert [dec.read_int() for _ in range(4)] == [0, -1, 1, 21]; s = Schema(NestedField(1, "id", LongType(), required=True)); assert len(s.fields) == 1; print("SUCCESS: pyiceberg", pyiceberg.__version__, "verified with Cython Avro decoder on Python 3.15!", decoder_fast.__file__)') && \
    mkdir -p /mnt/export && cp repaired_dist/*.whl /mnt/export/

FROM scratch AS pyiceberg
COPY --from=build /mnt/export /wheels
