#!/usr/bin/env bash
# Hermetic macOS ARM64 build for jsonpath-rw 1.4.0 (Python 3.15).

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../../.." && pwd)"
# shellcheck source=../../../common/macos_arm64/lib/hermetic_env.sh
source "${REPO_ROOT}/common/macos_arm64/lib/hermetic_env.sh"

ensure_isolated_tools
print_macos_env_summary

uv pip install --python "${PYTHON_BIN}" setuptools wheel

SDIST_URL="${SDIST_URL:-https://files.pythonhosted.org/packages/71/7c/45001b1f19af8c4478489fbae4fc657b21c4c669d7a5a036a86882581d85/jsonpath-rw-1.4.0.tar.gz}"
SDIST_SHA256="05c471281c45ae113f6103d1268ec7a4831a2e96aa80de45edc89b11fac4fbec"

BUILD_DIR="${WORK_ROOT}/jsonpath-rw-1.4.0"
rm -rf "${BUILD_DIR}"
mkdir -p "${BUILD_DIR}"
cd "${BUILD_DIR}"

echo ">>> Downloading and verifying jsonpath-rw 1.4.0"
curl -fsSL -o jsonpath-rw-1.4.0.tar.gz "${SDIST_URL}"
echo "${SDIST_SHA256}  jsonpath-rw-1.4.0.tar.gz" | shasum -a 256 -c -
tar -xzf jsonpath-rw-1.4.0.tar.gz
cd jsonpath-rw-1.4.0

"${PYTHON_BIN}" -m pip wheel --no-build-isolation --no-deps -w dist .

RAW_WHL="$(ls -1 dist/*.whl | head -n 1)"
"${REPO_ROOT}/common/macos_arm64/lib/audit_wheel.sh" \
  --wheel "${RAW_WHL}" \
  --out-dir "${WHEELS_OUT_DIR}" \
  --pure-python \
  --smoke-cmd 'import jsonpath_rw; expr = jsonpath_rw.parse("foo[*].baz"); assert [m.value for m in expr.find({"foo": [{"baz": 1}, {"baz": 2}]})] == [1, 2]; print("SUCCESS: jsonpath-rw 1.4.0 verified on macOS Python 3.15!", jsonpath_rw.__file__)'

rm -rf "${BUILD_DIR}"
