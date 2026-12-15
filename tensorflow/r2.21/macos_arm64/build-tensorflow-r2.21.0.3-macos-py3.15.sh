#!/usr/bin/env bash
# Hermetic macOS ARM64 build for TensorFlow 2.21.0.3 (Python 3.15).

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../../.." && pwd)"
# shellcheck source=../../../common/macos_arm64/lib/hermetic_env.sh
source "${REPO_ROOT}/common/macos_arm64/lib/hermetic_env.sh"

ensure_isolated_tools
print_macos_env_summary
init_bazel_cache_args

GIT_REPO="${GIT_REPO:-https://github.com/andersensam/tensorflow.git}"
GIT_BRANCH="${GIT_BRANCH:-r2.21}"
EXTRA_LOCKFILE_HASHES="${EXTRA_LOCKFILE_HASHES:-}"
WHEELS_INDEX_URL="${WHEELS_INDEX_URL:-https://storage.googleapis.com/axlearn-wheels/py3.15/wheels.html}"

BUILD_DIR="${WORK_ROOT}/tensorflow-r2.21"
rm -rf "${BUILD_DIR}"
mkdir -p "${BUILD_DIR}"

echo ">>> Cloning TensorFlow (${GIT_BRANCH})"
git clone --depth 1 --branch "${GIT_BRANCH}" "${GIT_REPO}" "${BUILD_DIR}/tensorflow"
cd "${BUILD_DIR}/tensorflow"

inject_lockfile_hashes "${EXTRA_LOCKFILE_HASHES}" "requirements_lock_3_15.txt"

PYTHON_SITE_PKGS="$("${PYTHON_BIN}" -c 'import sysconfig; print(sysconfig.get_paths()["purelib"])')"
{
  echo "build --action_env PYTHON_BIN_PATH=\"${PYTHON_STANDALONE_BIN}\""
  echo "build --action_env PYTHON_LIB_PATH=\"${PYTHON_SITE_PKGS}\""
  echo "build --python_path=\"${PYTHON_STANDALONE_BIN}\""
  echo "build --repo_env DEVELOPER_DIR=\"${DEVELOPER_DIR}\""
  echo "build --action_env DEVELOPER_DIR=\"${DEVELOPER_DIR}\""
  echo "build --repo_env MACOSX_DEPLOYMENT_TARGET=\"${MACOSX_DEPLOYMENT_TARGET}\""
  echo "build --action_env MACOSX_DEPLOYMENT_TARGET=\"${MACOSX_DEPLOYMENT_TARGET}\""
  echo "build --macos_minimum_os=${MACOSX_DEPLOYMENT_TARGET}"
  echo "build --host_macos_minimum_os=${MACOSX_DEPLOYMENT_TARGET}"
  cat "${SCRIPT_DIR}/tf_r2.21.0.3_macos_arm64_py3.15.brc"
} > .tf_configure.bazelrc

export HERMETIC_PYTHON_VERSION="${PYTHON_VERSION}"

BAZEL_ARGS=(
  //tensorflow/tools/pip_package:wheel
  --repo_env=WHEEL_NAME=tensorflow
  --repo_env=WHEELS_INDEX_URL="${WHEELS_INDEX_URL}"
  --config=macos_arm64
  --macos_minimum_os="${MACOSX_DEPLOYMENT_TARGET}"
  --host_macos_minimum_os="${MACOSX_DEPLOYMENT_TARGET}"
  --verbose_failures
)
if [[ ${#BAZEL_CACHE_ARGS[@]} -gt 0 ]]; then
  BAZEL_ARGS+=("${BAZEL_CACHE_ARGS[@]}")
fi

echo ">>> Building TensorFlow 2.21.0.3 macOS ARM64 Python 3.15 wheel"
bazel build "${BAZEL_ARGS[@]}"

mkdir -p "${BUILD_DIR}/wheel_stage"
cp bazel-bin/tensorflow/tools/pip_package/wheel_house/*.whl "${BUILD_DIR}/wheel_stage/"
chmod u+w "${BUILD_DIR}/wheel_stage/"*.whl
wheel tags --platform-tag="${MACOS_PLAT_TAG}" --remove "${BUILD_DIR}/wheel_stage/"*.whl

RAW_WHL="$(ls -1 "${BUILD_DIR}/wheel_stage/"*.whl | head -n 1)"

# Prefer local Wave-1 h5py wheel if available, falling back to the published cp315 release wheel
LOCAL_H5PY_WHL="$(ls -1 "${WHEELS_OUT_DIR}"/h5py-3.16.0-cp315-*arm64.whl 2>/dev/null | head -n 1 || true)"
H5PY_WHL="${LOCAL_H5PY_WHL:-${H5PY_WHEEL_URL:-https://github.com/Borklet-Labs/axlearn-wheels/releases/download/h5py-3.16.0/h5py-3.16.0-cp315-cp315-${MACOS_PLAT_TAG}.whl}}"
AUDIT_ARGS=(
  --wheel "${RAW_WHL}"
  --out-dir "${WHEELS_OUT_DIR}"
  --no-delocate
  --smoke-cmd 'import tensorflow as tf; x = tf.constant([1.0, 2.0, 3.0]); assert float(tf.reduce_sum(x).numpy()) == 6.0; print("SUCCESS: tensorflow", tf.__version__, "verified on macOS ARM64 Python 3.15!")'
)
if [[ -n "${H5PY_WHL}" ]]; then
  AUDIT_ARGS+=(--smoke-dep "${H5PY_WHL}")
fi

"${REPO_ROOT}/common/macos_arm64/lib/audit_wheel.sh" "${AUDIT_ARGS[@]}"

rm -rf "${BUILD_DIR}"
