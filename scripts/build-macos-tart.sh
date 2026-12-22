#!/usr/bin/env bash
# Build macOS ARM64 Python 3.15 wheels inside a clean, ephemeral Tart macOS VM
# (or directly on an already-ephemeral macOS runner with --local).
#
# Mirrors scripts/build-all.sh:
#   - Builds packages in canonical Wave 1 -> Wave 2 -> Wave 3 order
#   - Skips targets whose .whl already exists in --wheels-dir unless --rebuild / --rebuild-targets is set
#   - Captures full per-target and summary logs under gitignored build-logs/
#   - Automatically destroys the ephemeral Tart VM on exit (unless --keep-vm is passed)
#
# Prerequisites (Apple Silicon Mac, macOS 13+):
#   brew install cirruslabs/cli/tart
#
# Usage:
#   scripts/build-macos-tart.sh [options]
#
# VM / runner options:
#   --vm-image <ref>               Tart OCI image or local base VM name
#                                  (default: ghcr.io/cirruslabs/macos-sequoia-xcode:16.3)
#   --cpu <N>                      VM CPU count (default: 8)
#   --memory <MB>                  VM memory in MB (default: 16384; use 32768+ for TF 2.21 if available)
#   --disk-size <GB>               VM disk size in GB (default: 200; TF 2.21 needs ~150-200 GB)
#   --boot-timeout <sec>           Max seconds to wait for tart-guest-agent (default: 180)
#   --net-softnet                  Enable stricter Tart Softnet network isolation (blocks host/LAN)
#   --keep-vm                      Keep the ephemeral VM after exit (for debugging)
#   --local                        Skip Tart VM and run hermetic scripts directly on current macOS host
#
# Build selectors:
#   --stage <wave1|deps|wave2|wave3|all>
#                                  Build up through this stage (default: all)
#   --targets <csv>                Build only these targets in dependency order
#   --skip <csv>                   Skip specific target names (comma-separated)
#   --array-record-version <0.10.0|0.8.4.1>
#                                  ArrayRecord version to build (default: 0.10.0)
#   --grain-version <0.2.19|0.2.14>
#                                  Grain version to build (default: 0.2.19)
#   --deployment-target <ver>      MACOSX_DEPLOYMENT_TARGET (default: 12.0)
#   --xcode-version <ver>          Pin Xcode version inside guest (e.g. 16.3)
#   --wheels-dir <dir>             Host output dir for built wheels (default: <repo>/wheels-macos-arm64)
#   --bazel-cache-dir <dir>        Optional host dir mounted into VM for Bazel --disk_cache
#   --bazel-remote-cache <url>     Optional Bazel --remote_cache URL (e.g. GCS bucket)
#
# Build-arg & lockfile controls:
#   --git-build-number <val>       Recorded in metadata / cache busting (or env GIT_BUILD_NUMBER)
#   --bazel-build-number <val>     Recorded in metadata / cache busting (or env BAZEL_BUILD_NUMBER)
#   --extra-lockfile-hashes <val>  Comma-separated pkg==ver:sha256 injected into grain/TF/text lockfiles
#   --auto-lockfile-hashes         Auto-compute EXTRA_LOCKFILE_HASHES from wheels in --wheels-dir
#                                  using scripts/add_wheel_hashes.py before Wave 2 & Wave 3
#   --tf-wheel-url <url>           Override TF wheel URL for tensorflow-io (if not in --wheels-dir)
#   --array-record-wheel-url <url> Override array_record wheel URL for grain (if not in --wheels-dir)
#   --wheels-index-url <url>       Override wheel find-links index URL
#                                  (default: https://storage.googleapis.com/axlearn-wheels/py3.15/wheels.html)
#
# Rebuild / logging controls:
#   --rebuild                      Force rebuild of all selected targets even if wheel exists
#   --rebuild-targets <csv>        Force rebuild only these targets (comma-separated)
#   --log-dir <dir>                Directory for build logs (default: <repo>/build-logs/<stamp>-macos-arm64-py3.15)
#   --no-logs                      Disable writing log files to disk
#   --dry-run                      Print plan and commands without starting a VM or building
#   -h, --help                     Show this help message

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

