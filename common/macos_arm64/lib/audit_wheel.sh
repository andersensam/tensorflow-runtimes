#!/usr/bin/env bash
# Repair, audit, and smoke-test a macOS ARM64 wheel.
#
# Enforces all hermetic macOS release invariants:
#   1. Optionally repairs dylibs with delocate-wheel (--require-archs arm64 --check-archs)
#   2. Verifies every Mach-O .so/.dylib in the wheel:
#        - architecture includes arm64 (via lipo -archs)
#        - NO links to /opt/homebrew, /usr/local, /Users/, /tmp/, or /var/ (via otool -L)
#        - LC_BUILD_VERSION minos <= MACOSX_DEPLOYMENT_TARGET (via vtool -show-build)
#        - valid code signature (at least ad-hoc, required by Apple Silicon)
#   3. Optionally installs into a fresh clean uv venv and runs a smoke test
#   4. Copies the verified wheel into --out-dir
#
# Usage:
#   audit_wheel.sh --wheel <path.whl> --out-dir <dir> [options]
#
# Options:
#   --wheel <path>           Input .whl file (required)
#   --out-dir <dir>          Output directory for verified .whl (required)
#   --max-minos <ver>        Maximum allowed LC_BUILD_VERSION minos (default: ${MACOSX_DEPLOYMENT_TARGET:-12.0})
#   --no-delocate            Skip delocate-wheel (e.g. pure-Python or pre-packaged TF wheel)
#   --pure-python            Skip Mach-O binary checks (for py3-none-any wheels)
#   --exclude-dylib <name>   Exclude dylib name/pattern from delocate bundling (repeatable)
#   --extra-search-dir <dir> Extra DYLD_LIBRARY_PATH dir for delocate-wheel only (e.g. /tmp/hdf5/lib)
#   --smoke-cmd <python>     Python snippet to execute inside a fresh clean venv
#   --smoke-dep <spec>       Extra pip/wheel dependency to install into smoke venv (repeatable)
#   --smoke-no-deps          Install the target wheel with --no-deps in smoke venv

set -euo pipefail

WHEEL_IN=""
OUT_DIR=""
MAX_MINOS="${MACOSX_DEPLOYMENT_TARGET:-12.0}"
DO_DELOCATE=1
PURE_PYTHON=0
EXCLUDES=()
EXTRA_SEARCH_DIRS=()
SMOKE_CMD=""
SMOKE_DEPS=()
SMOKE_NO_DEPS=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --wheel) WHEEL_IN="${2:-}"; shift 2 ;;
    --out-dir) OUT_DIR="${2:-}"; shift 2 ;;
    --max-minos) MAX_MINOS="${2:-}"; shift 2 ;;
    --no-delocate) DO_DELOCATE=0; shift ;;
    --pure-python) PURE_PYTHON=1; DO_DELOCATE=0; shift ;;
    --exclude-dylib) EXCLUDES+=("${2:-}"); shift 2 ;;
    --extra-search-dir) EXTRA_SEARCH_DIRS+=("${2:-}"); shift 2 ;;
    --smoke-cmd) SMOKE_CMD="${2:-}"; shift 2 ;;
    --smoke-dep) SMOKE_DEPS+=("${2:-}"); shift 2 ;;
    --smoke-no-deps) SMOKE_NO_DEPS=1; shift ;;
    *)
      echo "Error: unknown argument to audit_wheel.sh: $1" >&2
      exit 1
      ;;
  esac
done

if [[ -z "${WHEEL_IN}" || ! -f "${WHEEL_IN}" ]]; then
  echo "Error: --wheel not found: ${WHEEL_IN}" >&2
  exit 1
fi
if [[ -z "${OUT_DIR}" ]]; then
  echo "Error: --out-dir is required" >&2
  exit 1
fi
mkdir -p "${OUT_DIR}"

TMP_AUDIT="$(mktemp -d)"
trap 'rm -rf "${TMP_AUDIT}"' EXIT

WORK_WHL="${WHEEL_IN}"

