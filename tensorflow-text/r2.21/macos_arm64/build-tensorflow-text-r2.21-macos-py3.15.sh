#!/usr/bin/env bash
# Hermetic macOS ARM64 build for tensorflow-text 2.21 (Python 3.15).

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../../.." && pwd)"
# shellcheck source=../../../common/macos_arm64/lib/hermetic_env.sh
source "${REPO_ROOT}/common/macos_arm64/lib/hermetic_env.sh"

ensure_isolated_tools
print_macos_env_summary
init_bazel_cache_args

GIT_REPO="${GIT_REPO:-https://github.com/andersensam/text.git}"
GIT_BRANCH="${GIT_BRANCH:-2.21}"
EXTRA_LOCKFILE_HASHES="${EXTRA_LOCKFILE_HASHES:-}"
WHEELS_INDEX_URL="${WHEELS_INDEX_URL:-https://storage.googleapis.com/axlearn-wheels/py3.15/wheels.html}"

BUILD_DIR="${WORK_ROOT}/tensorflow-text-r2.21"
rm -rf "${BUILD_DIR}"
mkdir -p "${BUILD_DIR}"

echo ">>> Cloning tensorflow-text (${GIT_BRANCH})"
git clone --depth 1 --branch "${GIT_BRANCH}" "${GIT_REPO}" "${BUILD_DIR}/text"
cd "${BUILD_DIR}/text"

# The text repo does not commit .bazelrc or .bazelversion (oss_scripts/configure.sh
# normally fetches them from TensorFlow); install our pinned r2.21 py3.15 versions.
cp "${SCRIPT_DIR}/text_r2.21_macos_arm64_py3.15.brc" .bazelrc
echo "7.7.0" > .bazelversion

inject_lockfile_hashes "${EXTRA_LOCKFILE_HASHES}" "oss_scripts/pip_package/requirements_lock_3_15.txt"

# Switch TF-Text op extension names from .so to .dylib on macOS (from upstream run_build.sh,
# without the x86-only -mavx flag).
sed -i '' 's/".so"/".dylib"/' tensorflow_text/tftext.bzl
while IFS= read -r -d '' pyf; do
  perl -pi -e "s/(load_library\\.load_op_library.*)\\.so'/\$1.dylib'/" "${pyf}"
done < <(find tensorflow_text/python -type f -print0)

PYTHON_SITE_PKGS="$("${PYTHON_BIN}" -c 'import sysconfig; print(sysconfig.get_paths()["purelib"])')"
{
  echo "build --action_env PYTHON_BIN_PATH=\"${PYTHON_STANDALONE_BIN}\""
  echo "build --action_env PYTHON_LIB_PATH=\"${PYTHON_SITE_PKGS}\""
  echo "build --python_path=\"${PYTHON_STANDALONE_BIN}\""
  echo "build --repo_env HERMETIC_PYTHON_VERSION=${PYTHON_VERSION}"
  echo "build --repo_env DEVELOPER_DIR=\"${DEVELOPER_DIR}\""
  echo "build --action_env DEVELOPER_DIR=\"${DEVELOPER_DIR}\""
  echo "build --repo_env MACOSX_DEPLOYMENT_TARGET=\"${MACOSX_DEPLOYMENT_TARGET}\""
  echo "build --action_env MACOSX_DEPLOYMENT_TARGET=\"${MACOSX_DEPLOYMENT_TARGET}\""
  echo "build --macos_minimum_os=${MACOSX_DEPLOYMENT_TARGET}"
  echo "build --host_macos_minimum_os=${MACOSX_DEPLOYMENT_TARGET}"
  echo "build:opt --copt=-Wno-gnu-offsetof-extensions"
  echo "build:opt --host_copt=-Wno-gnu-offsetof-extensions"
  echo "build:opt --copt=-Wno-error"
  echo "build:opt --host_copt=-Wno-error"
  echo "build:opt --copt=-Wno-c23-extensions"
  echo "build:opt --host_copt=-Wno-c23-extensions"
  echo "build:opt --copt=-Wno-macro-redefined"
  echo "build:opt --host_copt=-Wno-macro-redefined"
  echo "build --define=no_system_libs=true"
  echo "build --action_env TF_SYSTEM_LIBS=\"\""
  echo "build --spawn_strategy=darwin-sandbox"
} > .tf_configure.bazelrc

export HERMETIC_PYTHON_VERSION="${PYTHON_VERSION}"

BAZEL_ARGS=(
  --config=macos_arm64
  --macos_minimum_os="${MACOSX_DEPLOYMENT_TARGET}"
  --host_macos_minimum_os="${MACOSX_DEPLOYMENT_TARGET}"
  --experimental_repo_remote_exec
  --repo_env=USE_PYWRAP_RULES=False
  --repo_env=WHEELS_INDEX_URL="${WHEELS_INDEX_URL}"
  --verbose_failures
)
if [[ ${#BAZEL_CACHE_ARGS[@]} -gt 0 ]]; then
  BAZEL_ARGS+=("${BAZEL_CACHE_ARGS[@]}")
fi

mkdir -p "${BUILD_DIR}/dist"
echo ">>> Building tensorflow-text 2.21 macOS ARM64 Python 3.15 wheel"
bazel run "${BAZEL_ARGS[@]}" //oss_scripts/pip_package:build_pip_package -- "${BUILD_DIR}/dist"

chmod u+w "${BUILD_DIR}/dist/"*.whl
wheel tags --platform-tag="${MACOS_PLAT_TAG}" --remove "${BUILD_DIR}/dist/"*.whl

RAW_WHL="$(ls -1 "${BUILD_DIR}/dist/"*.whl | head -n 1)"
"${REPO_ROOT}/common/macos_arm64/lib/audit_wheel.sh" \
  --wheel "${RAW_WHL}" \
  --out-dir "${WHEELS_OUT_DIR}" \
  --no-delocate \
  --exclude-dylib "libtensorflow_framework.2.dylib" \
  --exclude-dylib "libtensorflow_framework.dylib" \
  --exclude-dylib "libtensorflow_framework.so"

rm -rf "${BUILD_DIR}"
