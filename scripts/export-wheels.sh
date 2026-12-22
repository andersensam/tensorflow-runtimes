#!/usr/bin/env bash
# Collect built wheel artifacts from local package Docker images into a single
# pure scratch stage ("wheels") and a runnable "export" image (ubuntu + /wheels)
# so you can run:
#
#   docker run --rm -v "$(pwd)/wheels:/mnt" -it export /bin/bash
#
# Usage:
#   scripts/export-wheels.sh --arch x86_64 [options]
#   scripts/export-wheels.sh --arch arm64  [options]
#
# Options:
#   --arch <x86_64|arm64>       Target architecture (default: host arch)
#   --python <3.15|3.12>        Python version stack (default: 3.15)
#   --cuda <12.9|12.8>          CUDA toolchain version (default: 12.9)
#   --ubuntu <20.04|22.04>      Ubuntu base version (default: 20.04)
#   --tf-version <2.21|2.19>    TensorFlow series for py3.12 (default: 2.21)
#   --array-record-version <0.10.0|0.8.4.1>
#                               ArrayRecord version for py3.15 (default: 0.10.0; py3.12 uses 0.8.4.1)
#   --grain-version <0.2.19|0.2.14>
#                               Grain version for py3.15 (default: 0.2.19)
#   --wave <1|2|3|all>          Which wave of package images to inspect (default: all)
#   --tag <name[:tag]>          Runnable export image tag (default: export)
#   --scratch-tag <name[:tag]>  Pure scratch image tag (default: auto-derived)
#   --base-image <image>        Base image for runnable export stage (default: ubuntu:<ubuntu>)
#   --output <dir>              Also export /wheels directly to a host directory via BuildKit
#   --strict                    Fail if any expected image in the selected wave(s) is missing
#   -h, --help                  Show this help message

set -euo pipefail

ARCH=""
PYTHON_VERSION="3.15"
CUDA_VERSION="12.9"
UBUNTU_VERSION="20.04"
TF_VERSION="2.21"
ARRAY_RECORD_VERSION="${ARRAY_RECORD_VERSION:-}"
GRAIN_VERSION="${GRAIN_VERSION:-0.2.19}"
WAVE="all"
EXPORT_TAG="export"
SCRATCH_TAG=""
BASE_IMAGE=""
OUTPUT_DIR=""
STRICT=0

usage() {
  sed -n '2,28p' "$0" | sed 's/^# \{0,1\}//'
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
    --wave)
      WAVE="${2:-}"
      shift 2
      ;;
    --tag)
      EXPORT_TAG="${2:-}"
      shift 2
      ;;
    --scratch-tag)
      SCRATCH_TAG="${2:-}"
      shift 2
      ;;
    --base-image)
      BASE_IMAGE="${2:-}"
      shift 2
      ;;
    --output)
      OUTPUT_DIR="${2:-}"
      shift 2
      ;;
    --strict)
      STRICT=1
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

if [[ -z "${BASE_IMAGE}" ]]; then
  BASE_IMAGE="ubuntu:${UBUNTU_VERSION}"
fi

WAVE1_IMAGES=()
WAVE2_IMAGES=()
WAVE3_IMAGES=()

