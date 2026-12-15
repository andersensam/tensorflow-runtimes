# syntax=docker/dockerfile:1

ARG TARGET=apache-beam
ARG BASE_IMAGE=cuda-12.9-toolchain:ubuntu20.04-py3.15-arm64

FROM --platform=linux/arm64 ${BASE_IMAGE} AS build

WORKDIR /workspace

# Compile Cython extensions with LLVM 22.1.7
ENV CC=/opt/llvm/bin/clang CXX=/opt/llvm/bin/clang++

# Install Python 3.15 build tooling (Cython, NumPy headers, xlang wrapper deps, auditwheel)
RUN uv pip install setuptools "wheel>=0.36.0" packaging "cython>=3.2.6,<4" "numpy>=1.23.2,<2.6.0" \
        "pyyaml>=3.12,<7.0.0" "jinja2>=2.7.1,<4.0.0" "yapf==0.43.0" auditwheel patchelf && \
    uv cache clean

# Clone andersensam/beam fork (branch 2.78.0 with PyArrow 26 + beartype 0.24 + Python 3.15 support)
ARG GIT_BUILD_NUMBER=0
ARG GIT_REPO=https://github.com/andersensam/beam.git
ARG GIT_BRANCH=2.78.0
RUN git clone --depth 1 --branch "${GIT_BRANCH}" "${GIT_REPO}" /workspace/beam
WORKDIR /workspace/beam/sdks/python

# Generate *_pb2.py protos with grpcio-tools==1.62.1 (Protobuf 4.25.1, compatible with protobuf 4/5/6)
# via an isolated Python 3.12 tool env so generated protos don't require protobuf 7.x at runtime.
RUN uv run --no-project --python 3.12 --with grpcio-tools==1.62.1 --with mypy-protobuf==3.5.0 python gen_protos.py

# Build Cython extensions wheel, repair for manylinux_2_31, and smoke-test in a clean venv
RUN python3.15 -m pip wheel --no-build-isolation --no-deps -w dist . && \
    auditwheel repair --plat manylinux_2_31_aarch64 -w repaired_dist dist/*.whl && \
    /opt/python3.15/bin/python3.15 -m venv /tmp/test_venv && \
    uv pip install --python /tmp/test_venv/bin/python3.15 --only-binary=:all: repaired_dist/*.whl && \
    (cd /tmp && /tmp/test_venv/bin/python3.15 -c 'import apache_beam as beam; from apache_beam.coders import coder_impl; from apache_beam.testing.util import assert_that, equal_to; assert coder_impl.__file__.endswith(".so"), f"Expected compiled Cython ext, got {coder_impl.__file__}"; p = beam.Pipeline(); res = p | beam.Create([1, 2, 3]) | beam.Map(lambda x: x * 2); assert_that(res, equal_to([2, 4, 6])); p.run().wait_until_finish(); print("SUCCESS: apache-beam", beam.__version__, "verified with Cython extensions on Python 3.15!")') && \
    mkdir -p /mnt/export && cp repaired_dist/*.whl /mnt/export/

FROM scratch AS apache-beam
COPY --from=build /mnt/export /wheels
