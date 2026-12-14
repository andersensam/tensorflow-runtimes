#!/usr/bin/env bash
# Prepare an ephemeral Tart macOS VM (or Packer build guest) for hermetic
# Python 3.15 wheel builds.
#
# Safe to run idempotently on every VM boot:
#   1. Grows root APFS container if `tart set --disk-size` expanded the virtual disk
#   2. Bootstraps isolated uv + hermetic Python 3.15.3 + Bazelisk + delocate
#   3. Prints OS, Xcode, SDK, CPU, RAM, and disk diagnostics to the build log

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../lib/hermetic_env.sh
source "${SCRIPT_DIR}/../lib/hermetic_env.sh"

# 1. Resize APFS container to claim any added disk space from `tart set --disk-size`
echo ">>> Checking root APFS container size..."
ROOT_DISK="$(diskutil info / | awk -F': *' '/Part of Whole/ {print $2}' | head -n 1 || true)"
if [[ -n "${ROOT_DISK}" ]]; then
  # Locate the physical disk backing the synthesized APFS container
  PHYS_STORE="$(diskutil apfs list 2>/dev/null | awk '/APFS Physical Store Disk:/ {print $NF; exit}' || true)"
  if [[ -n "${PHYS_STORE}" ]]; then
    PHYS_WHOLE="${PHYS_STORE%s*}"
    echo "    Physical store: ${PHYS_STORE} (whole disk: ${PHYS_WHOLE})"
    # Repair GPT header silently if disk grew, then expand container to max (0)
    yes | sudo -n diskutil repairDisk "${PHYS_WHOLE}" >/dev/null 2>&1 || true
    sudo -n diskutil apfs resizeContainer "${PHYS_STORE}" 0 >/dev/null 2>&1 || true
  fi
fi

df -h /

# 2. Verify Xcode & accept license non-interactively if needed
ensure_macos_arm64
sudo -n xcodebuild -license accept >/dev/null 2>&1 || true

# 3. Bootstrap isolated toolchain (uv, Python 3.15.3 standalone, Bazelisk, delocate)
ensure_isolated_tools

# 4. Print full diagnostics for build log provenance
print_macos_env_summary
echo "  CPUs                     : $(macos_nproc)"
echo "  Memory                   : $(( $(sysctl -n hw.memsize) / 1024 / 1024 / 1024 )) GB"
echo "  Bazel                    : $(bazel version 2>/dev/null | head -n 2 | tr '\n' ' ' || true)"
echo ">>> Guest preparation complete."
