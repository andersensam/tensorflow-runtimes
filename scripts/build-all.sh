#!/usr/bin/env bash
# Build TensorFlow runtime images in dependency order, skipping existing local
# images unless explicitly asked to rebuild, capturing full build logs, and
# optionally running export-wheels.sh.
#
# Usage:
#   scripts/build-all.sh [options]
#   scripts/build-all-x86_64.sh [options]
#   scripts/build-all-arm64.sh [options]
#
# Selectors:
#   --arch <x86_64|arm64>          Target architecture (default: host arch)
#   --python <3.15|3.12>           Python version stack (default: 3.15)
#   --cuda <12.9|12.8>             CUDA toolchain version (default: 12.9)
#   --ubuntu <20.04|22.04>         Ubuntu base image version (default: 20.04)
#   --tf-version <2.21|2.19>       TensorFlow series for py3.12 (default: 2.21)
#   --array-record-version <0.10.0|0.8.4.1>
#                                  ArrayRecord version for py3.15 (default: 0.10.0; py3.12 uses 0.8.4.1)
#   --grain-version <0.2.19|0.2.14>
#                                  Grain version for py3.15 (default: 0.2.19)
#   --stage <base|wave1|deps|wave2|wave3|all>
#                                  Build up through this stage (default: all)
#   --targets <csv>                Build only these targets (in canonical dependency order),
#                                  e.g. python,llvm,cuda,h5py,dm-tree,blosc,editdistance,array-record,tensorflow
#   --skip <csv>                   Skip specific target names (comma-separated)
#
# Build-arg forwarding (only passed to Dockerfiles declaring each ARG):
#   --git-build-number <val>       Passed as --build-arg GIT_BUILD_NUMBER=<val> (or env GIT_BUILD_NUMBER)
#   --bazel-build-number <val>     Passed as --build-arg BAZEL_BUILD_NUMBER=<val> (or env BAZEL_BUILD_NUMBER)
#   --extra-lockfile-hashes <val>  Passed as --build-arg EXTRA_LOCKFILE_HASHES=<val> (or env EXTRA_LOCKFILE_HASHES)
#   --tf-wheel-url <url>           Passed as --build-arg TF_WHEEL_URL=<url> (or env TF_WHEEL_URL)
#   --array-record-wheel-url <url> Passed as --build-arg ARRAY_RECORD_WHEEL_URL=<url> (or env ARRAY_RECORD_WHEEL_URL)
#   --wheels-index-url <url>       Passed as --build-arg WHEELS_INDEX_URL=<url> (or env WHEELS_INDEX_URL;
#                                  default: py3.15/wheels.html for py3.15, wheels.html for py3.12)
#
# Rebuild / cache / logging controls:
#   --rebuild                      Force rebuild of all selected targets even if image exists locally
#   --rebuild-targets <csv>        Force rebuild only these target names (comma-separated)
#   --no-cache                     Pass --no-cache to docker build
#   --log-dir <dir>                Directory for per-target & combined build logs
#                                  (default: <repo>/build-logs/<timestamp>-<arch>-py<ver>-cuda<ver>)
#   --no-logs                      Disable writing log files to disk
#   --progress <plain|auto|tty>    Docker BuildKit progress mode (default: plain)
#   --dry-run                      Print build plan and commands without executing docker build
#
# Export handoff (runs scripts/export-wheels.sh after builds succeed):
#   --export                       Run export-wheels.sh after building
#   --export-tag <name[:tag]>      Tag for runnable export image (default: export)
#   --export-output <dir>          Also extract /wheels directly to <dir>
#   --export-strict                Pass --strict to export-wheels.sh
#
#   -h, --help                     Show this help message

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

ARCH=""
PYTHON_VERSION="3.15"
CUDA_VERSION="12.9"
UBUNTU_VERSION="20.04"
TF_VERSION="2.21"
ARRAY_RECORD_VERSION="${ARRAY_RECORD_VERSION:-}"
GRAIN_VERSION="${GRAIN_VERSION:-0.2.19}"
STAGE="all"
TARGETS_CSV=""
SKIP_CSV=""