case "${PYTHON_VERSION}" in
  3.15)
    if [[ "${UBUNTU_VERSION}" != "20.04" || "${CUDA_VERSION}" != "12.9" ]]; then
      echo "Error: Python 3.15 runtimes only target ubuntu 20.04 + cuda 12.9." >&2
      exit 1
    fi
    TAG_SUFFIX="ubuntu20.04-py3.15${EXTRA_TAG}"
    WAVE1_IMAGES=(
      "h5py:3.16.0-${TAG_SUFFIX}"
      "dm-tree:0.1.10-${TAG_SUFFIX}"
      "blosc:1.11.4-${TAG_SUFFIX}"
      "editdistance:0.8.1-${TAG_SUFFIX}"
      "mlcroissant:1.1.1-${TAG_SUFFIX}"
      "jsonpath-rw:1.4.0-${TAG_SUFFIX}"
      "orjson:3.13.0-${TAG_SUFFIX}"
      "apache-beam:2.78.0-${TAG_SUFFIX}"
      "pyiceberg:0.11.1-${TAG_SUFFIX}"
      "array-record:${ARRAY_RECORD_VERSION}-${TAG_SUFFIX}"
    )
    WAVE2_IMAGES=(
      "grain:${GRAIN_VERSION}-${TAG_SUFFIX}"
      "tensorflow:r2.21.0.3-${TAG_SUFFIX}"
    )
    WAVE3_IMAGES=(
      "tensorflow-io:0.37.4-${TAG_SUFFIX}"
      "tensorflow-text:r2.21-${TAG_SUFFIX}"
      "tensorflow-metadata:1.19.0.1-${TAG_SUFFIX}"
    )
    ;;
  3.12)
    if [[ "${ARRAY_RECORD_VERSION}" != "0.8.4.1" ]]; then
      echo "Error: Python 3.12 runtimes only support --array-record-version 0.8.4.1." >&2
      exit 1
    fi
    TAG_SUFFIX="ubuntu${UBUNTU_VERSION}${EXTRA_TAG}"
    if [[ "${CUDA_VERSION}" == "12.9" ]]; then
      WAVE1_IMAGES=("array-record:0.8.4.1-${TAG_SUFFIX}")
      if [[ "${TF_VERSION}" == "2.19" ]]; then
        WAVE2_IMAGES=("tensorflow:r2.19.1.4-${TAG_SUFFIX}")
      else
        WAVE2_IMAGES=("tensorflow:r2.21.0.3-${TAG_SUFFIX}")
      fi
    elif [[ "${CUDA_VERSION}" == "12.8" ]]; then
      if [[ "${TF_VERSION}" == "2.19" ]]; then
        WAVE2_IMAGES=("tensorflow:r2.19.1.3-${TAG_SUFFIX}")
        WAVE3_IMAGES=("tensorflow-io:0.37.3-${TAG_SUFFIX}")
      else
        WAVE3_IMAGES=(
          "tensorflow-io:0.37.4-${TAG_SUFFIX}"
          "tensorflow-text:r2.21-${TAG_SUFFIX}"
          "tensorflow-metadata:1.19.0.1-${TAG_SUFFIX}"
        )
      fi
    else
      echo "Error: --cuda must be '12.9' or '12.8' (got '${CUDA_VERSION}')" >&2
      exit 1
    fi
    ;;
  *)
    echo "Error: --python must be '3.15' or '3.12' (got '${PYTHON_VERSION}')" >&2
    exit 1
    ;;
esac

if [[ -z "${SCRATCH_TAG}" ]]; then
  SCRATCH_TAG="wheels-scratch:${TAG_SUFFIX}"
fi
ARCH_EXPORT_TAG="export:${TAG_SUFFIX}"

CANDIDATES=()
case "${WAVE}" in
  1)
    CANDIDATES=("${WAVE1_IMAGES[@]}")
    ;;
  2)
    CANDIDATES=("${WAVE2_IMAGES[@]}")
    ;;
  3)
    CANDIDATES=("${WAVE3_IMAGES[@]}")
    ;;
  all)
    CANDIDATES=("${WAVE1_IMAGES[@]}" "${WAVE2_IMAGES[@]}" "${WAVE3_IMAGES[@]}")
    ;;
  *)
    echo "Error: --wave must be 1, 2, 3, or all (got '${WAVE}')" >&2
    exit 1
    ;;
esac

FOUND_IMAGES=()
MISSING_IMAGES=()
for img in "${CANDIDATES[@]}"; do
  if docker image inspect "${img}" >/dev/null 2>&1; then
    FOUND_IMAGES+=("${img}")
  else
    MISSING_IMAGES+=("${img}")
  fi