# 1. Optional delocate-wheel repair
if [[ "${DO_DELOCATE}" -eq 1 ]]; then
  mkdir -p "${TMP_AUDIT}/repaired"
  deloc_args=(
    delocate-wheel
    -v
    -w "${TMP_AUDIT}/repaired"
    --require-archs arm64
    --check-archs
  )
  if [[ ${#EXCLUDES[@]} -gt 0 ]]; then
    for ex in "${EXCLUDES[@]}"; do
      deloc_args+=(--exclude "${ex}")
    done
  fi
  deloc_args+=("${WHEEL_IN}")

  echo ">>> Running delocate-wheel on $(basename "${WHEEL_IN}")"
  if [[ ${#EXTRA_SEARCH_DIRS[@]} -gt 0 ]]; then
    search_path="$(IFS=:; echo "${EXTRA_SEARCH_DIRS[*]}")"
    DYLD_LIBRARY_PATH="${search_path}" "${deloc_args[@]}"
  else
    "${deloc_args[@]}"
  fi
  WORK_WHL="$(ls -1 "${TMP_AUDIT}/repaired/"*.whl | head -n 1)"
fi

# 2. Mach-O ABI, linkage, minos, and codesign audit
if [[ "${PURE_PYTHON}" -eq 0 ]]; then
  echo ">>> Auditing Mach-O binaries in $(basename "${WORK_WHL}") (max minos=${MAX_MINOS})"
  mkdir -p "${TMP_AUDIT}/unpacked"
  "${PYTHON_BIN:-python3}" -m zipfile -e "${WORK_WHL}" "${TMP_AUDIT}/unpacked"

  EXCLUDES_STR=""
  if [[ ${#EXCLUDES[@]} -gt 0 ]]; then
    EXCLUDES_STR="${EXCLUDES[*]}"
  fi
  "${PYTHON_BIN:-python3}" - "${TMP_AUDIT}/unpacked" "${MAX_MINOS}" "${EXCLUDES_STR}" <<'PYEOF'
import os
import re
import subprocess
import sys
from pathlib import Path

root = Path(sys.argv[1])
max_minos = tuple(int(x) for x in sys.argv[2].split("."))
excluded_names = set(x.strip() for x in sys.argv[3].split() if x.strip())

def parse_ver(s: str) -> tuple[int, ...]:
    return tuple(int(x) for x in s.strip().split("."))

def run(cmd: list[str]) -> subprocess.CompletedProcess:
    return subprocess.run(cmd, capture_output=True, text=True)

macho_files = []
for p in sorted(root.rglob("*")):
    if not p.is_file() or p.is_symlink():
        continue
    if p.suffix in (".so", ".dylib") or ".dylib." in p.name:
        r = run(["file", "-b", str(p)])
        if "Mach-O" in r.stdout:
            macho_files.append(p)

if not macho_files:
    print("Warning: no Mach-O binaries found inside wheel.")
    sys.exit(0)

errors = []
for p in macho_files:
    rel = p.relative_to(root)

    # Architecture check
    archs = run(["lipo", "-archs", str(p)]).stdout.strip().split()
    if "arm64" not in archs:
        errors.append(f"{rel}: missing arm64 architecture (found: {archs})")

    # Linked dylib check (ban Homebrew, /usr/local, /Users, /tmp, /var).
    # Skip the binary's own LC_ID_DYLIB install name (e.g. /DLC/... set by delocate).
    self_id_lines = [
        l.strip()
        for l in run(["otool", "-D", str(p)]).stdout.splitlines()[1:]
        if l.strip()
    ]
    self_id = self_id_lines[0] if self_id_lines else ""
    ot = run(["otool", "-L", str(p)]).stdout.splitlines()[1:]
    for line in ot:
        dep = line.strip().split(" (compatibility")[0].strip()
        if not dep or dep == self_id:
            continue
        if any(dep.endswith(ex) for ex in excluded_names):
            continue
        allowed = (
            dep.startswith("/usr/lib/")
            or dep.startswith("/System/Library/")
            or dep.startswith("@loader_path/")
            or dep.startswith("@rpath/")
            or dep.startswith("@executable_path/")
            or dep == os.path.basename(str(p))
        )
        if not allowed:
            errors.append(f"{rel}: disallowed dynamic library dependency: {dep}")

    # Deployment target (LC_BUILD_VERSION minos) check
    vt = run(["vtool", "-show-build", str(p)]).stdout
    m = re.search(r"minos\s+([0-9]+(?:\.[0-9]+)*)", vt)
    if m:
        minos = parse_ver(m.group(1))
        # Pad tuples for comparison (e.g. 12.0 vs 12.0.0)
        n = max(len(minos), len(max_minos))
        minos_p = minos + (0,) * (n - len(minos))
        max_p = max_minos + (0,) * (n - len(max_minos))
        if minos_p > max_p:
            errors.append(f"{rel}: minos {m.group(1)} exceeds target {sys.argv[2]}")

    # Apple Silicon code signature check (ad-hoc or signed)
    cs = run(["codesign", "--verify", "--strict", str(p)])
    if cs.returncode != 0:
        # Attempt ad-hoc sign check warning/failure
        errors.append(f"{rel}: invalid/missing Mach-O code signature ({cs.stderr.strip()})")

print(f"Audited {len(macho_files)} Mach-O binary file(s).")
if errors:
    print("MACH-O AUDIT FAILED:", file=sys.stderr)
    for e in errors:
        print(f"  - {e}", file=sys.stderr)
    sys.exit(1)
print("OK: All Mach-O architecture, dylib linkage, minos, and codesign checks passed.")
PYEOF
fi

# 3. Clean-venv smoke test
if [[ -n "${SMOKE_CMD}" ]]; then
  echo ">>> Running clean-venv smoke test on $(basename "${WORK_WHL}")"
  SMOKE_VENV="${TMP_AUDIT}/smoke_venv"
  uv venv --python "${PYTHON_STANDALONE_BIN:-${PYTHON_BIN}}" --seed "${SMOKE_VENV}"
  if [[ ${#SMOKE_DEPS[@]} -gt 0 ]]; then
    uv pip install --python "${SMOKE_VENV}/bin/python" "${SMOKE_DEPS[@]}"
  fi
  if [[ "${SMOKE_NO_DEPS}" -eq 1 ]]; then
    uv pip install --python "${SMOKE_VENV}/bin/python" --no-deps "${WORK_WHL}"
  else
    uv pip install --python "${SMOKE_VENV}/bin/python" "${WORK_WHL}"
  fi
  (cd /tmp && env -u DYLD_LIBRARY_PATH -u DYLD_FALLBACK_LIBRARY_PATH \
    "${SMOKE_VENV}/bin/python" -c "${SMOKE_CMD}")
fi

# 4. Copy verified wheel to destination
DEST_WHL="${OUT_DIR}/$(basename "${WORK_WHL}")"
cp -f "${WORK_WHL}" "${DEST_WHL}"
echo ">>> Exported verified wheel: ${DEST_WHL}"
shasum -a 256 "${DEST_WHL}"
