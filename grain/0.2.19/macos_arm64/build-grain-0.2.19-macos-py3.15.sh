#!/usr/bin/env bash
# Hermetic macOS ARM64 build for grain 0.2.19 (Python 3.15).

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../../.." && pwd)"
# shellcheck source=../../../common/macos_arm64/lib/hermetic_env.sh
source "${REPO_ROOT}/common/macos_arm64/lib/hermetic_env.sh"

ensure_isolated_tools
print_macos_env_summary
init_bazel_cache_args

GIT_REPO="${GIT_REPO:-https://github.com/andersensam/grain.git}"
GIT_BRANCH="${GIT_BRANCH:-0.2.19}"
EXTRA_LOCKFILE_HASHES="${EXTRA_LOCKFILE_HASHES:-}"
WHEELS_INDEX_URL="${WHEELS_INDEX_URL:-https://storage.googleapis.com/axlearn-wheels/py3.15/wheels.html}"

BUILD_DIR="${WORK_ROOT}/grain-0.2.19"
rm -rf "${BUILD_DIR}"
mkdir -p "${BUILD_DIR}"

echo ">>> Cloning grain ${GIT_BRANCH}"
git clone --depth 1 --branch "${GIT_BRANCH}" "${GIT_REPO}" "${BUILD_DIR}/grain"
cd "${BUILD_DIR}/grain"

inject_lockfile_hashes "${EXTRA_LOCKFILE_HASHES}" "test_requirements_lock_3_15.txt"
if [[ -n "${WHEELS_INDEX_URL}" ]]; then
  "${PYTHON_BIN}" - "${WHEELS_INDEX_URL}" MODULE.bazel <<'PYEOF'
import re, sys
url, path = sys.argv[1].strip(), sys.argv[2]
if url:
    text = open(path).read()
    text = re.sub(r"https://storage\.googleapis\.com/axlearn-wheels/(?:py3\.15/)?wheels\.html", url, text)
    open(path, "w").write(text)
PYEOF
fi

