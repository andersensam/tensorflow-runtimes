#!/usr/bin/env bash
# Shared hermetic macOS ARM64 (Apple Silicon) build environment for Python 3.15.
#
# Designed to run identically inside an ephemeral Tart macOS VM or on a local
# Apple Silicon Mac while preventing host OS / Xcode / Homebrew contamination.
#
# Key environment overrides:
#   MACOSX_DEPLOYMENT_TARGET  Minimum macOS version (default: 12.0)
#   PYTHON_FULL_VERSION       Standalone CPython version installed by uv (default: 3.15.3)
#   BAZELISK_VERSION          Bazelisk release version (default: 1.29.0)
#   XCODE_VERSION             Optional pinned Xcode version (e.g. 16.3 -> /Applications/Xcode_16.3.app)
#   DEVELOPER_DIR             Explicit Xcode Developer directory override
#   MACOS_TOOLS_DIR           Isolated tool root (default: ${HOME}/.tf-runtimes-tools-py3.15)
#   WORK_ROOT                 Scratch build directory on local APFS disk (default: /tmp/tf-runtimes-work)
#   WHEELS_OUT_DIR            Destination directory for audited wheels (default: ${PWD}/wheels)
#   BAZEL_DISK_CACHE          Optional local/VirtioFS Bazel --disk_cache directory
#   BAZEL_REMOTE_CACHE        Optional remote Bazel --remote_cache URL (e.g. https://storage.googleapis.com/...)

set -euo pipefail

export MACOSX_DEPLOYMENT_TARGET="${MACOSX_DEPLOYMENT_TARGET:-12.0}"
export PYTHON_VERSION="${PYTHON_VERSION:-3.15}"
export PYTHON_FULL_VERSION="${PYTHON_FULL_VERSION:-3.15.3}"
export BAZELISK_VERSION="${BAZELISK_VERSION:-1.29.0}"
export MACOS_PLAT_TAG="macosx_${MACOSX_DEPLOYMENT_TARGET//./_}_arm64"
export MACOS_TOOLS_DIR="${MACOS_TOOLS_DIR:-${HOME}/.tf-runtimes-tools-py${PYTHON_VERSION}}"
export WORK_ROOT="${WORK_ROOT:-/tmp/tf-runtimes-work}"
export WHEELS_OUT_DIR="${WHEELS_OUT_DIR:-${PWD}/wheels}"

# Resolve and pin DEVELOPER_DIR before sanitizing PATH
if [[ -z "${DEVELOPER_DIR:-}" ]]; then
  if [[ -n "${XCODE_VERSION:-}" && -d "/Applications/Xcode_${XCODE_VERSION}.app/Contents/Developer" ]]; then
    export DEVELOPER_DIR="/Applications/Xcode_${XCODE_VERSION}.app/Contents/Developer"
  elif [[ -n "${XCODE_VERSION:-}" && -d "/Applications/Xcode-${XCODE_VERSION}.app/Contents/Developer" ]]; then
    export DEVELOPER_DIR="/Applications/Xcode-${XCODE_VERSION}.app/Contents/Developer"
  elif [[ -d "/Applications/Xcode.app/Contents/Developer" ]]; then
    export DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"
  elif command -v xcode-select >/dev/null 2>&1; then
    export DEVELOPER_DIR="$(xcode-select -p)"
  fi
fi

# Quarantine host Homebrew (/opt/homebrew) and /usr/local so builds cannot
# silently link against host-installed dylibs or headers.
unset CPATH C_INCLUDE_PATH CPLUS_INCLUDE_PATH LIBRARY_PATH SDKROOT
unset DYLD_LIBRARY_PATH DYLD_FALLBACK_LIBRARY_PATH DYLD_INSERT_LIBRARIES
unset PKG_CONFIG_PATH PYTHONPATH PYTHONHOME HOMEBREW_PREFIX HOMEBREW_CELLAR CC_OPT_FLAGS

export UV_PYTHON_INSTALL_DIR="${MACOS_TOOLS_DIR}/python"
export UV_CACHE_DIR="${MACOS_TOOLS_DIR}/uv-cache"
export UV_TOOL_DIR="${MACOS_TOOLS_DIR}/uv-tools"
export UV_PYTHON_PREFERENCE="only-managed"

