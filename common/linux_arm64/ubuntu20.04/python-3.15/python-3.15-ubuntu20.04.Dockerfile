# syntax=docker/dockerfile:1

ARG TARGET=python
ARG BASE_IMAGE=ubuntu:20.04

FROM --platform=linux/arm64 ${BASE_IMAGE} AS python-build
# Build zstd (>= 1.4.5 required by Python 3.15 compression.zstd) and Python 3.15
# with -fPIC for building LLVM later.
RUN mkdir -p /tmp/staging
WORKDIR /tmp/staging
RUN apt-get update && \
    DEBIAN_FRONTEND=noninteractive apt-get -y install build-essential zlib1g-dev libncurses5-dev libgdbm-dev \
        libnss3-dev libssl-dev libreadline-dev libffi-dev pkg-config wget \
        libbz2-dev liblzma-dev libsqlite3-dev uuid-dev libgdbm-compat-dev \
        tk-dev curl gnupg && \
    apt clean -y && \
    curl -fsSL -o zstd-1.6.0.tar.gz https://github.com/meta/zstd/releases/download/v1.6.0/zstd-1.6.0.tar.gz && \
    tar -xf zstd-1.6.0.tar.gz && \
    make -C zstd-1.6.0/lib -j$(nproc) CFLAGS="-O2 -fPIC" libzstd.a && \
    mkdir -p /tmp/zstd/include /tmp/zstd/lib && \
    cp zstd-1.6.0/lib/zstd.h zstd-1.6.0/lib/zstd_errors.h zstd-1.6.0/lib/zdict.h /tmp/zstd/include/ && \
    cp zstd-1.6.0/lib/libzstd.a /tmp/zstd/lib/ && \
    rm -rf zstd-1.6.0 zstd-1.6.0.tar.gz && \
    curl -fsSL -o Python-3.15.3.tgz https://www.python.org/ftp/python/3.15.3/Python-3.15.3.tgz && \
    tar -xf Python-3.15.3.tgz && \
    LIBZSTD_CFLAGS="-I/tmp/zstd/include" LIBZSTD_LIBS="/tmp/zstd/lib/libzstd.a" \
        ./Python-3.15.3/configure --enable-optimizations --with-ensurepip=install --prefix=/opt/python3.15 && \
    CFLAGS=-fPIC make all -j$(nproc) && \
    CFLAGS=-fPIC make altinstall -j$(nproc) && \
    /opt/python3.15/bin/python3.15 -c "import ssl, sqlite3, lzma, bz2, ctypes, compression.zstd; assert compression.zstd.decompress(compression.zstd.compress(b'ok')) == b'ok'; print('Verified Python 3.15 + zstd + OpenSSL:', ssl.OPENSSL_VERSION)" && \
    rm -rf /tmp/zstd && \
    apt-get remove -y build-essential zlib1g-dev libncurses5-dev libgdbm-dev \
        libnss3-dev libssl-dev libreadline-dev libffi-dev pkg-config wget \
        libbz2-dev liblzma-dev libsqlite3-dev uuid-dev libgdbm-compat-dev \
        tk-dev curl gnupg && \
    apt-get autoremove -y && \
    apt clean -y && \
    rm -rf ./*

FROM scratch AS python
COPY --from=python-build /opt/python3.15 /python3.15
