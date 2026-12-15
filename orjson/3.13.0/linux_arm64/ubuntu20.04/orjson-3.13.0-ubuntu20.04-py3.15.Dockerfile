# syntax=docker/dockerfile:1

ARG TARGET=orjson
ARG BASE_IMAGE=cuda-12.9-toolchain:ubuntu20.04-py3.15-arm64

FROM --platform=linux/arm64 ${BASE_IMAGE} AS build

WORKDIR /workspace

# Compile C helper (yyjson) with LLVM 22.1.7
ENV CC=/opt/llvm/bin/clang CXX=/opt/llvm/bin/clang++
ENV CARGO_HOME=/root/.cargo RUSTUP_HOME=/root/.rustup
ENV PATH="/root/.cargo/bin:${PATH}"

# Install Rust toolchain (>=1.95 required by orjson 3.13.0) and maturin + auditwheel
RUN curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --profile minimal --default-toolchain stable && \
    rustc --version && cargo --version && \
    uv pip install "maturin>=1,<2" auditwheel patchelf && \
    uv cache clean

# Download and verify orjson 3.13.0 sdist (includes vendored crates and yyjson)
ARG SDIST_URL="https://files.pythonhosted.org/packages/f2/72/380b97dc45bd162d23afe5194721ef678d9eac7cfaa549fe2873f7f0a518/orjson-3.13.0.tar.gz"
ARG SDIST_SHA256="d1de5eb04485110c5da4c657e49168995d55e076b1ce60f1a042e254f4186c4f"
RUN curl -fsSL -o orjson-3.13.0.tar.gz "${SDIST_URL}" && \
    echo "${SDIST_SHA256}  orjson-3.13.0.tar.gz" | sha256sum -c - && \
    tar -xzf orjson-3.13.0.tar.gz
WORKDIR /workspace/orjson-3.13.0

# Build with maturin against Python 3.15 on GLIBC 2.31, repair with auditwheel, and smoke-test
RUN maturin build --release --offline \
        --interpreter /opt/python3.15/bin/python3.15 \
        --compatibility off \
        --out dist && \
    auditwheel repair --plat manylinux_2_31_aarch64 -w repaired_dist dist/*.whl && \
    /opt/python3.15/bin/python3.15 -m venv /tmp/test_venv && \
    uv pip install --python /tmp/test_venv/bin/python3.15 repaired_dist/*.whl && \
    (cd /tmp && /tmp/test_venv/bin/python3.15 -c 'import orjson; obj = {"a": 1, "b": [True, "hi", None], "c": 3.14}; raw = orjson.dumps(obj); assert orjson.loads(raw) == obj; print("SUCCESS: orjson", orjson.__version__, "verified on Python 3.15!", orjson.__file__)') && \
    mkdir -p /mnt/export && cp repaired_dist/*.whl /mnt/export/

FROM scratch AS orjson
COPY --from=build /mnt/export /wheels
