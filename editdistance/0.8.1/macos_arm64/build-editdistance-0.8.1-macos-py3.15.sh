#!/usr/bin/env bash
# Hermetic macOS ARM64 build for editdistance 0.8.1 (Python 3.15).

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../../.." && pwd)"
# shellcheck source=../../../common/macos_arm64/lib/hermetic_env.sh
source "${REPO_ROOT}/common/macos_arm64/lib/hermetic_env.sh"

ensure_isolated_tools
print_macos_env_summary

uv pip install --python "${PYTHON_BIN}" pdm-backend "Cython>=3.0" setuptools wheel

GIT_REPO="${GIT_REPO:-https://github.com/roy-ht/editdistance.git}"
GIT_BRANCH="${GIT_BRANCH:-v0.8.1}"

BUILD_DIR="${WORK_ROOT}/editdistance-0.8.1"
rm -rf "${BUILD_DIR}"
mkdir -p "${BUILD_DIR}"

echo ">>> Cloning and building editdistance ${GIT_BRANCH}"
git clone --depth 1 --branch "${GIT_BRANCH}" "${GIT_REPO}" "${BUILD_DIR}/editdistance"
cd "${BUILD_DIR}/editdistance"

"${PYTHON_BIN}" -m pip wheel --no-build-isolation --no-deps -w dist .

RAW_WHL="$(ls -1 dist/*.whl | head -n 1)"
"${REPO_ROOT}/common/macos_arm64/lib/audit_wheel.sh" \
  --wheel "${RAW_WHL}" \
  --out-dir "${WHEELS_OUT_DIR}" \
  --smoke-cmd "import editdistance; assert editdistance.eval('banana', 'bahama') == 2; assert editdistance.eval(['spam', 'egg'], ['spam', 'ham']) == 1; assert editdistance.distance('kitten', 'sitting') == 3; print('SUCCESS: editdistance 0.8.1 verified on Python 3.15!')"

rm -rf "${BUILD_DIR}"
