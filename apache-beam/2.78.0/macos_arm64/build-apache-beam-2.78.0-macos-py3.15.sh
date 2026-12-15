#!/usr/bin/env bash
# Hermetic macOS ARM64 build for apache-beam 2.78.0 (Python 3.15).

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../../.." && pwd)"
# shellcheck source=../../../common/macos_arm64/lib/hermetic_env.sh
source "${REPO_ROOT}/common/macos_arm64/lib/hermetic_env.sh"

ensure_isolated_tools
print_macos_env_summary

uv pip install --python "${PYTHON_BIN}" setuptools "wheel>=0.36.0" packaging "cython>=3.2.6,<4" \
  "numpy>=1.23.2,<2.6.0" "pyyaml>=3.12,<7.0.0" "jinja2>=2.7.1,<4.0.0" "yapf==0.43.0"

GIT_REPO="${GIT_REPO:-https://github.com/andersensam/beam.git}"
GIT_BRANCH="${GIT_BRANCH:-2.78.0}"

BUILD_DIR="${WORK_ROOT}/apache-beam-2.78.0"
rm -rf "${BUILD_DIR}"
mkdir -p "${BUILD_DIR}"

echo ">>> Cloning beam (${GIT_BRANCH})"
git clone --depth 1 --branch "${GIT_BRANCH}" "${GIT_REPO}" "${BUILD_DIR}/beam"
cd "${BUILD_DIR}/beam/sdks/python"

echo ">>> Generating Beam protos with grpcio-tools==1.62.1 (Python 3.12 isolated tool env)"
uv run --no-project --python 3.12 --with grpcio-tools==1.62.1 --with mypy-protobuf==3.5.0 python gen_protos.py

"${PYTHON_BIN}" -m pip wheel --no-build-isolation --no-deps -w dist .

RAW_WHL="$(ls -1 dist/*.whl | head -n 1)"
"${REPO_ROOT}/common/macos_arm64/lib/audit_wheel.sh" \
  --wheel "${RAW_WHL}" \
  --out-dir "${WHEELS_OUT_DIR}" \
  --smoke-cmd 'import apache_beam as beam; from apache_beam.coders import coder_impl; from apache_beam.testing.util import assert_that, equal_to; assert coder_impl.__file__.endswith(".so"), f"Expected compiled Cython ext, got {coder_impl.__file__}"; p = beam.Pipeline(); res = p | beam.Create([1, 2, 3]) | beam.Map(lambda x: x * 2); assert_that(res, equal_to([2, 4, 6])); p.run().wait_until_finish(); print("SUCCESS: apache-beam", beam.__version__, "verified with Cython extensions on macOS Python 3.15!")'

rm -rf "${BUILD_DIR}"
