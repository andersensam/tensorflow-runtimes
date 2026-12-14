#!/usr/bin/env bash
# Hermetic macOS ARM64 build for tensorflow-metadata 1.19.0.1 (Python 3.15).

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../../.." && pwd)"
# shellcheck source=../../../common/macos_arm64/lib/hermetic_env.sh
source "${REPO_ROOT}/common/macos_arm64/lib/hermetic_env.sh"

ensure_isolated_tools
print_macos_env_summary

GIT_REPO="${GIT_REPO:-https://github.com/andersensam/tensorflow-metadata.git}"
GIT_BRANCH="${GIT_BRANCH:-tensorflow_r2.21.0.1}"

BUILD_DIR="${WORK_ROOT}/tensorflow-metadata-1.19.0.1"
rm -rf "${BUILD_DIR}"
mkdir -p "${BUILD_DIR}"

echo ">>> Cloning tensorflow-metadata (${GIT_BRANCH})"
git clone --depth 1 --branch "${GIT_BRANCH}" "${GIT_REPO}" "${BUILD_DIR}/tensorflow-metadata"
cd "${BUILD_DIR}/tensorflow-metadata"

"${PYTHON_BIN}" setup.py bdist_wheel

RAW_WHL="$(ls -1 dist/*.whl | head -n 1)"
"${REPO_ROOT}/common/macos_arm64/lib/audit_wheel.sh" \
  --wheel "${RAW_WHL}" \
  --out-dir "${WHEELS_OUT_DIR}" \
  --pure-python

rm -rf "${BUILD_DIR}"
