# syntax=docker/dockerfile:1

ARG TARGET=grain
ARG BASE_IMAGE=cuda-12.9-toolchain:ubuntu20.04-py3.15-arm64

FROM --platform=linux/arm64 ${BASE_IMAGE} AS build

WORKDIR /workspace

# Enable busting the cache and forcing a git refresh and new bazel build
ARG GIT_BUILD_NUMBER=0
ARG ARRAY_RECORD_VERSION="0.10.0"
ARG ARRAY_RECORD_WHEEL_URL="https://github.com/andersensam/array_record/releases/download/${ARRAY_RECORD_VERSION}/array_record-${ARRAY_RECORD_VERSION}-cp315-cp315-manylinux_2_31_aarch64.whl"

# Compile with LLVM 22.1.7
ENV CC=/opt/llvm/bin/clang CXX=/opt/llvm/bin/clang++

# Clone grain 0.2.19 fork with Python 3.15 Bazel toolchain updates
RUN git clone --depth 1 --branch 0.2.19 https://github.com/andersensam/grain.git /workspace/grain
WORKDIR /workspace/grain

# Enable busting the cache and forcing just a new bazel build
ARG BAZEL_BUILD_NUMBER=0
# Wheel find-links index URL matching the target Python version
ARG WHEELS_INDEX_URL="https://storage.googleapis.com/axlearn-wheels/py3.15/wheels.html"
RUN python3.15 - "${WHEELS_INDEX_URL}" MODULE.bazel <<'PYEOF'
import re, sys
url, path = sys.argv[1].strip(), sys.argv[2]
if url:
    text = open(path).read()
    text = re.sub(r"https://storage\.googleapis\.com/axlearn-wheels/(?:py3\.15/)?wheels\.html", url, text)
    open(path, "w").write(text)
PYEOF
# Optional comma-separated "pkg==ver:sha256" entries to append to the lockfile
# before building (useful when bootstrapping a new arch before pushing lockfile updates)
ARG EXTRA_LOCKFILE_HASHES=""
RUN python3.15 - "${EXTRA_LOCKFILE_HASHES}" test_requirements_lock_3_15.txt <<'PYEOF'
import re, sys
entries, path = sys.argv[1], sys.argv[2]
if not entries.strip():
    sys.exit(0)
lines = open(path).read().splitlines(True)
for item in (x.strip() for x in entries.split(",") if x.strip()):
    spec, sha = item.split(":", 1)
    pkg, ver = spec.split("==", 1)
    pkg_norm = re.sub(r"[-_.]+", "-", pkg).lower()
    hash_str = f"--hash=sha256:{sha.removeprefix('sha256:')}"
    i = 0
    while i < len(lines):
        m = re.match(r"^([A-Za-z0-9._-]+)==([^\s\\]+)", lines[i])
        if m and re.sub(r"[-_.]+", "-", m.group(1)).lower() == pkg_norm and m.group(2) == ver:
            j = i + 1
            hashes = []
            while j < len(lines) and re.match(r"^\s+--hash=", lines[j]):
                hashes.append(lines[j].strip().rstrip("\\").strip())
                j += 1
            if hash_str not in hashes:
                hashes = sorted(set(hashes + [hash_str]))
                if not lines[i].rstrip().endswith("\\"):
                    lines[i] = lines[i].rstrip() + " \\\n"
                new_h = [f"    {h} \\\n" if k < len(hashes) - 1 else f"    {h}\n" for k, h in enumerate(hashes)]
                lines[i + 1:j] = new_h
            break
        i += 1
open(path, "w").writelines(lines)
PYEOF

# Build Grain's C++ pybind11 extension and generated protobuf files with Bazel
RUN --mount=type=cache,target=/root/.cache/bazel,id=bazel-cache-grain-0.2.19-ubuntu20.04-py3.15-arm64 \
    bazel build \
        //grain/_src/python/experimental/index_shuffle/python:index_shuffle_module \
        //grain/proto:execution_summary_py_pb2 \
        -c opt \
        --incompatible_default_to_explicit_init_py \
        --enable_platform_specific_config \
        --@rules_python//python/config_settings:python_version=3.15 \
        --action_env PYTHON_VERSION=3.15 \
        --action_env PYTHON_BIN_PATH=/opt/python3.15/bin/python3.15 \
        --cxxopt=-std=c++17 \
        --host_cxxopt=-std=c++17 \
        --cxxopt=-Wno-deprecated-declarations \
        --host_cxxopt=-Wno-deprecated-declarations \
        --cxxopt=-Wno-parentheses \
        --host_cxxopt=-Wno-parentheses \
        --cxxopt=-Wno-sign-compare \
        --host_cxxopt=-Wno-sign-compare