GIT_BUILD_NUMBER="${GIT_BUILD_NUMBER:-}"
BAZEL_BUILD_NUMBER="${BAZEL_BUILD_NUMBER:-}"
EXTRA_LOCKFILE_HASHES="${EXTRA_LOCKFILE_HASHES:-}"
TF_WHEEL_URL="${TF_WHEEL_URL:-}"
ARRAY_RECORD_WHEEL_URL="${ARRAY_RECORD_WHEEL_URL:-}"
WHEELS_INDEX_URL="${WHEELS_INDEX_URL:-}"

REBUILD_ALL=0
REBUILD_TARGETS_CSV=""
NO_CACHE=0
DRY_RUN=0

LOG_DIR=""
SAVE_LOGS=1
PROGRESS_MODE="plain"

RUN_EXPORT=0
EXPORT_TAG="export"
EXPORT_OUTPUT=""
EXPORT_STRICT=0

usage() {
  sed -n '2,52p' "$0" | sed 's/^# \{0,1\}//'
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --arch)
      ARCH="${2:-}"
      shift 2
      ;;
    --python)
      PYTHON_VERSION="${2:-}"
      shift 2
      ;;
    --cuda)
      CUDA_VERSION="${2:-}"
      shift 2
      ;;
    --ubuntu)
      UBUNTU_VERSION="${2:-}"
      shift 2
      ;;
    --tf-version)
      TF_VERSION="${2:-}"
      shift 2
      ;;
    --array-record-version)
      ARRAY_RECORD_VERSION="${2:-}"
      shift 2
      ;;
    --grain-version)
      GRAIN_VERSION="${2:-}"
      shift 2
      ;;
    --stage)
      STAGE="${2:-}"
      shift 2
      ;;
    --targets)
      TARGETS_CSV="${2:-}"
      shift 2
      ;;
    --skip)
      SKIP_CSV="${2:-}"
      shift 2
      ;;
    --git-build-number)
      GIT_BUILD_NUMBER="${2:-}"
      shift 2
      ;;
    --bazel-build-number)
      BAZEL_BUILD_NUMBER="${2:-}"
      shift 2
      ;;
    --extra-lockfile-hashes)
      EXTRA_LOCKFILE_HASHES="${2:-}"
      shift 2
      ;;
    --tf-wheel-url)
      TF_WHEEL_URL="${2:-}"
      shift 2
      ;;
    --array-record-wheel-url)
      ARRAY_RECORD_WHEEL_URL="${2:-}"
      shift 2
      ;;
    --wheels-index-url)
      WHEELS_INDEX_URL="${2:-}"
      shift 2
      ;;
    --rebuild)
      REBUILD_ALL=1
      shift
      ;;
    --rebuild-targets)
      REBUILD_TARGETS_CSV="${2:-}"
      shift 2
      ;;
    --no-cache)
      NO_CACHE=1
      shift
      ;;
    --log-dir)
      LOG_DIR="${2:-}"
      shift 2
      ;;
    --no-logs)
      SAVE_LOGS=0
      shift
      ;;
    --progress)
      PROGRESS_MODE="${2:-}"
      shift 2
      ;;
    --dry-run)
      DRY_RUN=1
      shift
      ;;
    --export)
      RUN_EXPORT=1
      shift
      ;;
    --export-tag)
      EXPORT_TAG="${2:-}"
      shift 2
      ;;
    --export-output)
      EXPORT_OUTPUT="${2:-}"
      shift 2
      ;;
    --export-strict)
      EXPORT_STRICT=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Error: unknown argument: $1" >&2
      usage >&2
      exit 1
      ;;
  esac
done

if [[ -z "${ARCH}" ]]; then
  case "$(uname -m)" in
    x86_64|amd64) ARCH="x86_64" ;;
    aarch64|arm64) ARCH="arm64" ;;
    *)
      echo "Error: unsupported host architecture '$(uname -m)'; specify --arch x86_64|arm64" >&2
      exit 1
      ;;
  esac
fi

case "${ARCH}" in
  x86_64)
    EXTRA_TAG=""
    DOCKER_PLATFORM="linux/amd64"
    ;;
  arm64)
    EXTRA_TAG="-arm64"
    DOCKER_PLATFORM="linux/arm64"
    ;;
  *)
    echo "Error: --arch must be 'x86_64' or 'arm64' (got '${ARCH}')" >&2
    exit 1
    ;;
esac

case "${UBUNTU_VERSION}" in
  20.04|22.04) ;;
  *)
    echo "Error: --ubuntu must be '20.04' or '22.04' (got '${UBUNTU_VERSION}')" >&2
    exit 1
    ;;