export VENV_DIR="${MACOS_TOOLS_DIR}/venv-py${PYTHON_VERSION}"
export PATH="${VENV_DIR}/bin:${MACOS_TOOLS_DIR}/bin:/usr/bin:/bin:/usr/sbin:/sbin"

MACOS_SDK_PATH="$(xcrun --sdk macosx --show-sdk-path 2>/dev/null || true)"
export CMAKE_OSX_DEPLOYMENT_TARGET="${MACOSX_DEPLOYMENT_TARGET}"
export CMAKE_OSX_ARCHITECTURES="arm64"
export CMAKE_IGNORE_PREFIX_PATH="/opt/homebrew;/usr/local"
export ARCHFLAGS="-arch arm64"

ensure_macos_arm64() {
  if [[ "$(uname -s)" != "Darwin" || "$(uname -m)" != "arm64" ]]; then
    echo "Error: macos_arm64 build scripts must run on an Apple Silicon macOS host/VM (got $(uname -s)/$(uname -m))." >&2
    exit 1
  fi
  if [[ -z "${DEVELOPER_DIR:-}" || ! -d "${DEVELOPER_DIR}" ]]; then
    echo "Error: Xcode Developer directory not found. Install Xcode or set DEVELOPER_DIR." >&2
    exit 1
  fi
}

ensure_isolated_tools() {
  ensure_macos_arm64
  mkdir -p "${MACOS_TOOLS_DIR}/bin" "${WORK_ROOT}" "${WHEELS_OUT_DIR}"

  # 1. Install standalone uv binary into MACOS_TOOLS_DIR/bin (no Homebrew)
  if [[ ! -x "${MACOS_TOOLS_DIR}/bin/uv" ]]; then
    echo ">>> Installing standalone uv into ${MACOS_TOOLS_DIR}/bin"
    local tmp_uv
    tmp_uv="$(mktemp -d)"
    curl -fsSL "https://github.com/astral-sh/uv/releases/latest/download/uv-aarch64-apple-darwin.tar.gz" -o "${tmp_uv}/uv.tar.gz"
    tar -xzf "${tmp_uv}/uv.tar.gz" -C "${tmp_uv}"
    cp "${tmp_uv}"/uv-*/uv "${MACOS_TOOLS_DIR}/bin/uv"
    chmod +x "${MACOS_TOOLS_DIR}/bin/uv"
    rm -rf "${tmp_uv}"
  fi

  # 2. Install Bazelisk darwin-arm64 into MACOS_TOOLS_DIR/bin
  if [[ ! -x "${MACOS_TOOLS_DIR}/bin/bazel" ]]; then
    echo ">>> Installing Bazelisk ${BAZELISK_VERSION} into ${MACOS_TOOLS_DIR}/bin"
    curl -fsSL \
      "https://github.com/bazelbuild/bazelisk/releases/download/v${BAZELISK_VERSION}/bazelisk-darwin-arm64" \
      -o "${MACOS_TOOLS_DIR}/bin/bazel"
    chmod +x "${MACOS_TOOLS_DIR}/bin/bazel"
  fi

  # 3. Install hermetic standalone CPython 3.15.3 via uv (python-build-standalone)
  if ! "${MACOS_TOOLS_DIR}/bin/uv" python find "${PYTHON_FULL_VERSION}" >/dev/null 2>&1; then
    echo ">>> Installing hermetic Python ${PYTHON_FULL_VERSION} via uv"
    "${MACOS_TOOLS_DIR}/bin/uv" python install "${PYTHON_FULL_VERSION}"
  fi
  export PYTHON_STANDALONE_BIN="$("${MACOS_TOOLS_DIR}/bin/uv" python find "${PYTHON_FULL_VERSION}")"

  # 4. Create isolated build venv with base wheel & Mach-O repair tooling
  if [[ ! -x "${VENV_DIR}/bin/python" ]]; then
    echo ">>> Creating isolated build venv at ${VENV_DIR}"
    "${MACOS_TOOLS_DIR}/bin/uv" venv --python "${PYTHON_STANDALONE_BIN}" --seed "${VENV_DIR}"
  fi
  export PYTHON_BIN="${VENV_DIR}/bin/python"

  if ! "${PYTHON_BIN}" -c "import delocate, wheel, setuptools" >/dev/null 2>&1; then
    "${MACOS_TOOLS_DIR}/bin/uv" pip install --python "${PYTHON_BIN}" \
      setuptools wheel delocate packaging
  fi
}

