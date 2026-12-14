# syntax=docker/dockerfile:1

ARG TARGET=h5py
ARG BASE_IMAGE=cuda-12.9-toolchain:ubuntu20.04-py3.15-arm64

FROM --platform=linux/arm64 ${BASE_IMAGE} AS build

WORKDIR /workspace

# Compile with LLVM 22.1.7
ENV CC=/opt/llvm/bin/clang CXX=/opt/llvm/bin/clang++

# Install Python build tooling (CMake >= 3.24, Cython, NumPy, auditwheel)
RUN uv pip install cmake "Cython>=3.0.0,<4" "numpy>=2.5.0,<3" packaging pkgconfig setuptools wheel auditwheel patchelf && \
    uv cache clean

# Build HDF5 1.14.6 from source so the repaired wheel bundles a modern libhdf5
# linked against GLIBC 2.31.
RUN curl -fsSL -o hdf5-1.14.6.tar.gz https://github.com/HDFGroup/hdf5/releases/download/hdf5_1.14.6/hdf5-1.14.6.tar.gz && \
    tar -xf hdf5-1.14.6.tar.gz && \
    cmake -S hdf5-1.14.6 -B hdf5-build \
        -DCMAKE_BUILD_TYPE=Release \
        -DBUILD_SHARED_LIBS=ON \
        -DBUILD_STATIC_LIBS=OFF \
        -DHDF5_BUILD_HL_LIB=ON \
        -DHDF5_BUILD_CPP_LIB=OFF \
        -DHDF5_BUILD_TOOLS=OFF \
        -DHDF5_BUILD_EXAMPLES=OFF \
        -DBUILD_TESTING=OFF \
        -DHDF5_ENABLE_Z_LIB_SUPPORT=ON \
        -DCMAKE_INSTALL_PREFIX=/opt/hdf5 && \
    cmake --build hdf5-build -j$(nproc) && \
    cmake --install hdf5-build && \
    rm -rf hdf5-1.14.6 hdf5-1.14.6.tar.gz hdf5-build

# Enable busting the cache and forcing a git refresh
ARG GIT_BUILD_NUMBER=0

# Clone h5py 3.16.0
RUN git clone --depth 1 --branch 3.16.0 https://github.com/h5py/h5py.git /workspace/h5py
WORKDIR /workspace/h5py

# Build and repair the manylinux_2_31 wheel with bundled libhdf5
RUN HDF5_DIR=/opt/hdf5 LD_LIBRARY_PATH=/opt/hdf5/lib \
        python3.15 -m pip wheel --no-build-isolation --no-deps -w dist . && \
    LD_LIBRARY_PATH=/opt/hdf5/lib \
        auditwheel repair --plat manylinux_2_31_aarch64 -w repaired_dist dist/*.whl && \
    rm -rf /opt/hdf5 && \
    /opt/python3.15/bin/python3.15 -m venv /tmp/test_venv && \
    /tmp/test_venv/bin/pip install repaired_dist/*.whl && \
    (cd /tmp && /tmp/test_venv/bin/python3.15 -c "import h5py, numpy as np, tempfile, os; p = os.path.join(tempfile.mkdtemp(), 't.h5'); f = h5py.File(p, 'w'); f.create_dataset('d', data=np.arange(4)); f.close(); f = h5py.File(p, 'r'); assert list(f['d'][:]) == [0, 1, 2, 3]; print('SUCCESS: h5py', h5py.__version__, 'HDF5', h5py.version.hdf5_version)") && \
    mkdir -p /mnt/export && cp repaired_dist/*.whl /mnt/export/

FROM scratch AS h5py
COPY --from=build /mnt/export /wheels
