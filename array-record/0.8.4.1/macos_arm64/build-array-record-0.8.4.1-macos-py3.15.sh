#!/usr/bin/env bash
# Hermetic macOS ARM64 build for array-record 0.8.4.1 (Python 3.15).

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../../.." && pwd)"
# shellcheck source=../../../common/macos_arm64/lib/hermetic_env.sh
source "${REPO_ROOT}/common/macos_arm64/lib/hermetic_env.sh"

ensure_isolated_tools
print_macos_env_summary
init_bazel_cache_args

GIT_REPO="${GIT_REPO:-https://github.com/andersensam/array_record.git}"
GIT_BRANCH="${GIT_BRANCH:-0.8.4.1}"

BUILD_DIR="${WORK_ROOT}/array-record-0.8.4.1"
rm -rf "${BUILD_DIR}"
mkdir -p "${BUILD_DIR}"

echo ">>> Cloning array_record ${GIT_BRANCH}"
git clone --depth 1 --branch "${GIT_BRANCH}" "${GIT_REPO}" "${BUILD_DIR}/array_record"
cd "${BUILD_DIR}/array_record"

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
  --copt=-fvisibility=hidden
  --copt=-fvisibility-inlines-hidden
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

echo ">>> Building array_record with Bazel"
bazel build ... "${BAZEL_COMMON_ARGS[@]}"

echo ">>> Testing array_record with Bazel"
bazel test ... "${BAZEL_COMMON_ARGS[@]}" --verbose_failures --test_output=errors

echo ">>> Staging wheel package tree"
STAGE_DIR="${BUILD_DIR}/pkg"
"${PYTHON_BIN}" - "${STAGE_DIR}" <<'PYEOF'
import os, shutil, sys

stage = sys.argv[1]
os.makedirs(os.path.join(stage, "array_record"), exist_ok=True)
for fname in ("setup.py", "LICENSE", "MODULE.bazel"):
    shutil.copy2(fname, stage)

def copy_tree(src, dst):
    for root, dirs, files in os.walk(src):
        dirs[:] = [d for d in dirs if not d.startswith("bazel-") and d != ".git"]
        rel = os.path.relpath(root, src)
        tdir = dst if rel == "." else os.path.join(dst, rel)
        os.makedirs(tdir, exist_ok=True)
        for f in files:
            shutil.copy2(os.path.join(root, f), os.path.join(tdir, f))

copy_tree(".", os.path.join(stage, "array_record"))

def copy_built(src, dst):
    for root, dirs, files in os.walk(src):
        dirs[:] = [d for d in dirs if not d.endswith((".runfiles", ".venv", "_obj"))]
        for f in files:
            if f.endswith((".so", ".dylib", "_pb2.py")):
                rel = os.path.relpath(root, src)
                tdir = dst if rel == "." else os.path.join(dst, rel)
                os.makedirs(tdir, exist_ok=True)
                shutil.copy2(os.path.join(root, f), os.path.join(tdir, f))

copy_built("bazel-bin/cpp", os.path.join(stage, "array_record/cpp"))
copy_built("bazel-bin/python", os.path.join(stage, "array_record/python"))
PYEOF

cd "${STAGE_DIR}"
"${PYTHON_BIN}" setup.py bdist_wheel --python-tag cp315 --plat-name "${MACOS_PLAT_TAG}"

RAW_WHL="$(ls -1 dist/*.whl | head -n 1)"
"${REPO_ROOT}/common/macos_arm64/lib/audit_wheel.sh" \
  --wheel "${RAW_WHL}" \
  --out-dir "${WHEELS_OUT_DIR}" \
  --smoke-cmd 'import tempfile, os; from array_record.python import array_record_module, array_record_data_source; from array_record.python.array_record_data_source import ArrayRecordDataSource, PathLikeOrFileInstruction; p = os.path.join(tempfile.mkdtemp(), "t.arecord"); w = array_record_module.ArrayRecordWriter(p, "group_size:1"); w.write(b"hello"); w.close(); r = array_record_module.ArrayRecordReader(p); assert r.read() == b"hello"; r.close(); ds = ArrayRecordDataSource([p]); assert len(ds) == 1 and ds[0] == b"hello"; print("SUCCESS: array_record 0.8.4.1 verified on macOS Python 3.15!")'

rm -rf "${BUILD_DIR}"
