#!/usr/bin/env bash
# Collect built Python 3.15 wheel artifacts from local package Docker images
# into a single scratch stage ("wheels") and a runnable "export" image
# (ubuntu:20.04 + /wheels) so you can run:
#
#   docker run --rm -v "$(pwd)/wheels:/mnt" -it export /bin/bash
#
# Usage:
#   scripts/export-wheels.sh --arch x86_64 [options]
#   scripts/export-wheels.sh --arch arm64  [options]
#
# Options:
#   --arch <x86_64|arm64>     Target architecture (required)
#   --wave <1|2|3|all>        Which wave of package images to inspect (default: all)
#   --tag <name[:tag]>        Runnable export image tag (default: export)
#   --scratch-tag <name[:tag]> Pure scratch image tag (default: wheels-scratch:ubuntu20.04-py3.15[-arm64])
#   --base-image <image>      Base image for runnable export stage (default: ubuntu:20.04)
#   --output <dir>            Also export /wheels directly to a host directory via BuildKit
#   --strict                  Fail if any expected image in the selected wave(s) is missing
#   -h, --help                Show this help message

set -euo pipefail

ARCH=""
WAVE="all"
EXPORT_TAG="export"
SCRATCH_TAG=""
BASE_IMAGE="ubuntu:20.04"
OUTPUT_DIR=""
STRICT=0

usage() {
  sed -n '2,21p' "$0" | sed 's/^# \{0,1\}//'
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --arch)
      ARCH="${2:-}"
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

if [[ -z "${SCRATCH_TAG}" ]]; then
  SCRATCH_TAG="wheels-scratch:ubuntu20.04-py3.15${EXTRA_TAG}"
fi
ARCH_EXPORT_TAG="export:ubuntu20.04-py3.15${EXTRA_TAG}"

WAVE1_IMAGES=(
  "h5py:3.16.0-ubuntu20.04-py3.15${EXTRA_TAG}"
  "dm-tree:0.1.10-ubuntu20.04-py3.15${EXTRA_TAG}"
  "blosc:1.11.4-ubuntu20.04-py3.15${EXTRA_TAG}"
  "editdistance:0.8.1-ubuntu20.04-py3.15${EXTRA_TAG}"
  "array-record:0.10.0-ubuntu20.04-py3.15${EXTRA_TAG}"
)
WAVE2_IMAGES=(
  "grain:0.2.14-ubuntu20.04-py3.15${EXTRA_TAG}"
  "tensorflow:r2.21.0.3-ubuntu20.04-py3.15${EXTRA_TAG}"
)
WAVE3_IMAGES=(
  "tensorflow-io:0.37.4-ubuntu20.04-py3.15${EXTRA_TAG}"
  "tensorflow-text:r2.21-ubuntu20.04-py3.15${EXTRA_TAG}"
  "tensorflow-metadata:1.19.0.1-ubuntu20.04-py3.15${EXTRA_TAG}"
)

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

echo "=== Wheel Export (${ARCH}, wave=${WAVE}) ==="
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
  echo "Error: no built wheel images found locally for arch '${ARCH}' (wave=${WAVE})." >&2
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