esac

case "${CUDA_VERSION}" in
  12.9|12.8) ;;
  *)
    echo "Error: --cuda must be '12.9' or '12.8' (got '${CUDA_VERSION}')" >&2
    exit 1
    ;;
esac

case "${TF_VERSION}" in
  2.21|2.19) ;;
  *)
    echo "Error: --tf-version must be '2.21' or '2.19' (got '${TF_VERSION}')" >&2
    exit 1
    ;;
esac

if [[ -z "${ARRAY_RECORD_VERSION}" ]]; then
  if [[ "${PYTHON_VERSION}" == "3.15" ]]; then
    ARRAY_RECORD_VERSION="0.10.0"
  else
    ARRAY_RECORD_VERSION="0.8.4.1"
  fi
fi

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

case "${STAGE}" in
  base|wave1|deps|wave2|wave3|all) ;;
  *)
    echo "Error: --stage must be base, wave1 (or deps), wave2, wave3, or all (got '${STAGE}')" >&2
    exit 1
    ;;
esac

case "${PROGRESS_MODE}" in
  plain|auto|tty) ;;
  *)
    echo "Error: --progress must be plain, auto, or tty (got '${PROGRESS_MODE}')" >&2
    exit 1
    ;;
esac

# Helper: check membership in comma-separated list
csv_contains() {
  local csv="$1"
  local needle="$2"
  [[ ",${csv}," == *",${needle},"* ]]
}

# Build canonical ordered table of steps: "name|stage|rel_dockerfile|image_tag"
STEPS=()
add_step() {
  STEPS+=("$1|$2|$3|$4")
}

ARCH_DIR="linux_${ARCH}"
OS_DIR="ubuntu${UBUNTU_VERSION}"