BAZEL_COMMON_ARGS=(
  -c opt
  --incompatible_default_to_explicit_init_py
  --enable_platform_specific_config
  --@rules_python//python/config_settings:python_version="${PYTHON_VERSION}"
  --action_env PYTHON_VERSION="${PYTHON_VERSION}"
  --action_env PYTHON_BIN_PATH="${PYTHON_STANDALONE_BIN}"
  --repo_env MACOSX_DEPLOYMENT_TARGET="${MACOSX_DEPLOYMENT_TARGET}"
  --action_env MACOSX_DEPLOYMENT_TARGET="${MACOSX_DEPLOYMENT_TARGET}"
  --repo_env DEVELOPER_DIR="${DEVELOPER_DIR}"
  --action_env DEVELOPER_DIR="${DEVELOPER_DIR}"
  --macos_minimum_os="${MACOSX_DEPLOYMENT_TARGET}"
  --host_macos_minimum_os="${MACOSX_DEPLOYMENT_TARGET}"
  --cxxopt=-std=c++17
  --host_cxxopt=-std=c++17
  --cxxopt=-Wno-deprecated-declarations
  --host_cxxopt=-Wno-deprecated-declarations
  --cxxopt=-Wno-parentheses
  --host_cxxopt=-Wno-parentheses
  --cxxopt=-Wno-sign-compare
  --host_cxxopt=-Wno-sign-compare
)
if [[ ${#BAZEL_CACHE_ARGS[@]} -gt 0 ]]; then
  BAZEL_COMMON_ARGS+=("${BAZEL_CACHE_ARGS[@]}")
fi

echo ">>> Building grain C++ extension and protos with Bazel"
bazel build \
  //grain/_src/python/experimental/index_shuffle/python:index_shuffle_module \
  //grain/proto:execution_summary_py_pb2 \
  "${BAZEL_COMMON_ARGS[@]}"

echo ">>> Testing grain index_shuffle with Bazel"
bazel test \
  //grain/_src/python/experimental/index_shuffle/... \
  "${BAZEL_COMMON_ARGS[@]}" \
  --verbose_failures \
  --test_output=errors

echo ">>> Staging grain wheel tree"
STAGE_DIR="${BUILD_DIR}/pkg"
"${PYTHON_BIN}" - "${STAGE_DIR}" <<'PYEOF'
import os, shutil, sys

stage = sys.argv[1]
os.makedirs(stage, exist_ok=True)
for fname in ("README.md", "setup.py", "pyproject.toml", "LICENSE"):
    shutil.copy2(fname, stage)

def copy_tree(src, dst):
    for root, dirs, files in os.walk(src):
        dirs[:] = [d for d in dirs if d != "__pycache__"]
        rel = os.path.relpath(root, src)
        tdir = dst if rel == "." else os.path.join(dst, rel)
        os.makedirs(tdir, exist_ok=True)
        for f in files:
            shutil.copy2(os.path.join(root, f), os.path.join(tdir, f))

copy_tree("grain", os.path.join(stage, "grain"))

def copy_built(src, dst):
    for root, dirs, files in os.walk(src):
        dirs[:] = [d for d in dirs if not d.endswith((".runfiles", ".venv", "_obj"))]
        for f in files:
            if f.endswith((".so", ".dylib", "_pb2.py")):
                rel = os.path.relpath(root, src)
                tdir = dst if rel == "." else os.path.join(dst, rel)
                os.makedirs(tdir, exist_ok=True)
                shutil.copy2(os.path.join(root, f), os.path.join(tdir, f))

copy_built("bazel-bin/grain", os.path.join(stage, "grain"))
PYEOF

cd "${STAGE_DIR}"
GRAIN_SKIP_EXTRA_BUILD=1 "${PYTHON_BIN}" setup.py bdist_wheel --python-tag cp315 --plat-name "${MACOS_PLAT_TAG}"

RAW_WHL="$(ls -1 dist/*.whl | head -n 1)"

# Prefer local Wave-1 array_record wheel in WHEELS_OUT_DIR, falling back to ARRAY_RECORD_WHEEL_URL / GitHub release
ARRAY_RECORD_VERSION="${ARRAY_RECORD_VERSION:-0.10.0}"
LOCAL_ARRAY_RECORD_WHL="$(ls -1 "${WHEELS_OUT_DIR}"/array_record-"${ARRAY_RECORD_VERSION}"-cp315-*arm64.whl 2>/dev/null | head -n 1 || true)"
ARRAY_RECORD_WHL="${LOCAL_ARRAY_RECORD_WHL:-${ARRAY_RECORD_WHEEL_URL:-https://github.com/andersensam/array_record/releases/download/${ARRAY_RECORD_VERSION}/array_record-${ARRAY_RECORD_VERSION}-cp315-cp315-${MACOS_PLAT_TAG}.whl}}"
if [[ -n "${ARRAY_RECORD_WHL}" ]]; then
  "${REPO_ROOT}/common/macos_arm64/lib/audit_wheel.sh" \
    --wheel "${RAW_WHL}" \
    --out-dir "${WHEELS_OUT_DIR}" \
    --smoke-dep "${ARRAY_RECORD_WHL}" \
    --smoke-cmd 'import importlib.metadata as md, os, tempfile, grain; from array_record.python import array_record_module; from grain._src.python.experimental.index_shuffle.python import index_shuffle_module; from grain.proto import execution_summary_pb2; assert grain.__version__ == "0.2.19", f"Unexpected grain version: {grain.__version__}"; assert index_shuffle_module.index_shuffle(0, 10, 42, 4) in range(11); td = tempfile.TemporaryDirectory(); p = os.path.join(td.name, "test.array_record"); w = array_record_module.ArrayRecordWriter(p, "group_size:1"); w.write(b"rec0"); w.write(b"rec1"); w.close(); ds = grain.MapDataset.source(grain.sources.ArrayRecordDataSource([p])); assert list(ds) == [b"rec0", b"rec1"]; td.cleanup(); print("SUCCESS: grain", grain.__version__, "verified with array_record", md.version("array-record"), "on macOS Python 3.15!")'
else
  "${REPO_ROOT}/common/macos_arm64/lib/audit_wheel.sh" \
    --wheel "${RAW_WHL}" \
    --out-dir "${WHEELS_OUT_DIR}" \
    --smoke-no-deps \
    --smoke-dep "absl-py" \
    --smoke-dep "cloudpickle" \
    --smoke-dep "etils[epath,epy]" \
    --smoke-dep "numpy" \
    --smoke-dep "portpicker" \
    --smoke-dep "protobuf>=5.28.3" \
    --smoke-cmd 'from grain._src.python.experimental.index_shuffle.python import index_shuffle_module; from grain.proto import execution_summary_pb2; assert index_shuffle_module.index_shuffle(0, 10, 42, 4) in range(11); print("SUCCESS: grain 0.2.19 native extension and proto verified on macOS Python 3.15!")'
fi

rm -rf "${BUILD_DIR}"
