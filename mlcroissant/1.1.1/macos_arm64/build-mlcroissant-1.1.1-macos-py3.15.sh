#!/usr/bin/env bash
# Hermetic macOS ARM64 build for mlcroissant 1.1.1 (Python 3.15).

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../../.." && pwd)"
# shellcheck source=../../../common/macos_arm64/lib/hermetic_env.sh
source "${REPO_ROOT}/common/macos_arm64/lib/hermetic_env.sh"

ensure_isolated_tools
print_macos_env_summary

uv pip install --python "${PYTHON_BIN}" setuptools wheel

GIT_REPO="${GIT_REPO:-https://github.com/mlcommons/croissant.git}"
GIT_BRANCH="${GIT_BRANCH:-v1.1.1}"

BUILD_DIR="${WORK_ROOT}/mlcroissant-1.1.1"
rm -rf "${BUILD_DIR}"
mkdir -p "${BUILD_DIR}"

echo ">>> Cloning and building mlcroissant ${GIT_BRANCH}"
git clone --depth 1 --branch "${GIT_BRANCH}" "${GIT_REPO}" "${BUILD_DIR}/croissant"
cd "${BUILD_DIR}/croissant/python/mlcroissant"

"${PYTHON_BIN}" -m pip wheel --no-build-isolation --no-deps -w dist .

RAW_WHL="$(ls -1 dist/*.whl | head -n 1)"
"${REPO_ROOT}/common/macos_arm64/lib/audit_wheel.sh" \
  --wheel "${RAW_WHL}" \
  --out-dir "${WHEELS_OUT_DIR}" \
  --pure-python \
  --smoke-cmd 'import mlcroissant as mlc; assert hasattr(mlc, "Dataset") and hasattr(mlc, "Metadata"); print("SUCCESS: mlcroissant 1.1.1 verified on macOS Python 3.15!", mlc.__file__)'

rm -rf "${BUILD_DIR}"