case "${PYTHON_VERSION}" in
  3.15)
    if [[ "${UBUNTU_VERSION}" != "20.04" || "${CUDA_VERSION}" != "12.9" ]]; then
      echo "Error: Python 3.15 runtimes only target --ubuntu 20.04 and --cuda 12.9." >&2
      exit 1
    fi
    if [[ "${TF_VERSION}" != "2.21" ]]; then
      echo "Error: Python 3.15 runtimes only target --tf-version 2.21." >&2
      exit 1
    fi
    if [[ -z "${WHEELS_INDEX_URL}" ]]; then
      WHEELS_INDEX_URL="https://storage.googleapis.com/axlearn-wheels/py3.15/wheels.html"
    fi
    TAG_SUFFIX="ubuntu20.04-py3.15${EXTRA_TAG}"

    # Base toolchain: python -> llvm -> cuda
    add_step "python" "base" \
      "common/${ARCH_DIR}/ubuntu20.04/python-3.15/python-3.15-ubuntu20.04.Dockerfile" \
      "python:3.15-ubuntu20.04${EXTRA_TAG}"
    add_step "llvm" "base" \
      "common/${ARCH_DIR}/ubuntu20.04/llvm-22.1.7/llvm-22.1.7-ubuntu20.04-py3.15.Dockerfile" \
      "llvm:22.1.7-${TAG_SUFFIX}"
    add_step "cuda" "base" \
      "common/${ARCH_DIR}/ubuntu20.04/cuda-12.9-toolchain/cuda-12.9-toolchain-ubuntu20.04-py3.15.Dockerfile" \
      "cuda-12.9-toolchain:${TAG_SUFFIX}"

    # Wave 1: independent cp315 dependency wheels
    add_step "h5py" "wave1" \
      "h5py/3.16.0/${ARCH_DIR}/ubuntu20.04/h5py-3.16.0-ubuntu20.04-py3.15.Dockerfile" \
      "h5py:3.16.0-${TAG_SUFFIX}"
    add_step "dm-tree" "wave1" \
      "dm-tree/0.1.10/${ARCH_DIR}/ubuntu20.04/dm-tree-0.1.10-ubuntu20.04-py3.15.Dockerfile" \
      "dm-tree:0.1.10-${TAG_SUFFIX}"
    add_step "blosc" "wave1" \
      "blosc/1.11.4/${ARCH_DIR}/ubuntu20.04/blosc-1.11.4-ubuntu20.04-py3.15.Dockerfile" \
      "blosc:1.11.4-${TAG_SUFFIX}"
    add_step "editdistance" "wave1" \
      "editdistance/0.8.1/${ARCH_DIR}/ubuntu20.04/editdistance-0.8.1-ubuntu20.04-py3.15.Dockerfile" \
      "editdistance:0.8.1-${TAG_SUFFIX}"
    add_step "mlcroissant" "wave1" \
      "mlcroissant/1.1.1/${ARCH_DIR}/ubuntu20.04/mlcroissant-1.1.1-ubuntu20.04-py3.15.Dockerfile" \
      "mlcroissant:1.1.1-${TAG_SUFFIX}"
    add_step "jsonpath-rw" "wave1" \
      "jsonpath-rw/1.4.0/${ARCH_DIR}/ubuntu20.04/jsonpath-rw-1.4.0-ubuntu20.04-py3.15.Dockerfile" \
      "jsonpath-rw:1.4.0-${TAG_SUFFIX}"
    add_step "orjson" "wave1" \
      "orjson/3.13.0/${ARCH_DIR}/ubuntu20.04/orjson-3.13.0-ubuntu20.04-py3.15.Dockerfile" \
      "orjson:3.13.0-${TAG_SUFFIX}"
    add_step "apache-beam" "wave1" \
      "apache-beam/2.78.0/${ARCH_DIR}/ubuntu20.04/apache-beam-2.78.0-ubuntu20.04-py3.15.Dockerfile" \
      "apache-beam:2.78.0-${TAG_SUFFIX}"
    add_step "pyiceberg" "wave1" \
      "pyiceberg/0.11.1/${ARCH_DIR}/ubuntu20.04/pyiceberg-0.11.1-ubuntu20.04-py3.15.Dockerfile" \
      "pyiceberg:0.11.1-${TAG_SUFFIX}"
    add_step "array-record" "wave1" \
      "array-record/${ARRAY_RECORD_VERSION}/${ARCH_DIR}/ubuntu20.04/array-record-${ARRAY_RECORD_VERSION}-ubuntu20.04-py3.15.Dockerfile" \
      "array-record:${ARRAY_RECORD_VERSION}-${TAG_SUFFIX}"

    # Wave 2: grain + TensorFlow 2.21
    add_step "grain" "wave2" \
      "grain/${GRAIN_VERSION}/${ARCH_DIR}/ubuntu20.04/grain-${GRAIN_VERSION}-ubuntu20.04-py3.15.Dockerfile" \
      "grain:${GRAIN_VERSION}-${TAG_SUFFIX}"
    add_step "tensorflow" "wave2" \
      "tensorflow/r2.21/${ARCH_DIR}/ubuntu20.04/tensorflow-r2.21.0.3-ubuntu20.04-py3.15.Dockerfile" \
      "tensorflow:r2.21.0.3-${TAG_SUFFIX}"

    # Wave 3: downstream TF packages
    add_step "tensorflow-io" "wave3" \
      "tensorflow-io/0.37.4/${ARCH_DIR}/ubuntu20.04/tensorflow-io-0.37.4-ubuntu20.04-py3.15.Dockerfile" \
      "tensorflow-io:0.37.4-${TAG_SUFFIX}"
    add_step "tensorflow-text" "wave3" \
      "tensorflow-text/r2.21/${ARCH_DIR}/ubuntu20.04/tensorflow-text-r2.21-ubuntu20.04-py3.15.Dockerfile" \
      "tensorflow-text:r2.21-${TAG_SUFFIX}"
    add_step "tensorflow-metadata" "wave3" \
      "tensorflow-metadata/1.19.0.1/${ARCH_DIR}/ubuntu20.04/tensorflow-metadata-1.19.0.1-ubuntu20.04-py3.15.Dockerfile" \
      "tensorflow-metadata:1.19.0.1-${TAG_SUFFIX}"
    ;;

  3.12)
    if [[ "${ARRAY_RECORD_VERSION}" != "0.8.4.1" ]]; then
      echo "Error: Python 3.12 runtimes only support --array-record-version 0.8.4.1." >&2
      exit 1
    fi
    if [[ -z "${WHEELS_INDEX_URL}" ]]; then
      WHEELS_INDEX_URL="https://storage.googleapis.com/axlearn-wheels/wheels.html"
    fi
    TAG_SUFFIX="${OS_DIR}${EXTRA_TAG}"
    LLVM_VER="22.1.7"
    if [[ "${CUDA_VERSION}" == "12.8" ]]; then
      LLVM_VER="20.1.7"
    fi

    # Base toolchain: python -> (llvm on ubuntu20.04) -> cuda
    add_step "python" "base" \
      "common/${ARCH_DIR}/${OS_DIR}/python-3.12/python-3.12-${OS_DIR}.Dockerfile" \
      "python:3.12-${TAG_SUFFIX}"
    if [[ "${UBUNTU_VERSION}" == "20.04" ]]; then
      add_step "llvm" "base" \
        "common/${ARCH_DIR}/ubuntu20.04/llvm-${LLVM_VER}/llvm-${LLVM_VER}-ubuntu20.04.Dockerfile" \
        "llvm:${LLVM_VER}-ubuntu20.04${EXTRA_TAG}"
    fi
    add_step "cuda" "base" \
      "common/${ARCH_DIR}/${OS_DIR}/cuda-${CUDA_VERSION}-toolchain/cuda-${CUDA_VERSION}-toolchain-${OS_DIR}.Dockerfile" \
      "cuda-${CUDA_VERSION}-toolchain:${TAG_SUFFIX}"

    if [[ "${CUDA_VERSION}" == "12.9" ]]; then
      add_step "array-record" "wave1" \
        "array-record/0.8.4.1/${ARCH_DIR}/${OS_DIR}/array-record-0.8.4.1-${OS_DIR}.Dockerfile" \
        "array-record:0.8.4.1-${TAG_SUFFIX}"
      if [[ "${TF_VERSION}" == "2.19" ]]; then
        add_step "tensorflow" "wave2" \
          "tensorflow/r2.19/${ARCH_DIR}/${OS_DIR}/tensorflow-r2.19.1.4-${OS_DIR}.Dockerfile" \
          "tensorflow:r2.19.1.4-${TAG_SUFFIX}"
      else
        add_step "tensorflow" "wave2" \
          "tensorflow/r2.21/${ARCH_DIR}/${OS_DIR}/tensorflow-r2.21.0.3-${OS_DIR}.Dockerfile" \
          "tensorflow:r2.21.0.3-${TAG_SUFFIX}"
      fi
    else
      if [[ "${TF_VERSION}" == "2.19" ]]; then
        add_step "tensorflow" "wave2" \
          "tensorflow/r2.19/${ARCH_DIR}/${OS_DIR}/tensorflow-r2.19.1.3-${OS_DIR}.Dockerfile" \
          "tensorflow:r2.19.1.3-${TAG_SUFFIX}"
        add_step "tensorflow-io" "wave3" \
          "tensorflow-io/0.37.3/${ARCH_DIR}/${OS_DIR}/tensorflow-io-0.37.3-${OS_DIR}.Dockerfile" \
          "tensorflow-io:0.37.3-${TAG_SUFFIX}"
      else
        add_step "tensorflow-io" "wave3" \
          "tensorflow-io/0.37.4/${ARCH_DIR}/${OS_DIR}/tensorflow-io-0.37.4-${OS_DIR}.Dockerfile" \
          "tensorflow-io:0.37.4-${TAG_SUFFIX}"
        add_step "tensorflow-text" "wave3" \
          "tensorflow-text/r2.21/${ARCH_DIR}/${OS_DIR}/tensorflow-text-r2.21-${OS_DIR}.Dockerfile" \
          "tensorflow-text:r2.21-${TAG_SUFFIX}"
        add_step "tensorflow-metadata" "wave3" \
          "tensorflow-metadata/1.19.0.1/${ARCH_DIR}/${OS_DIR}/tensorflow-metadata-1.19.0.1-${OS_DIR}.Dockerfile" \
          "tensorflow-metadata:1.19.0.1-${TAG_SUFFIX}"
      fi
    fi
    ;;

  *)
    echo "Error: --python must be '3.15' or '3.12' (got '${PYTHON_VERSION}')" >&2
    exit 1
    ;;
