#!/usr/bin/env bash
# Hermetic macOS ARM64 build for tensorflow-metadata 1.19.0.1 (Python 3.15).

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../../.." && pwd)"
# shellcheck source=../../../common/macos_arm64/lib/hermetic_env.sh
source "${REPO_ROOT}/common/macos_arm64/lib/hermetic_env.sh"

ensure_isolated_tools
print_macos_env_summary
init_bazel_cache_args

GIT_REPO="${GIT_REPO:-https://github.com/andersensam/tensorflow-metadata.git}"
GIT_BRANCH="${GIT_BRANCH:-tensorflow_r2.21.0.1}"

BUILD_DIR="${WORK_ROOT}/tensorflow-metadata-1.19.0.1"
rm -rf "${BUILD_DIR}"
mkdir -p "${BUILD_DIR}"

echo ">>> Cloning tensorflow-metadata (${GIT_BRANCH})"
git clone --depth 1 --branch "${GIT_BRANCH}" "${GIT_REPO}" "${BUILD_DIR}/tensorflow-metadata"
cd "${BUILD_DIR}/tensorflow-metadata"

{
  echo "build --repo_env DEVELOPER_DIR=\"${DEVELOPER_DIR}\""
  echo "build --action_env DEVELOPER_DIR=\"${DEVELOPER_DIR}\""
  echo "build --repo_env MACOSX_DEPLOYMENT_TARGET=\"${MACOSX_DEPLOYMENT_TARGET}\""
  echo "build --action_env MACOSX_DEPLOYMENT_TARGET=\"${MACOSX_DEPLOYMENT_TARGET}\""
  echo "build --macos_minimum_os=${MACOSX_DEPLOYMENT_TARGET}"
  echo "build --host_macos_minimum_os=${MACOSX_DEPLOYMENT_TARGET}"
  if [[ ${#BAZEL_CACHE_ARGS[@]} -gt 0 ]]; then
    for arg in "${BAZEL_CACHE_ARGS[@]}"; do
      echo "build ${arg}"
    done
  fi
} >> .bazelrc

"${PYTHON_BIN}" setup.py bdist_wheel

RAW_WHL="$(ls -1 dist/*.whl | head -n 1)"
"${REPO_ROOT}/common/macos_arm64/lib/audit_wheel.sh" \
  --wheel "${RAW_WHL}" \
  --out-dir "${WHEELS_OUT_DIR}" \
  --pure-python \
  --smoke-cmd 'import tensorflow_metadata; from tensorflow_metadata.proto.v0 import schema_pb2; s = schema_pb2.Schema(); print("SUCCESS: tensorflow_metadata", tensorflow_metadata.__version__, "verified on macOS Python 3.15!")'

rm -rf "${BUILD_DIR}"