VM_IMAGE="ghcr.io/cirruslabs/macos-sequoia-xcode:16.3"
VM_CPU="8"
VM_MEMORY="16384"
VM_DISK_SIZE="200"
BOOT_TIMEOUT="180"
NET_SOFTNET=0
KEEP_VM=0
LOCAL_MODE=0

STAGE="all"
TARGETS_CSV=""
SKIP_CSV=""
ARRAY_RECORD_VERSION="${ARRAY_RECORD_VERSION:-0.10.0}"
GRAIN_VERSION="${GRAIN_VERSION:-0.2.19}"
DEPLOYMENT_TARGET="${MACOSX_DEPLOYMENT_TARGET:-12.0}"
XCODE_VERSION="${XCODE_VERSION:-}"
WHEELS_DIR="${REPO_ROOT}/wheels-macos-arm64"
BAZEL_CACHE_DIR=""
BAZEL_REMOTE_CACHE="${BAZEL_REMOTE_CACHE:-}"

GIT_BUILD_NUMBER="${GIT_BUILD_NUMBER:-}"
BAZEL_BUILD_NUMBER="${BAZEL_BUILD_NUMBER:-}"
EXTRA_LOCKFILE_HASHES="${EXTRA_LOCKFILE_HASHES:-}"
AUTO_LOCKFILE_HASHES=0
TF_WHEEL_URL="${TF_WHEEL_URL:-}"
ARRAY_RECORD_WHEEL_URL="${ARRAY_RECORD_WHEEL_URL:-}"
WHEELS_INDEX_URL="${WHEELS_INDEX_URL:-https://storage.googleapis.com/axlearn-wheels/py3.15/wheels.html}"

REBUILD_ALL=0
REBUILD_TARGETS_CSV=""
LOG_DIR=""
SAVE_LOGS=1
DRY_RUN=0

usage() {
  sed -n '2,60p' "$0" | sed 's/^# \{0,1\}//'
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --vm-image) VM_IMAGE="${2:-}"; shift 2 ;;
    --cpu) VM_CPU="${2:-}"; shift 2 ;;
    --memory) VM_MEMORY="${2:-}"; shift 2 ;;
    --disk-size) VM_DISK_SIZE="${2:-}"; shift 2 ;;
    --boot-timeout) BOOT_TIMEOUT="${2:-}"; shift 2 ;;
    --net-softnet) NET_SOFTNET=1; shift ;;
    --keep-vm) KEEP_VM=1; shift ;;
    --local) LOCAL_MODE=1; shift ;;
    --stage) STAGE="${2:-}"; shift 2 ;;
    --targets) TARGETS_CSV="${2:-}"; shift 2 ;;
    --skip) SKIP_CSV="${2:-}"; shift 2 ;;
    --array-record-version) ARRAY_RECORD_VERSION="${2:-}"; shift 2 ;;
    --grain-version) GRAIN_VERSION="${2:-}"; shift 2 ;;
    --deployment-target) DEPLOYMENT_TARGET="${2:-}"; shift 2 ;;
    --xcode-version) XCODE_VERSION="${2:-}"; shift 2 ;;
    --wheels-dir) WHEELS_DIR="${2:-}"; shift 2 ;;
    --bazel-cache-dir) BAZEL_CACHE_DIR="${2:-}"; shift 2 ;;
    --bazel-remote-cache) BAZEL_REMOTE_CACHE="${2:-}"; shift 2 ;;
    --git-build-number) GIT_BUILD_NUMBER="${2:-}"; shift 2 ;;
    --bazel-build-number) BAZEL_BUILD_NUMBER="${2:-}"; shift 2 ;;
    --extra-lockfile-hashes) EXTRA_LOCKFILE_HASHES="${2:-}"; shift 2 ;;
    --auto-lockfile-hashes) AUTO_LOCKFILE_HASHES=1; shift ;;
    --tf-wheel-url) TF_WHEEL_URL="${2:-}"; shift 2 ;;
    --array-record-wheel-url) ARRAY_RECORD_WHEEL_URL="${2:-}"; shift 2 ;;
    --wheels-index-url) WHEELS_INDEX_URL="${2:-}"; shift 2 ;;
    --rebuild) REBUILD_ALL=1; shift ;;
    --rebuild-targets) REBUILD_TARGETS_CSV="${2:-}"; shift 2 ;;
    --log-dir) LOG_DIR="${2:-}"; shift 2 ;;
    --no-logs) SAVE_LOGS=0; shift ;;
    --dry-run) DRY_RUN=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *)
      echo "Error: unknown argument: $1" >&2
      usage >&2
      exit 1
      ;;
  esac