esac

stage_rank() {
  case "$1" in
    base) echo 0 ;;
    wave1|deps) echo 1 ;;
    wave2) echo 2 ;;
    wave3|all) echo 3 ;;
  esac
}

MAX_RANK="$(stage_rank "${STAGE}")"

# Validate explicit --targets, --skip, and --rebuild-targets against known step names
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
      echo "Error: unknown target '${t}' in ${label}. Valid targets for this configuration: ${KNOWN_NAMES}" >&2
      exit 1
    fi
  done
}

validate_csv_targets "--targets" "${TARGETS_CSV}"
validate_csv_targets "--skip" "${SKIP_CSV}"
validate_csv_targets "--rebuild-targets" "${REBUILD_TARGETS_CSV}"

# Check whether a Dockerfile declares a given ARG name
dockerfile_has_arg() {
  local df="$1"
  local arg_name="$2"
  grep -Eq "^[[:space:]]*ARG[[:space:]]+${arg_name}([[:space:]=]|$)" "${df}"
}

SELECTED_STEPS=()
for entry in "${STEPS[@]}"; do
  IFS='|' read -r name stg rel_df tag <<< "${entry}"
  if [[ -n "${TARGETS_CSV}" ]]; then
    if ! csv_contains "${TARGETS_CSV}" "${name}"; then
      continue
    fi
  else
    if (( "$(stage_rank "${stg}")" > MAX_RANK )); then
      continue
    fi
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

