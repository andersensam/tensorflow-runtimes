#!/usr/bin/env bash
# Hermetic macOS ARM64 build for python-blosc 1.11.4 (Python 3.15).

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../../.." && pwd)"
# shellcheck source=../../../common/macos_arm64/lib/hermetic_env.sh
source "${REPO_ROOT}/common/macos_arm64/lib/hermetic_env.sh"

ensure_isolated_tools
print_macos_env_summary

uv pip install --python "${PYTHON_BIN}" setuptools scikit-build cmake ninja py-cpuinfo wheel

GIT_REPO="${GIT_REPO:-https://github.com/andersensam/python-blosc.git}"
GIT_BRANCH="${GIT_BRANCH:-1.11.4}"

BUILD_DIR="${WORK_ROOT}/blosc-1.11.4"
rm -rf "${BUILD_DIR}"
mkdir -p "${BUILD_DIR}"

echo ">>> Cloning and building python-blosc ${GIT_BRANCH}"
git clone --recurse-submodules --depth 1 --branch "${GIT_BRANCH}" "${GIT_REPO}" "${BUILD_DIR}/python-blosc"
cd "${BUILD_DIR}/python-blosc"

DISABLE_BLOSC_SSE2=1 \
  DISABLE_BLOSC_AVX2=1 \
  CMAKE_ARGS="-DCMAKE_OSX_DEPLOYMENT_TARGET=${MACOSX_DEPLOYMENT_TARGET} -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_IGNORE_PREFIX_PATH=/opt/homebrew;/usr/local" \
  "${PYTHON_BIN}" -m pip wheel --no-build-isolation --no-deps -w dist .

RAW_WHL="$(ls -1 dist/*.whl | head -n 1)"
"${REPO_ROOT}/common/macos_arm64/lib/audit_wheel.sh" \
  --wheel "${RAW_WHL}" \
  --out-dir "${WHEELS_OUT_DIR}" \
  --smoke-cmd "import blosc; data = b'hello world' * 1000; assert blosc.decompress(blosc.compress(data)) == data; print('SUCCESS: blosc', blosc.__version__, 'codecs:', blosc.compressor_list())"

rm -rf "${BUILD_DIR}"