done

case "${STAGE}" in
  wave1|deps|wave2|wave3|all) ;;
  *)
    echo "Error: --stage must be wave1 (or deps), wave2, wave3, or all (got '${STAGE}')" >&2
    exit 1
    ;;
esac

case "${ARRAY_RECORD_VERSION}" in
  0.8.4.1|0.10.0) ;;
  *)
    echo "Error: --array-record-version must be '0.10.0' or '0.8.4.1' (got '${ARRAY_RECORD_VERSION}')" >&2
    exit 1
    ;;
esac

case "${GRAIN_VERSION}" in
  0.2.19|0.2.14) ;;
  *)
    echo "Error: --grain-version must be '0.2.19' or '0.2.14' (got '${GRAIN_VERSION}')" >&2
    exit 1
    ;;
esac

csv_contains() {
  local csv="$1"
  local needle="$2"
  [[ ",${csv}," == *",${needle},"* ]]
}

stage_rank() {
  case "$1" in
    wave1|deps) echo 1 ;;
    wave2) echo 2 ;;
    wave3|all) echo 3 ;;
  esac
}

# Canonical ordered table: "name|stage|rel_script|wheel_glob"
STEPS=(
  "h5py|wave1|h5py/3.16.0/macos_arm64/build-h5py-3.16.0-macos-py3.15.sh|h5py-3.16.0-cp315-*arm64.whl"
  "dm-tree|wave1|dm-tree/0.1.10/macos_arm64/build-dm-tree-0.1.10-macos-py3.15.sh|dm_tree-0.1.10-cp315-*arm64.whl"
  "blosc|wave1|blosc/1.11.4/macos_arm64/build-blosc-1.11.4-macos-py3.15.sh|blosc-1.11.4-cp315-*arm64.whl"
  "editdistance|wave1|editdistance/0.8.1/macos_arm64/build-editdistance-0.8.1-macos-py3.15.sh|editdistance-0.8.1-cp315-*arm64.whl"
  "mlcroissant|wave1|mlcroissant/1.1.1/macos_arm64/build-mlcroissant-1.1.1-macos-py3.15.sh|mlcroissant-1.1.1-*.whl"
  "jsonpath-rw|wave1|jsonpath-rw/1.4.0/macos_arm64/build-jsonpath-rw-1.4.0-macos-py3.15.sh|jsonpath_rw-1.4.0-*.whl"
  "apache-beam|wave1|apache-beam/2.78.0/macos_arm64/build-apache-beam-2.78.0-macos-py3.15.sh|apache_beam-2.78.0-cp315-*arm64.whl"
  "pyiceberg|wave1|pyiceberg/0.11.1/macos_arm64/build-pyiceberg-0.11.1-macos-py3.15.sh|pyiceberg-0.11.1-cp315-*arm64.whl"
  "array-record|wave1|array-record/${ARRAY_RECORD_VERSION}/macos_arm64/build-array-record-${ARRAY_RECORD_VERSION}-macos-py3.15.sh|array_record-${ARRAY_RECORD_VERSION}-cp315-*arm64.whl"
  "grain|wave2|grain/${GRAIN_VERSION}/macos_arm64/build-grain-${GRAIN_VERSION}-macos-py3.15.sh|grain-${GRAIN_VERSION}-cp315-*arm64.whl"
  "tensorflow|wave2|tensorflow/r2.21/macos_arm64/build-tensorflow-r2.21.0.3-macos-py3.15.sh|tensorflow-2.21.0.3-cp315-*arm64.whl"
  "tensorflow-io|wave3|tensorflow-io/0.37.4/macos_arm64/build-tensorflow-io-0.37.4-macos-py3.15.sh|tensorflow_io-0.37.4-cp315-*arm64.whl"
  "tensorflow-text|wave3|tensorflow-text/r2.21/macos_arm64/build-tensorflow-text-r2.21-macos-py3.15.sh|tensorflow_text-2.21.*-cp315-*arm64.whl"
  "tensorflow-metadata|wave3|tensorflow-metadata/1.19.0.1/macos_arm64/build-tensorflow-metadata-1.19.0.1-macos-py3.15.sh|tensorflow_metadata-1.19.0.1-*.whl"
)

