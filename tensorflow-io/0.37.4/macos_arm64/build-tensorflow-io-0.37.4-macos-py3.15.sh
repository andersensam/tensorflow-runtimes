#!/usr/bin/env bash
# Hermetic macOS ARM64 build for tensorflow-io 0.37.4 and
# tensorflow-io-gcs-filesystem 0.37.4 (Python 3.15).

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../../.." && pwd)"
# shellcheck source=../../../common/macos_arm64/lib/hermetic_env.sh
source "${REPO_ROOT}/common/macos_arm64/lib/hermetic_env.sh"

ensure_isolated_tools
print_macos_env_summary
init_bazel_cache_args

GIT_REPO="${GIT_REPO:-https://github.com/andersensam/tensorflow-io.git}"
GIT_BRANCH="${GIT_BRANCH:-tensorflow_r2.21.0.1}"

# Locate TensorFlow cp315 macOS wheel: prefer local WHEELS_OUT_DIR, fallback to TF_WHEEL_URL
LOCAL_TF_WHL="$(ls -1 "${WHEELS_OUT_DIR}"/tensorflow-2.21.0.3-cp315-*arm64.whl 2>/dev/null | head -n 1 || true)"
TF_WHEEL_SRC="${LOCAL_TF_WHL:-${TF_WHEEL_URL:-https://github.com/andersensam/tensorflow/releases/download/2.21.0.3/tensorflow-2.21.0.3-cp315-cp315-${MACOS_PLAT_TAG}.whl}}"

BUILD_DIR="${WORK_ROOT}/tensorflow-io-0.37.4"
rm -rf "${BUILD_DIR}"
mkdir -p "${BUILD_DIR}"

# Install TF wheel (--no-deps) into a dedicated scratch venv to expose headers + libtensorflow_framework.2.dylib
TF_HDR_VENV="${BUILD_DIR}/tf_hdr_venv"
uv venv --python "${PYTHON_STANDALONE_BIN}" --seed "${TF_HDR_VENV}"
uv pip install --python "${TF_HDR_VENV}/bin/python" setuptools wheel
uv pip install --python "${TF_HDR_VENV}/bin/python" --no-deps --no-index "${TF_WHEEL_SRC}"

# Locate site-packages/tensorflow without importing tensorflow (installed --no-deps)
TF_PKG_DIR="$("${TF_HDR_VENV}/bin/python" -c 'import importlib.util, pathlib; spec = importlib.util.find_spec("tensorflow"); assert spec and spec.submodule_search_locations, "tensorflow package not found"; print(pathlib.Path(spec.submodule_search_locations[0]))')"
TF_HDR_DIR="${TF_PKG_DIR}/include"
TF_LIB_NAME="libtensorflow_framework.2.dylib"
if [[ ! -f "${TF_PKG_DIR}/${TF_LIB_NAME}" ]]; then
  TF_LIB_NAME="$(cd "${TF_PKG_DIR}" && ls -1 libtensorflow_framework*.dylib | head -n 1)"
fi

echo ">>> Cloning tensorflow-io (${GIT_BRANCH})"
git clone --depth 1 --branch "${GIT_BRANCH}" "${GIT_REPO}" "${BUILD_DIR}/tensorflow-io"
cd "${BUILD_DIR}/tensorflow-io"

{
  cat "${SCRIPT_DIR}/tfio_0.37.4_macos_arm64_py3.15.brc"
  echo "build --repo_env TF_HEADER_DIR=\"${TF_HDR_DIR}\""
  echo "build --action_env TF_HEADER_DIR=\"${TF_HDR_DIR}\""
  echo "build --repo_env TF_SHARED_LIBRARY_DIR=\"${TF_PKG_DIR}\""
  echo "build --action_env TF_SHARED_LIBRARY_DIR=\"${TF_PKG_DIR}\""
  echo "build --repo_env TF_SHARED_LIBRARY_NAME=\"${TF_LIB_NAME}\""
  echo "build --action_env TF_SHARED_LIBRARY_NAME=\"${TF_LIB_NAME}\""
  echo "build --repo_env DEVELOPER_DIR=\"${DEVELOPER_DIR}\""
  echo "build --action_env DEVELOPER_DIR=\"${DEVELOPER_DIR}\""
  echo "build --repo_env MACOSX_DEPLOYMENT_TARGET=\"${MACOSX_DEPLOYMENT_TARGET}\""
  echo "build --action_env MACOSX_DEPLOYMENT_TARGET=\"${MACOSX_DEPLOYMENT_TARGET}\""
  echo "build --macos_minimum_os=${MACOSX_DEPLOYMENT_TARGET}"
  echo "build --host_macos_minimum_os=${MACOSX_DEPLOYMENT_TARGET}"
  echo "build:macos --copt=\"--target=arm64-apple-macosx${MACOSX_DEPLOYMENT_TARGET}\""
  echo "build:macos --linkopt=\"--target=arm64-apple-macosx${MACOSX_DEPLOYMENT_TARGET}\""
} > .bazelrc

export HERMETIC_PYTHON_VERSION="${PYTHON_VERSION}"

BAZEL_ARGS=(
  --noenable_bzlmod
  --copt=-fPIC
  --verbose_failures
  --spawn_strategy=darwin-sandbox
  --repo_env=HERMETIC_PYTHON_VERSION="${PYTHON_VERSION}"
  --per_file_copt=third_party/.*,external/.*@-Wno-error
  --per_file_copt=third_party/.*,external/.*@-Wno-implicit-function-declaration
  --per_file_copt=third_party/.*,external/.*@-Wno-int-conversion
  --per_file_copt=third_party/.*,external/.*@-Wno-enum-constexpr-conversion
  --per_file_copt=third_party/.*,external/.*@-Wno-private-header
)
if [[ ${#BAZEL_CACHE_ARGS[@]} -gt 0 ]]; then
  BAZEL_ARGS+=("${BAZEL_CACHE_ARGS[@]}")
fi

echo ">>> Building tensorflow-io and tensorflow-io-gcs-filesystem with Bazel"
bazel build "${BAZEL_ARGS[@]}" -- \
  "//tensorflow_io:python/ops/libtensorflow_io.so" \
  "//tensorflow_io:python/ops/libtensorflow_io_plugins.so" \
  "//tensorflow_io_gcs_filesystem/..."

echo ">>> Packaging wheels"
rm -rf build dist
mkdir -p build
cp -R -L bazel-bin/tensorflow_io build/tensorflow_io
"${TF_HDR_VENV}/bin/python" setup.py --data build bdist_wheel --plat-name "${MACOS_PLAT_TAG}"

rm -rf build
mkdir -p build
cp -R -L bazel-bin/tensorflow_io_gcs_filesystem build/tensorflow_io_gcs_filesystem
"${TF_HDR_VENV}/bin/python" setup.py --data build bdist_wheel --project tensorflow-io-gcs-filesystem --plat-name "${MACOS_PLAT_TAG}"

for whl in dist/*.whl; do
  "${REPO_ROOT}/common/macos_arm64/lib/audit_wheel.sh" \
    --wheel "${whl}" \
    --out-dir "${WHEELS_OUT_DIR}" \
    --no-delocate \
    --exclude-dylib "${TF_LIB_NAME}" \
    --exclude-dylib "libtensorflow_framework.dylib" \
    --exclude-dylib "libtensorflow_framework.so"
done

rm -rf "${BUILD_DIR}"