# Run C++ and pybind11 unit tests for index_shuffle
RUN --mount=type=cache,target=/root/.cache/bazel,id=bazel-cache-grain-0.2.19-ubuntu20.04-py3.15-arm64 \
    bazel test \
        //grain/_src/python/experimental/index_shuffle/... \
        -c opt \
        --incompatible_default_to_explicit_init_py \
        --enable_platform_specific_config \
        --@rules_python//python/config_settings:python_version=3.15 \
        --action_env PYTHON_VERSION=3.15 \
        --action_env PYTHON_BIN_PATH=/opt/python3.15/bin/python3.15 \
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

# Assemble package tree with compiled .so and generated *_pb2.py
RUN --mount=type=cache,target=/root/.cache/bazel,id=bazel-cache-grain-0.2.19-ubuntu20.04-py3.15-arm64 \
    python3.15 <<EOF
import os
import shutil

os.makedirs('/workspace/build', exist_ok=True)
for fname in ('README.md', 'setup.py', 'pyproject.toml', 'LICENSE'):
    shutil.copy(fname, '/workspace/build/')

def copy_tree(src, dst):
    for root, dirs, files in os.walk(src):
        dirs[:] = [d for d in dirs if d != '__pycache__']
        rel_path = os.path.relpath(root, src)
        target_dir = dst if rel_path == '.' else os.path.join(dst, rel_path)
        os.makedirs(target_dir, exist_ok=True)
        for f in files:
            shutil.copy2(os.path.join(root, f), os.path.join(target_dir, f))

copy_tree('grain', '/workspace/build/grain')

def copy_built_files(src_dir, dst_dir):
    for root, dirs, files in os.walk(src_dir):
        dirs[:] = [d for d in dirs if not d.endswith('.runfiles') and not d.endswith('.venv') and not d.endswith('_obj')]
        for f in files:
            if f.endswith('.so') or f.endswith('_pb2.py'):
                rel_path = os.path.relpath(root, src_dir)
                target_dir = dst_dir if rel_path == '.' else os.path.join(dst_dir, rel_path)
                os.makedirs(target_dir, exist_ok=True)
                shutil.copy2(os.path.join(root, f), os.path.join(target_dir, f))

copy_built_files('bazel-bin/grain', '/workspace/build/grain')
EOF

# Build, repair, and smoke-test the manylinux_2_31 wheel
WORKDIR /workspace/build
RUN uv pip install patchelf auditwheel && \
    GRAIN_SKIP_EXTRA_BUILD=1 python3.15 setup.py bdist_wheel --python-tag cp315 && \
    auditwheel repair --plat manylinux_2_31_aarch64 -w repaired_dist dist/*.whl && \
    /opt/python3.15/bin/python3.15 -m venv /tmp/test_venv && \
    if [ -n "${ARRAY_RECORD_WHEEL_URL}" ]; then \
        uv pip install --python /tmp/test_venv/bin/python3.15 --only-binary=:all: "${ARRAY_RECORD_WHEEL_URL}" repaired_dist/*.whl && \
        (cd /tmp && /tmp/test_venv/bin/python3.15 -c 'import importlib.metadata as md, os, tempfile, grain; from array_record.python import array_record_module; from grain._src.python.experimental.index_shuffle.python import index_shuffle_module; from grain.proto import execution_summary_pb2; assert grain.__version__ == "0.2.19", f"Unexpected grain version: {grain.__version__}"; assert index_shuffle_module.index_shuffle(0, 10, 42, 4) in range(11); td = tempfile.TemporaryDirectory(); p = os.path.join(td.name, "test.array_record"); w = array_record_module.ArrayRecordWriter(p, "group_size:1"); w.write(b"rec0"); w.write(b"rec1"); w.close(); ds = grain.MapDataset.source(grain.sources.ArrayRecordDataSource([p])); assert list(ds) == [b"rec0", b"rec1"]; td.cleanup(); print("SUCCESS: grain", grain.__version__, "verified with array_record", md.version("array-record"), "on Python 3.15!")'); \
    else \
        uv pip install --python /tmp/test_venv/bin/python3.15 --only-binary=:all: absl-py cloudpickle "etils[epath,epy]" numpy portpicker "protobuf>=5.28.3" && \
        uv pip install --python /tmp/test_venv/bin/python3.15 --no-deps repaired_dist/*.whl && \
        (cd /tmp && /tmp/test_venv/bin/python3.15 -c 'from grain._src.python.experimental.index_shuffle.python import index_shuffle_module; from grain.proto import execution_summary_pb2; assert index_shuffle_module.index_shuffle(0, 10, 42, 4) in range(11); print("SUCCESS: grain 0.2.19 native extension and proto verified on Python 3.15!")'); \
    fi && \
    mkdir -p /mnt/export && cp repaired_dist/*.whl /mnt/export/

FROM scratch AS grain
COPY --from=build /mnt/export /wheels
