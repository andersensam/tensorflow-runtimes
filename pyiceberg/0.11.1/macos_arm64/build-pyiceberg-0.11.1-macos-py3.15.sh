#!/usr/bin/env bash
# Hermetic macOS ARM64 build for pyiceberg 0.11.1 (Python 3.15).

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../../.." && pwd)"
# shellcheck source=../../../common/macos_arm64/lib/hermetic_env.sh
source "${REPO_ROOT}/common/macos_arm64/lib/hermetic_env.sh"

ensure_isolated_tools
print_macos_env_summary

uv pip install --python "${PYTHON_BIN}" "setuptools>=80" wheel "cython>=3.0.0,<4"

SDIST_URL="https://files.pythonhosted.org/packages/ce/f0/7616676603fdbd05ab97816337a9b31be08a5f9e1ffd636260812b217e0f/pyiceberg-0.11.1.tar.gz"
SDIST_SHA256="366fe0d5a74e3cf1d4e7cbf3c49e308da60e7835ea268667be9185388f05d7a5"

BUILD_DIR="${WORK_ROOT}/pyiceberg-0.11.1"
rm -rf "${BUILD_DIR}"
mkdir -p "${BUILD_DIR}"

echo ">>> Downloading pyiceberg 0.11.1 sdist"
curl -fsSL -o "${BUILD_DIR}/pyiceberg-0.11.1.tar.gz" "${SDIST_URL}"
echo "${SDIST_SHA256}  ${BUILD_DIR}/pyiceberg-0.11.1.tar.gz" | shasum -a 256 -c -
tar -xzf "${BUILD_DIR}/pyiceberg-0.11.1.tar.gz" -C "${BUILD_DIR}"
cd "${BUILD_DIR}/pyiceberg-0.11.1"

CIBUILDWHEEL=1 "${PYTHON_BIN}" -m pip wheel --no-build-isolation --no-deps -w dist .

RAW_WHL="$(ls -1 dist/*.whl | head -n 1)"
"${REPO_ROOT}/common/macos_arm64/lib/audit_wheel.sh" \
  --wheel "${RAW_WHL}" \
  --out-dir "${WHEELS_OUT_DIR}" \
  --smoke-cmd 'import pyiceberg; from pyiceberg.avro import decoder_fast; from pyiceberg.schema import Schema; from pyiceberg.types import NestedField, LongType; assert decoder_fast.__file__.endswith(".so"), f"Expected compiled Cython ext, got {decoder_fast.__file__}"; dec = decoder_fast.CythonBinaryDecoder(b"\x00\x01\x02\x2a"); assert [dec.read_int() for _ in range(4)] == [0, -1, 1, 21]; s = Schema(NestedField(1, "id", LongType(), required=True)); assert len(s.fields) == 1; print("SUCCESS: pyiceberg", pyiceberg.__version__, "verified with Cython Avro decoder on macOS Python 3.15!", decoder_fast.__file__)'

rm -rf "${BUILD_DIR}"
