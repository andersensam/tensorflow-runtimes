#!/usr/bin/env bash
# Hermetic macOS ARM64 build for dm-tree 0.1.10 (Python 3.15).

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../../.." && pwd)"
# shellcheck source=../../../common/macos_arm64/lib/hermetic_env.sh
source "${REPO_ROOT}/common/macos_arm64/lib/hermetic_env.sh"

ensure_isolated_tools
print_macos_env_summary

uv pip install --python "${PYTHON_BIN}" cmake setuptools wheel

BUILD_DIR="${WORK_ROOT}/dm-tree-0.1.10"
rm -rf "${BUILD_DIR}"
mkdir -p "${BUILD_DIR}"

echo ">>> Cloning and building dm-tree 0.1.10"
git clone --depth 1 --branch 0.1.10 https://github.com/google-deepmind/tree.git "${BUILD_DIR}/tree"
cd "${BUILD_DIR}/tree"

CMAKE_BUILD_PARALLEL_LEVEL="$(macos_nproc)" \
  CMAKE_ARGS="-DCMAKE_OSX_DEPLOYMENT_TARGET=${MACOSX_DEPLOYMENT_TARGET} -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_IGNORE_PREFIX_PATH=/opt/homebrew;/usr/local" \
  "${PYTHON_BIN}" -m pip wheel --no-build-isolation --no-deps -w dist .

RAW_WHL="$(ls -1 dist/*.whl | head -n 1)"
"${REPO_ROOT}/common/macos_arm64/lib/audit_wheel.sh" \
  --wheel "${RAW_WHL}" \
  --out-dir "${WHEELS_OUT_DIR}" \
  --smoke-cmd "import tree; assert tree.flatten({'a': [1, 2], 'b': 3}) == [1, 2, 3]; print('SUCCESS: dm-tree', tree.__version__)"

rm -rf "${BUILD_DIR}"