done

echo "=== Wheel Export (arch=${ARCH}, python=${PYTHON_VERSION}, cuda=${CUDA_VERSION}, ubuntu=${UBUNTU_VERSION}, array-record=${ARRAY_RECORD_VERSION}, wave=${WAVE}) ==="
echo "Included images (${#FOUND_IMAGES[@]}/${#CANDIDATES[@]}):"
for img in "${FOUND_IMAGES[@]}"; do
  echo "  + ${img}"
done

if [[ ${#MISSING_IMAGES[@]} -gt 0 ]]; then
  echo "Missing images (${#MISSING_IMAGES[@]}):"
  for img in "${MISSING_IMAGES[@]}"; do
    echo "  - ${img}"
  done
  if [[ "${STRICT}" -eq 1 ]]; then
    echo "Error: --strict set and ${#MISSING_IMAGES[@]} image(s) are missing." >&2
    exit 1
  fi
fi

if [[ ${#FOUND_IMAGES[@]} -eq 0 ]]; then
  echo "Error: no built wheel images found locally for arch '${ARCH}' (python=${PYTHON_VERSION}, cuda=${CUDA_VERSION}, wave=${WAVE})." >&2
  exit 1
fi

TMP_CTX="$(mktemp -d)"
trap 'rm -rf "${TMP_CTX}"' EXIT

DOCKERFILE="${TMP_CTX}/Dockerfile"
{
  echo "# syntax=docker/dockerfile:1"
  echo ""
  echo "# Stage 1: pure scratch image containing all collected wheels under /wheels"
  echo "FROM scratch AS wheels"
  for img in "${FOUND_IMAGES[@]}"; do
    echo "COPY --from=${img} /wheels/ /wheels/"
  done
  echo ""
  echo "# Stage 2: runnable export image with /bin/bash and /wheels"
  echo "FROM ${BASE_IMAGE} AS export"
  echo "COPY --from=wheels /wheels/ /wheels/"
  echo "WORKDIR /wheels"
} > "${DOCKERFILE}"

echo ""
echo "Building pure scratch image: ${SCRATCH_TAG}"
docker build --platform "${DOCKER_PLATFORM}" \
  --target wheels \
  -f "${DOCKERFILE}" \
  -t "${SCRATCH_TAG}" \
  "${TMP_CTX}"

echo ""
echo "Building runnable export image: ${EXPORT_TAG} (and ${ARCH_EXPORT_TAG})"
TAG_ARGS=(-t "${EXPORT_TAG}")
if [[ "${EXPORT_TAG}" != "${ARCH_EXPORT_TAG}" ]]; then
  TAG_ARGS+=(-t "${ARCH_EXPORT_TAG}")
fi
docker build --platform "${DOCKER_PLATFORM}" \
  --target export \
  -f "${DOCKERFILE}" \
  "${TAG_ARGS[@]}" \
  "${TMP_CTX}"

if [[ -n "${OUTPUT_DIR}" ]]; then
  mkdir -p "${OUTPUT_DIR}"
  echo ""
  echo "Extracting wheels directly to: ${OUTPUT_DIR}"
  docker build --platform "${DOCKER_PLATFORM}" \
    --target wheels \
    -f "${DOCKERFILE}" \
    --output "type=local,dest=${OUTPUT_DIR}" \
    "${TMP_CTX}"
fi

echo ""
echo "Done! Built:"
echo "  - Pure scratch image : ${SCRATCH_TAG}"
echo "  - Runnable image     : ${EXPORT_TAG} (also tagged ${ARCH_EXPORT_TAG})"
echo ""
echo "Mount and copy wheels interactively:"
echo "  mkdir -p \"\$(pwd)/wheels\""
echo "  docker run --rm -v \"\$(pwd)/wheels:/mnt\" -it ${EXPORT_TAG} /bin/bash"
echo "  # Inside container (cwd is /wheels): cp *.whl /mnt/"