KNOWN_NAMES=""
for entry in "${STEPS[@]}"; do
  IFS='|' read -r name _ _ _ <<< "${entry}"
  KNOWN_NAMES="${KNOWN_NAMES:+${KNOWN_NAMES},}${name}"
done

validate_csv_targets() {
  local label="$1"
  local csv="$2"
  [[ -z "${csv}" ]] && return 0
  local IFS=','
  for t in ${csv}; do
    if ! csv_contains "${KNOWN_NAMES}" "${t}"; then
      echo "Error: unknown target '${t}' in ${label}. Valid targets: ${KNOWN_NAMES}" >&2
      exit 1
    fi
  done
}

validate_csv_targets "--targets" "${TARGETS_CSV}"
validate_csv_targets "--skip" "${SKIP_CSV}"
validate_csv_targets "--rebuild-targets" "${REBUILD_TARGETS_CSV}"

MAX_RANK="$(stage_rank "${STAGE}")"
SELECTED_STEPS=()
for entry in "${STEPS[@]}"; do
  IFS='|' read -r name stg rel_script whl_glob <<< "${entry}"
  if [[ -n "${TARGETS_CSV}" ]]; then
    csv_contains "${TARGETS_CSV}" "${name}" || continue
  else
    (( "$(stage_rank "${stg}")" <= MAX_RANK )) || continue
  fi
  if [[ -n "${SKIP_CSV}" ]] && csv_contains "${SKIP_CSV}" "${name}"; then
    continue
  fi
  SELECTED_STEPS+=("${entry}")
done