# Setup log directory (skipped during --dry-run or --no-logs)
SUMMARY_LOG=""
CLIPPED_LOGS=()
if [[ "${SAVE_LOGS}" -eq 1 && "${DRY_RUN}" -eq 0 ]]; then
  RUN_STAMP="$(date -u +%Y%m%d-%H%M%SZ)"
  if [[ -z "${LOG_DIR}" ]]; then
    LOG_DIR="${REPO_ROOT}/build-logs/${RUN_STAMP}-${ARCH}-py${PYTHON_VERSION}-cuda${CUDA_VERSION}"
    mkdir -p "${LOG_DIR}"
    ln -sfn "$(basename "${LOG_DIR}")" "${REPO_ROOT}/build-logs/latest"
  else
    mkdir -p "${LOG_DIR}"
  fi
  SUMMARY_LOG="${LOG_DIR}/summary.log"
  {
    echo "started_utc=${RUN_STAMP}"
    echo "host=$(hostname)"
    echo "arch=${ARCH}"
    echo "python=${PYTHON_VERSION}"
    echo "cuda=${CUDA_VERSION}"
    echo "ubuntu=${UBUNTU_VERSION}"
    echo "tf_version=${TF_VERSION}"
    echo "array_record_version=${ARRAY_RECORD_VERSION}"
    echo "grain_version=${GRAIN_VERSION}"
    echo "wheels_index_url=${WHEELS_INDEX_URL}"
    echo "stage=${STAGE}"
    echo "git_build_number=${GIT_BUILD_NUMBER}"
    echo "bazel_build_number=${BAZEL_BUILD_NUMBER}"
    echo "progress=${PROGRESS_MODE}"
  } > "${LOG_DIR}/metadata.txt"
fi

log_line() {
  echo "$@"
  if [[ -n "${SUMMARY_LOG}" ]]; then
    echo "$@" >> "${SUMMARY_LOG}"
  fi
}

log_line "=== Build Plan (arch=${ARCH}, python=${PYTHON_VERSION}, cuda=${CUDA_VERSION}, ubuntu=${UBUNTU_VERSION}, array-record=${ARRAY_RECORD_VERSION}, grain=${GRAIN_VERSION}, stage=${STAGE}) ==="
if [[ -n "${LOG_DIR}" && "${SAVE_LOGS}" -eq 1 && "${DRY_RUN}" -eq 0 ]]; then
  log_line "Logs directory: ${LOG_DIR}"
fi
for entry in "${SELECTED_STEPS[@]}"; do
  IFS='|' read -r name stg rel_df tag <<< "${entry}"
  df_path="${REPO_ROOT}/${rel_df}"
  if [[ ! -f "${df_path}" ]]; then
    echo "Error: Dockerfile not found: ${df_path}" >&2
    exit 1
  fi
  exists=0
  if docker image inspect "${tag}" >/dev/null 2>&1; then
    exists=1
  fi
  force=0
  if [[ "${REBUILD_ALL}" -eq 1 ]] || { [[ -n "${REBUILD_TARGETS_CSV}" ]] && csv_contains "${REBUILD_TARGETS_CSV}" "${name}"; }; then
    force=1
  fi
  if [[ "${exists}" -eq 1 && "${force}" -eq 0 ]]; then
    log_line "$(printf "  [SKIP   ] %-20s %s (already exists)" "${name}" "${tag}")"
  elif [[ "${exists}" -eq 1 && "${force}" -eq 1 ]]; then
    log_line "$(printf "  [REBUILD] %-20s %s" "${name}" "${tag}")"
  else
    log_line "$(printf "  [BUILD  ] %-20s %s" "${name}" "${tag}")"
  fi