print_macos_env_summary() {
  echo "=== Hermetic macOS ARM64 Environment ==="
  echo "  macOS version            : $(sw_vers -productVersion 2>/dev/null || echo unknown) ($(sw_vers -buildVersion 2>/dev/null || echo unknown))"
  echo "  DEVELOPER_DIR            : ${DEVELOPER_DIR:-unset}"
  echo "  Xcode version            : $(xcodebuild -version 2>/dev/null | tr '\n' ' ' || echo unknown)"
  echo "  Xcode SDK path           : ${MACOS_SDK_PATH:-unset} (SDKROOT unset for Bazel)"
  echo "  MACOSX_DEPLOYMENT_TARGET : ${MACOSX_DEPLOYMENT_TARGET} (${MACOS_PLAT_TAG})"
  echo "  PYTHON_STANDALONE_BIN    : ${PYTHON_STANDALONE_BIN:-unset}"
  echo "  PYTHON_BIN               : ${PYTHON_BIN:-unset} ($("${PYTHON_BIN}" --version 2>/dev/null || true))"
  echo "  PATH (sanitized)         : ${PATH}"
  echo "  WHEELS_OUT_DIR           : ${WHEELS_OUT_DIR}"
}

# Inject comma-separated "pkg==ver:sha256" hashes into a pip-tools lockfile
# (identical semantics to the Linux Dockerfiles' EXTRA_LOCKFILE_HASHES hook).
inject_lockfile_hashes() {
  local entries="$1"
  local lockfile="$2"
  if [[ -z "${entries// /}" ]]; then
    return 0
  fi
  "${PYTHON_BIN}" - "${entries}" "${lockfile}" <<'PYEOF'
import re, sys
entries, path = sys.argv[1], sys.argv[2]
lines = open(path).read().splitlines(True)
for item in (x.strip() for x in entries.split(",") if x.strip()):
    spec, sha = item.split(":", 1)
    pkg, ver = spec.split("==", 1)
    pkg_norm = re.sub(r"[-_.]+", "-", pkg).lower()
    hash_str = f"--hash=sha256:{sha.removeprefix('sha256:')}"
    i = 0
    while i < len(lines):
        m = re.match(r"^([A-Za-z0-9._-]+)==([^\s\\]+)", lines[i])
        if m and re.sub(r"[-_.]+", "-", m.group(1)).lower() == pkg_norm and m.group(2) == ver:
            j = i + 1
            hashes = []
            while j < len(lines) and re.match(r"^\s+--hash=", lines[j]):
                hashes.append(lines[j].strip().rstrip("\\").strip())
                j += 1
            if hash_str not in hashes:
                hashes = sorted(set(hashes + [hash_str]))
                if not lines[i].rstrip().endswith("\\"):
                    lines[i] = lines[i].rstrip() + " \\\n"
                new_h = [f"    {h} \\\n" if k < len(hashes) - 1 else f"    {h}\n" for k, h in enumerate(hashes)]
                lines[i + 1:j] = new_h
            break
        i += 1
open(path, "w").writelines(lines)
PYEOF
}

# Populate BAZEL_CACHE_ARGS array with configured disk/remote cache flags.
init_bazel_cache_args() {
  BAZEL_CACHE_ARGS=()
  if [[ -n "${BAZEL_DISK_CACHE:-}" ]]; then
    mkdir -p "${BAZEL_DISK_CACHE}"
    BAZEL_CACHE_ARGS+=("--disk_cache=${BAZEL_DISK_CACHE}")
  fi
  if [[ -n "${BAZEL_REMOTE_CACHE:-}" ]]; then
    BAZEL_CACHE_ARGS+=("--remote_cache=${BAZEL_REMOTE_CACHE}")
    if [[ "${BAZEL_REMOTE_CACHE}" == https://storage.googleapis.com/* ]]; then
      BAZEL_CACHE_ARGS+=("--google_default_credentials")
    fi
  fi
}

# Return CPU count on macOS
macos_nproc() {
  sysctl -n hw.ncpu 2>/dev/null || echo 4
}