if [[ ${#SELECTED_STEPS[@]} -eq 0 ]]; then
  echo "Error: no targets selected." >&2
  exit 1
fi

wheel_exists() {
  local glob_pat="$1"
  compgen -G "${WHEELS_DIR}/${glob_pat}" >/dev/null 2>&1
}

# Check host prerequisites when not in --dry-run
if [[ "${DRY_RUN}" -eq 0 ]]; then
  if [[ "$(uname -s)" != "Darwin" || "$(uname -m)" != "arm64" ]]; then
    echo "Error: scripts/build-macos-tart.sh requires an Apple Silicon Mac host (got $(uname -s)/$(uname -m))." >&2
    exit 1
  fi
  if [[ "${LOCAL_MODE}" -eq 0 ]] && ! command -v tart >/dev/null 2>&1; then
    echo "Error: 'tart' CLI not found. Install with: brew install cirruslabs/cli/tart" >&2
    exit 1
  fi
fi

# Setup log directory
RUN_STAMP="$(date -u +%Y%m%d-%H%M%SZ)"
SUMMARY_LOG=""
if [[ "${SAVE_LOGS}" -eq 1 && "${DRY_RUN}" -eq 0 ]]; then
  if [[ -z "${LOG_DIR}" ]]; then
    LOG_DIR="${REPO_ROOT}/build-logs/${RUN_STAMP}-macos-arm64-py3.15"
    mkdir -p "${LOG_DIR}"
    ln -sfn "$(basename "${LOG_DIR}")" "${REPO_ROOT}/build-logs/latest"
  else
    mkdir -p "${LOG_DIR}"
  fi
  SUMMARY_LOG="${LOG_DIR}/summary.log"
  {
    echo "started_utc=${RUN_STAMP}"
    echo "host=$(hostname)"
    echo "mode=$([[ "${LOCAL_MODE}" -eq 1 ]] && echo local || echo tart)"
    echo "vm_image=${VM_IMAGE}"
    echo "vm_cpu=${VM_CPU}"
    echo "vm_memory_mb=${VM_MEMORY}"
    echo "vm_disk_gb=${VM_DISK_SIZE}"
    echo "deployment_target=${DEPLOYMENT_TARGET}"
    echo "xcode_version=${XCODE_VERSION}"
    echo "stage=${STAGE}"
    echo "array_record_version=${ARRAY_RECORD_VERSION}"
    echo "grain_version=${GRAIN_VERSION}"
    echo "wheels_index_url=${WHEELS_INDEX_URL}"
    echo "wheels_dir=${WHEELS_DIR}"
    echo "git_build_number=${GIT_BUILD_NUMBER}"
    echo "bazel_build_number=${BAZEL_BUILD_NUMBER}"
  } > "${LOG_DIR}/metadata.txt"
fi

log_line() {
  echo "$@"
  if [[ -n "${SUMMARY_LOG}" ]]; then
    echo "$@" >> "${SUMMARY_LOG}"
  fi
}

log_line "=== macOS ARM64 Python 3.15 Build Plan (mode=$([[ "${LOCAL_MODE}" -eq 1 ]] && echo local || echo tart), stage=${STAGE}, array-record=${ARRAY_RECORD_VERSION}, grain=${GRAIN_VERSION}, target=macosx_${DEPLOYMENT_TARGET//./_}_arm64) ==="
if [[ "${LOCAL_MODE}" -eq 0 ]]; then
  log_line "Tart VM image : ${VM_IMAGE} (cpu=${VM_CPU}, memory=${VM_MEMORY}MB, disk=${VM_DISK_SIZE}GB)"
fi
log_line "Wheels dir    : ${WHEELS_DIR}"
if [[ -n "${LOG_DIR}" && "${SAVE_LOGS}" -eq 1 && "${DRY_RUN}" -eq 0 ]]; then
  log_line "Logs dir      : ${LOG_DIR}"
fi

NEED_BUILD=0
for entry in "${SELECTED_STEPS[@]}"; do
  IFS='|' read -r name stg rel_script whl_glob <<< "${entry}"
  script_path="${REPO_ROOT}/${rel_script}"
  if [[ ! -f "${script_path}" ]]; then
    echo "Error: build script not found: ${script_path}" >&2
    exit 1
  fi
  exists=0
  if wheel_exists "${whl_glob}"; then
    exists=1
  fi
  force=0
  if [[ "${REBUILD_ALL}" -eq 1 ]] || { [[ -n "${REBUILD_TARGETS_CSV}" ]] && csv_contains "${REBUILD_TARGETS_CSV}" "${name}"; }; then
    force=1
  fi
  if [[ "${exists}" -eq 1 && "${force}" -eq 0 ]]; then
    log_line "$(printf "  [SKIP   ] %-20s (%s already exists)" "${name}" "${whl_glob}")"
  elif [[ "${exists}" -eq 1 && "${force}" -eq 1 ]]; then
    log_line "$(printf "  [REBUILD] %-20s %s" "${name}" "${rel_script}")"
    NEED_BUILD=$((NEED_BUILD + 1))
  else
    log_line "$(printf "  [BUILD  ] %-20s %s" "${name}" "${rel_script}")"
    NEED_BUILD=$((NEED_BUILD + 1))
  fi
done
log_line ""

if [[ "${NEED_BUILD}" -eq 0 && "${DRY_RUN}" -eq 0 ]]; then
  log_line "=== Nothing to build: all selected wheels already exist in ${WHEELS_DIR} ==="
  exit 0
fi

# Ephemeral Tart VM lifecycle management
VM_NAME="tf-py315-${RUN_STAMP}"
TART_RUN_PID=""
VM_CREATED=0

cleanup_vm() {
  if [[ "${LOCAL_MODE}" -eq 1 || "${DRY_RUN}" -eq 1 || "${VM_CREATED}" -eq 0 ]]; then
    return 0
  fi
  if [[ "${KEEP_VM}" -eq 1 ]]; then
    log_line ">>> --keep-vm set: leaving Tart VM '${VM_NAME}' intact (stop/delete manually with: tart stop ${VM_NAME} && tart delete ${VM_NAME})"
    return 0
  fi
  log_line ">>> Cleaning up ephemeral Tart VM '${VM_NAME}'..."
  tart stop --timeout 30 "${VM_NAME}" >/dev/null 2>&1 || true
  if [[ -n "${TART_RUN_PID}" ]]; then
    wait "${TART_RUN_PID}" 2>/dev/null || true
  fi
  tart delete "${VM_NAME}" >/dev/null 2>&1 || true
}
trap cleanup_vm EXIT

GUEST_REPO_ROOT="${REPO_ROOT}"
GUEST_WHEELS_DIR="${WHEELS_DIR}"
GUEST_BAZEL_CACHE_DIR="${BAZEL_CACHE_DIR}"

if [[ "${LOCAL_MODE}" -eq 0 ]]; then
  GUEST_REPO_ROOT="/Volumes/My Shared Files/repo"
  GUEST_WHEELS_DIR="/Volumes/My Shared Files/out"
  if [[ -n "${BAZEL_CACHE_DIR}" ]]; then
    GUEST_BAZEL_CACHE_DIR="/Volumes/My Shared Files/cache"
  fi

  if [[ "${DRY_RUN}" -eq 1 ]]; then
    echo ">>> [dry-run] tart clone ${VM_IMAGE} ${VM_NAME}"
    echo ">>> [dry-run] tart set ${VM_NAME} --cpu ${VM_CPU} --memory ${VM_MEMORY} --disk-size ${VM_DISK_SIZE}"
    echo ">>> [dry-run] tart run ${VM_NAME} --no-graphics --no-audio --no-clipboard --dir=repo:${REPO_ROOT}:ro --dir=out:${WHEELS_DIR}$([[ -n "${BAZEL_CACHE_DIR}" ]] && echo " --dir=cache:${BAZEL_CACHE_DIR}")$([[ "${NET_SOFTNET}" -eq 1 ]] && echo " --net-softnet")"
    echo ">>> [dry-run] tart exec ${VM_NAME} /bin/bash \"${GUEST_REPO_ROOT}/common/macos_arm64/tart/prepare-guest.sh\""
  else
    mkdir -p "${WHEELS_DIR}"
    if [[ -n "${BAZEL_CACHE_DIR}" ]]; then
      mkdir -p "${BAZEL_CACHE_DIR}"
    fi

    log_line ">>> Cloning Tart VM '${VM_NAME}' from ${VM_IMAGE}..."
    tart clone "${VM_IMAGE}" "${VM_NAME}"
    VM_CREATED=1

    log_line ">>> Configuring VM (cpu=${VM_CPU}, memory=${VM_MEMORY}MB, disk=${VM_DISK_SIZE}GB)..."
    tart set "${VM_NAME}" --cpu "${VM_CPU}" --memory "${VM_MEMORY}" --disk-size "${VM_DISK_SIZE}"

    run_args=(
      tart run "${VM_NAME}"
      --no-graphics
      --no-audio
      --no-clipboard
      "--dir=repo:${REPO_ROOT}:ro"
      "--dir=out:${WHEELS_DIR}"
    )
    if [[ -n "${BAZEL_CACHE_DIR}" ]]; then
      run_args+=("--dir=cache:${BAZEL_CACHE_DIR}")
    fi
    if [[ "${NET_SOFTNET}" -eq 1 ]]; then
      run_args+=(--net-softnet)
    fi

    TART_RUN_LOG="${LOG_DIR:+${LOG_DIR}/00-tart-vm.log}"
    TART_RUN_LOG="${TART_RUN_LOG:-/tmp/${VM_NAME}-run.log}"
    log_line ">>> Booting ephemeral VM '${VM_NAME}' (log: ${TART_RUN_LOG})..."
    "${run_args[@]}" >"${TART_RUN_LOG}" 2>&1 &
    TART_RUN_PID=$!

    # Wait for tart-guest-agent readiness
    waited=0
    until tart exec "${VM_NAME}" /usr/bin/true >/dev/null 2>&1; do
      if ! kill -0 "${TART_RUN_PID}" 2>/dev/null; then
        echo "Error: 'tart run' exited prematurely. Check ${TART_RUN_LOG}:" >&2
        tail -n 30 "${TART_RUN_LOG}" >&2 || true
        echo "Hint: On headless macOS 15+ hosts, unlock login.keychain first: security unlock-keychain login.keychain" >&2
        exit 1
      fi
      if (( waited >= BOOT_TIMEOUT )); then
        echo "Error: timed out after ${BOOT_TIMEOUT}s waiting for tart-guest-agent in '${VM_NAME}'." >&2
        exit 1
      fi
      sleep 3
      waited=$((waited + 3))
    done
    log_line ">>> Guest VM ready after ${waited}s."

    # Prepare guest (APFS resize + isolated uv/Python 3.15.3/Bazelisk/delocate)
    prep_cmd=(
      tart exec "${VM_NAME}" /usr/bin/env
      "MACOSX_DEPLOYMENT_TARGET=${DEPLOYMENT_TARGET}"
      "XCODE_VERSION=${XCODE_VERSION}"
      /bin/bash "${GUEST_REPO_ROOT}/common/macos_arm64/tart/prepare-guest.sh"
    )
    if [[ "${SAVE_LOGS}" -eq 1 ]]; then
      "${prep_cmd[@]}" 2>&1 | tee "${LOG_DIR}/00-prepare-guest.log"
    else
      "${prep_cmd[@]}"
    fi
  fi
else
  if [[ "${DRY_RUN}" -eq 0 ]]; then
    mkdir -p "${WHEELS_DIR}"
    if [[ -n "${BAZEL_CACHE_DIR}" ]]; then
      mkdir -p "${BAZEL_CACHE_DIR}"
    fi
  fi
fi

BUILT_COUNT=0
SKIPPED_COUNT=0
STEP_IDX=0

for entry in "${SELECTED_STEPS[@]}"; do
  STEP_IDX=$((STEP_IDX + 1))
  IFS='|' read -r name stg rel_script whl_glob <<< "${entry}"

  exists=0
  if wheel_exists "${whl_glob}"; then
    exists=1
  fi
  force=0
  if [[ "${REBUILD_ALL}" -eq 1 ]] || { [[ -n "${REBUILD_TARGETS_CSV}" ]] && csv_contains "${REBUILD_TARGETS_CSV}" "${name}"; }; then
    force=1
  fi

  if [[ "${exists}" -eq 1 && "${force}" -eq 0 ]]; then
    log_line ">>> Skipping ${name} (matching wheel already in ${WHEELS_DIR}; pass --rebuild or --rebuild-targets ${name} to force)"
    SKIPPED_COUNT=$((SKIPPED_COUNT + 1))
    continue
  fi

  # Compute dynamic EXTRA_LOCKFILE_HASHES from already-built wheels when requested
  STEP_LOCKFILE_HASHES="${EXTRA_LOCKFILE_HASHES}"
  if [[ "${AUTO_LOCKFILE_HASHES}" -eq 1 && "${stg}" != "wave1" && "${DRY_RUN}" -eq 0 ]]; then
    if compgen -G "${WHEELS_DIR}/*.whl" >/dev/null 2>&1; then
      AUTO_HASHES="$(python3 "${REPO_ROOT}/scripts/add_wheel_hashes.py" --wheels-dir "${WHEELS_DIR}" --print-build-arg)"
      if [[ -n "${AUTO_HASHES}" ]]; then
        STEP_LOCKFILE_HASHES="${STEP_LOCKFILE_HASHES:+${STEP_LOCKFILE_HASHES},}${AUTO_HASHES}"
      fi
    fi
  fi

  env_args=(
    "MACOSX_DEPLOYMENT_TARGET=${DEPLOYMENT_TARGET}"
    "XCODE_VERSION=${XCODE_VERSION}"
    "WHEELS_OUT_DIR=${GUEST_WHEELS_DIR}"
    "BAZEL_DISK_CACHE=${GUEST_BAZEL_CACHE_DIR}"
    "BAZEL_REMOTE_CACHE=${BAZEL_REMOTE_CACHE}"
    "GIT_BUILD_NUMBER=${GIT_BUILD_NUMBER}"
    "BAZEL_BUILD_NUMBER=${BAZEL_BUILD_NUMBER}"
    "EXTRA_LOCKFILE_HASHES=${STEP_LOCKFILE_HASHES}"
    "TF_WHEEL_URL=${TF_WHEEL_URL}"
    "ARRAY_RECORD_VERSION=${ARRAY_RECORD_VERSION}"
    "ARRAY_RECORD_WHEEL_URL=${ARRAY_RECORD_WHEEL_URL}"
    "WHEELS_INDEX_URL=${WHEELS_INDEX_URL}"
  )

  if [[ "${LOCAL_MODE}" -eq 0 ]]; then
    exec_cmd=(tart exec "${VM_NAME}" /usr/bin/env "${env_args[@]}" /bin/bash "${GUEST_REPO_ROOT}/${rel_script}")
  else
    exec_cmd=(/usr/bin/env "${env_args[@]}" /bin/bash "${REPO_ROOT}/${rel_script}")
  fi

  log_line ">>> Building ${name} via ${rel_script}"
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    printf "    [dry-run] %q" "${exec_cmd[0]}"
    for a in "${exec_cmd[@]:1}"; do
      printf " %q" "${a}"
    done
    printf "\n"
  elif [[ "${SAVE_LOGS}" -eq 1 ]]; then
    target_log="$(printf "%s/%02d-%s.log" "${LOG_DIR}" "${STEP_IDX}" "${name}")"
    log_line "    Log: ${target_log}"
    start_ts="$(date +%s)"
    rc=0
    "${exec_cmd[@]}" 2>&1 | tee "${target_log}" || rc=$?
    elapsed=$(( $(date +%s) - start_ts ))
    if [[ "${rc}" -ne 0 ]]; then
      log_line "!!! FAILED ${name} (exit ${rc}) after ${elapsed}s — full log: ${target_log}"
      exit "${rc}"
    fi
    if ! wheel_exists "${whl_glob}"; then
      log_line "!!! FAILED ${name}: command exited 0 after ${elapsed}s, but no wheel matching '${whl_glob}' was exported to ${WHEELS_DIR} — check ${target_log}"
      exit 1
    fi
    log_line "    Completed ${name} in ${elapsed}s"
  else
    "${exec_cmd[@]}"
    if ! wheel_exists "${whl_glob}"; then
      log_line "!!! FAILED ${name}: command exited 0, but no wheel matching '${whl_glob}' was exported to ${WHEELS_DIR}"
      exit 1
    fi
  fi
  BUILT_COUNT=$((BUILT_COUNT + 1))
done

log_line ""
log_line "=== macOS ARM64 Build Summary: ${BUILT_COUNT} built, ${SKIPPED_COUNT} skipped ==="
if [[ "${DRY_RUN}" -eq 0 ]]; then
  log_line "Wheels directory: ${WHEELS_DIR}"
  ls -lh "${WHEELS_DIR}"/*.whl 2>/dev/null || true
  if [[ "${SAVE_LOGS}" -eq 1 && -n "${LOG_DIR}" ]]; then
    log_line "Saved logs under: ${LOG_DIR}"
  fi
fi