done
log_line ""

BUILT_COUNT=0
SKIPPED_COUNT=0
STEP_IDX=0

for entry in "${SELECTED_STEPS[@]}"; do
  STEP_IDX=$((STEP_IDX + 1))
  IFS='|' read -r name stg rel_df tag <<< "${entry}"
  df_path="${REPO_ROOT}/${rel_df}"
  ctx_dir="$(dirname "${df_path}")"

  exists=0
  if docker image inspect "${tag}" >/dev/null 2>&1; then
    exists=1
  fi
  force=0
  if [[ "${REBUILD_ALL}" -eq 1 ]] || { [[ -n "${REBUILD_TARGETS_CSV}" ]] && csv_contains "${REBUILD_TARGETS_CSV}" "${name}"; }; then
    force=1
  fi

  if [[ "${exists}" -eq 1 && "${force}" -eq 0 ]]; then
    log_line ">>> Skipping ${name} (${tag} already exists locally; pass --rebuild or --rebuild-targets ${name} to force)"
    SKIPPED_COUNT=$((SKIPPED_COUNT + 1))
    continue
  fi

  cmd=(docker build --platform "${DOCKER_PLATFORM}" --progress "${PROGRESS_MODE}" -f "${df_path}" -t "${tag}")
  if [[ "${NO_CACHE}" -eq 1 ]]; then
    cmd+=(--no-cache)
  fi

  if [[ -n "${GIT_BUILD_NUMBER}" ]] && dockerfile_has_arg "${df_path}" "GIT_BUILD_NUMBER"; then
    cmd+=(--build-arg "GIT_BUILD_NUMBER=${GIT_BUILD_NUMBER}")
  fi
  if [[ -n "${BAZEL_BUILD_NUMBER}" ]] && dockerfile_has_arg "${df_path}" "BAZEL_BUILD_NUMBER"; then
    cmd+=(--build-arg "BAZEL_BUILD_NUMBER=${BAZEL_BUILD_NUMBER}")
  fi
  if [[ -n "${EXTRA_LOCKFILE_HASHES}" ]] && dockerfile_has_arg "${df_path}" "EXTRA_LOCKFILE_HASHES"; then
    cmd+=(--build-arg "EXTRA_LOCKFILE_HASHES=${EXTRA_LOCKFILE_HASHES}")
  fi
  if [[ -n "${TF_WHEEL_URL}" ]] && dockerfile_has_arg "${df_path}" "TF_WHEEL_URL"; then
    cmd+=(--build-arg "TF_WHEEL_URL=${TF_WHEEL_URL}")
  fi
  if [[ -n "${ARRAY_RECORD_VERSION}" ]] && dockerfile_has_arg "${df_path}" "ARRAY_RECORD_VERSION"; then
    cmd+=(--build-arg "ARRAY_RECORD_VERSION=${ARRAY_RECORD_VERSION}")
  fi
  if [[ -n "${ARRAY_RECORD_WHEEL_URL}" ]] && dockerfile_has_arg "${df_path}" "ARRAY_RECORD_WHEEL_URL"; then
    cmd+=(--build-arg "ARRAY_RECORD_WHEEL_URL=${ARRAY_RECORD_WHEEL_URL}")
  fi
  if [[ -n "${WHEELS_INDEX_URL}" ]] && dockerfile_has_arg "${df_path}" "WHEELS_INDEX_URL"; then
    cmd+=(--build-arg "WHEELS_INDEX_URL=${WHEELS_INDEX_URL}")
  fi

  cmd+=("${ctx_dir}")

  log_line ">>> Building ${name} (${tag}) from ${rel_df}"
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    printf "    [dry-run] %q" "${cmd[0]}"
    for arg in "${cmd[@]:1}"; do
      printf " %q" "${arg}"
    done
    printf "\n"
  elif [[ "${SAVE_LOGS}" -eq 1 ]]; then
    target_log="$(printf "%s/%02d-%s.log" "${LOG_DIR}" "${STEP_IDX}" "${name}")"
    log_line "    Log: ${target_log}"
    start_ts="$(date +%s)"
    rc=0
    "${cmd[@]}" 2>&1 | tee "${target_log}" || rc=$?
    end_ts="$(date +%s)"
    elapsed=$((end_ts - start_ts))
    if grep -q "output clipped, log limit" "${target_log}" 2>/dev/null; then
      CLIPPED_LOGS+=("${target_log}")
    fi
    if [[ "${rc}" -ne 0 ]]; then
      log_line "!!! FAILED ${name} (exit ${rc}) after ${elapsed}s — full log: ${target_log}"
      if [[ ${#CLIPPED_LOGS[@]} -gt 0 ]]; then
        echo "" >&2
        echo "Note: BuildKit clipped a step's log at its 2 MiB daemon limit." >&2
        echo "To disable the 2 MiB cap permanently on this host's dockerd:" >&2
        echo "  sudo mkdir -p /etc/systemd/system/docker.service.d" >&2
        echo '  printf "[Service]\nEnvironment=\"BUILDKIT_STEP_LOG_MAX_SIZE=-1\"\nEnvironment=\"BUILDKIT_STEP_LOG_MAX_SPEED=-1\"\n" | sudo tee /etc/systemd/system/docker.service.d/buildkit-logs.conf' >&2
        echo "  sudo systemctl daemon-reload && sudo systemctl restart docker" >&2
      fi
      exit "${rc}"
    fi
    log_line "    Completed ${name} in ${elapsed}s"
  else
    "${cmd[@]}"
  fi
  BUILT_COUNT=$((BUILT_COUNT + 1))
done

log_line ""
log_line "=== Build Summary: ${BUILT_COUNT} built, ${SKIPPED_COUNT} skipped ==="
if [[ -n "${LOG_DIR}" && "${SAVE_LOGS}" -eq 1 && "${DRY_RUN}" -eq 0 ]]; then
  log_line "Saved logs under: ${LOG_DIR}"
fi

if [[ ${#CLIPPED_LOGS[@]} -gt 0 ]]; then
  log_line ""
  log_line "WARNING: BuildKit clipped step output at its 2 MiB daemon cap in:"
  for lf in "${CLIPPED_LOGS[@]}"; do
    log_line "  - ${lf}"
  done
  log_line "To disable BuildKit's 2 MiB per-step log cap on this host's dockerd:"
  log_line "  sudo mkdir -p /etc/systemd/system/docker.service.d"
  log_line '  printf "[Service]\nEnvironment=\"BUILDKIT_STEP_LOG_MAX_SIZE=-1\"\nEnvironment=\"BUILDKIT_STEP_LOG_MAX_SPEED=-1\"\n" | sudo tee /etc/systemd/system/docker.service.d/buildkit-logs.conf'
  log_line "  sudo systemctl daemon-reload && sudo systemctl restart docker"
fi

if [[ "${RUN_EXPORT}" -eq 1 ]]; then
  export_cmd=(
    "${SCRIPT_DIR}/export-wheels.sh"
    --arch "${ARCH}"
    --python "${PYTHON_VERSION}"
    --cuda "${CUDA_VERSION}"
    --ubuntu "${UBUNTU_VERSION}"
    --tf-version "${TF_VERSION}"
    --array-record-version "${ARRAY_RECORD_VERSION}"
    --grain-version "${GRAIN_VERSION}"
    --tag "${EXPORT_TAG}"
  )
  if [[ "${STAGE}" == "wave1" || "${STAGE}" == "deps" ]]; then
    export_cmd+=(--wave 1)
  else
    export_cmd+=(--wave all)
  fi
  if [[ -n "${EXPORT_OUTPUT}" ]]; then
    export_cmd+=(--output "${EXPORT_OUTPUT}")
  fi
  if [[ "${EXPORT_STRICT}" -eq 1 ]]; then
    export_cmd+=(--strict)
  fi

  log_line ""
  log_line ">>> Running exporter..."
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    printf "    [dry-run] %q" "${export_cmd[0]}"
    for arg in "${export_cmd[@]:1}"; do
      printf " %q" "${arg}"
    done
    printf "\n"
  elif [[ "${SAVE_LOGS}" -eq 1 ]]; then
    export_log="${LOG_DIR}/export.log"
    log_line "    Log: ${export_log}"
    "${export_cmd[@]}" 2>&1 | tee "${export_log}"
  else
    "${export_cmd[@]}"
  fi
fi
