# syntax=docker/dockerfile:1

ARG TARGET=array-record
ARG BASE_IMAGE=cuda-12.9-toolchain:ubuntu20.04-py3.15-arm64

FROM --platform=linux/arm64 ${BASE_IMAGE} AS build

WORKDIR /workspace

# Enable busting the cache and forcing a git refresh and new bazel build
ARG GIT_BUILD_NUMBER=0
ARG TF_WHEEL_URL=""
ARG H5PY_WHEEL_URL="https://github.com/Borklet-Labs/axlearn-wheels/releases/download/h5py-3.16.0/h5py-3.16.0-cp315-cp315-manylinux_2_31_aarch64.whl"

# Compile with LLVM 22.1.7
ENV CC=/opt/llvm/bin/clang CXX=/opt/llvm/bin/clang++

# Clone array_record 0.10.0 fork (based on upstream v0.10.0 with symbol hiding fix + Python 3.15 support)
RUN git clone --depth 1 --branch 0.10.0 https://github.com/andersensam/array_record.git /workspace/array_record
WORKDIR /workspace/array_record

# Enable busting the cache and forcing just a new bazel build
ARG BAZEL_BUILD_NUMBER=0

# Build the C++ and Python extensions with Bazel
RUN --mount=type=cache,target=/root/.cache/bazel,id=bazel-cache-array-record-0.10.0-ubuntu20.04-py3.15-arm64 \
    bazel build ... \
        -c opt \
        --incompatible_default_to_explicit_init_py \
        --enable_platform_specific_config \
        --@rules_python//python/config_settings:python_version=3.15 \
        --action_env PYTHON_VERSION=3.15 \
        --action_env PYTHON_BIN_PATH=/opt/python3.15/bin/python3.15 \
        --@google_cloud_cpp//google/cloud/storage:enable_grpc_metrics=False \
        --cxxopt=-std=c++17 \
        --host_cxxopt=-std=c++17 \
        --cxxopt=-Wno-deprecated-declarations \
        --host_cxxopt=-Wno-deprecated-declarations \
        --cxxopt=-Wno-parentheses \
        --host_cxxopt=-Wno-parentheses \
        --cxxopt=-Wno-sign-compare \
        --host_cxxopt=-Wno-sign-compare

# Run Bazel tests to ensure correctness
RUN --mount=type=cache,target=/root/.cache/bazel,id=bazel-cache-array-record-0.10.0-ubuntu20.04-py3.15-arm64 \
    bazel test ... \
        -c opt \
        --incompatible_default_to_explicit_init_py \
        --enable_platform_specific_config \
        --@rules_python//python/config_settings:python_version=3.15 \
        --action_env PYTHON_VERSION=3.15 \
        --action_env PYTHON_BIN_PATH=/opt/python3.15/bin/python3.15 \
        --@google_cloud_cpp//google/cloud/storage:enable_grpc_metrics=False \
        --cxxopt=-std=c++17 \
        --host_cxxopt=-std=c++17 \
        --cxxopt=-Wno-deprecated-declarations \
        --host_cxxopt=-Wno-deprecated-declarations \
        --cxxopt=-Wno-parentheses \
        --host_cxxopt=-Wno-parentheses \
        --cxxopt=-Wno-sign-compare \
        --host_cxxopt=-Wno-sign-compare \
        --verbose_failures \
        --test_output=errors

# Reorganize files for setup.py
RUN --mount=type=cache,target=/root/.cache/bazel,id=bazel-cache-array-record-0.10.0-ubuntu20.04-py3.15-arm64 \
    python3.15 <<EOF
import os
import shutil

os.makedirs('/workspace/build/array_record', exist_ok=True)
shutil.copy('setup.py', '/workspace/build/')
shutil.copy('LICENSE', '/workspace/build/')
shutil.copy('MODULE.bazel', '/workspace/build/')

def copy_tree(src, dst):
    for root, dirs, files in os.walk(src):
        dirs[:] = [d for d in dirs if not d.startswith('bazel-') and d != '.git']
        rel_path = os.path.relpath(root, src)
        target_dir = dst if rel_path == '.' else os.path.join(dst, rel_path)
        os.makedirs(target_dir, exist_ok=True)
        for f in files:
            shutil.copy2(os.path.join(root, f), os.path.join(target_dir, f))

copy_tree('.', '/workspace/build/array_record')

def copy_built_files(src_dir, dst_dir):
    for root, dirs, files in os.walk(src_dir):
        dirs[:] = [d for d in dirs if not d.endswith('.runfiles') and not d.endswith('.venv') and not d.endswith('_obj')]
        for f in files:
            if f.endswith('.so') or f.endswith('_pb2.py'):
                rel_path = os.path.relpath(root, src_dir)
                target_dir = dst_dir if rel_path == '.' else os.path.join(dst_dir, rel_path)
                os.makedirs(target_dir, exist_ok=True)
                shutil.copy2(os.path.join(root, f), os.path.join(target_dir, f))

copy_built_files('bazel-bin/cpp', '/workspace/build/array_record/cpp')
copy_built_files('bazel-bin/python', '/workspace/build/array_record/python')
EOF

# Build, repair, and smoke-test the wheel (and optionally verify co-import with TF)
WORKDIR /workspace/build
RUN uv pip install patchelf auditwheel && \
    python3.15 setup.py bdist_wheel --python-tag cp315 && \
    auditwheel repair --plat manylinux_2_31_aarch64 -w repaired_dist dist/*.whl && \
    /opt/python3.15/bin/python3.15 -m venv /tmp/test_venv && \
    /tmp/test_venv/bin/pip install repaired_dist/*.whl && \
    (cd /tmp && /tmp/test_venv/bin/python3.15 -c 'import tempfile, os; from array_record.python import array_record_module, array_record_data_source; p = os.path.join(tempfile.mkdtemp(), "t.arecord"); w = array_record_module.ArrayRecordWriter(p, "group_size:1"); w.write(b"hello"); w.close(); r = array_record_module.ArrayRecordReader(p); assert r.read() == b"hello"; r.close(); ds = array_record_data_source.ArrayRecordDataSource([p]); assert len(ds) == 1 and ds[0] == b"hello"; print("SUCCESS: array_record 0.10.0 write/read/DataSource verified on Python 3.15!")') && \
    if [ -n "${TF_WHEEL_URL}" ]; then \
        uv pip install --python /tmp/test_venv/bin/python3.15 ${H5PY_WHEEL_URL} "${TF_WHEEL_URL}" && \
        /tmp/test_venv/bin/python3.15 -c 'import tensorflow as tf; from array_record.python import array_record_module; print("SUCCESS: array_record imported alongside tensorflow!")'; \
    fi && \
    mkdir -p /mnt/export && cp repaired_dist/*.whl /mnt/export/

FROM scratch AS array-record
COPY --from=build /mnt/export /wheels
