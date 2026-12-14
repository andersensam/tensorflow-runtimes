#!/usr/bin/env python3
"""Append SHA256 hashes from locally built wheels to Python 3.15 lockfiles.

When bootstrapping a new platform (such as linux_arm64 or macos_arm64) in
staged waves, Wave 2 and Wave 3 Bazel builds require SHA256 hashes for the
newly built custom wheels (h5py, dm-tree, array-record, tensorflow) in:

  - grain/test_requirements_lock_3_15.txt
  - tensorflow/requirements_lock_3_15.txt
  - text/oss_scripts/pip_package/requirements_lock_3_15.txt

Examples:
  # Update all 3 repo lockfiles under ~/jetski from a directory of built wheels:
  python3 scripts/add_wheel_hashes.py --wheels-dir ./arm64-wheels --repos-root ~/jetski

  # Preview changes without writing:
  python3 scripts/add_wheel_hashes.py --wheels-dir ./arm64-wheels --repos-root ~/jetski --dry-run

  # Print an EXTRA_LOCKFILE_HASHES value for docker build --build-arg:
  python3 scripts/add_wheel_hashes.py --wheels-dir ./arm64-wheels --print-build-arg
"""

import argparse
import hashlib
from pathlib import Path
import re
import sys

DEFAULT_LOCKFILE_RELPATHS = (
    "grain/test_requirements_lock_3_15.txt",
    "tensorflow/requirements_lock_3_15.txt",
    "text/oss_scripts/pip_package/requirements_lock_3_15.txt",
)

WHEEL_NAME_RE = re.compile(
    r"^(?P<dist>[A-Za-z0-9._-]+?)-(?P<ver>[A-Za-z0-9.+!_-]+?)-(?:[A-Za-z0-9._]+)-(?:[A-Za-z0-9._]+)-(?:[A-Za-z0-9._]+)\.whl$"
)
REQ_LINE_RE = re.compile(r"^([A-Za-z0-9._-]+)==([^\s\\]+)")
HASH_LINE_RE = re.compile(r"^\s+--hash=")


def normalize_pkg(name: str) -> str:
  return re.sub(r"[-_.]+", "-", name).lower()


def sha256_file(path: Path) -> str:
  h = hashlib.sha256()
  with path.open("rb") as f:
    for chunk in iter(lambda: f.read(1024 * 1024), b""):
      h.update(chunk)
  return h.hexdigest()


def collect_entries(
    wheel_paths: list[Path], wheels_dirs: list[Path], raw_hashes: list[str]
) -> dict[tuple[str, str], list[str]]:
  entries: dict[tuple[str, str], list[str]] = {}
  all_wheels: list[Path] = list(wheel_paths)
  for d in wheels_dirs:
    if not d.is_dir():
      raise SystemExit(f"Error: wheels directory does not exist: {d}")
    all_wheels.extend(sorted(d.glob("*.whl")))

  for whl in all_wheels:
    if not whl.is_file():
      raise SystemExit(f"Error: wheel file does not exist: {whl}")
    m = WHEEL_NAME_RE.match(whl.name)
    if not m:
      print(f"Warning: skipping unrecognized wheel filename: {whl.name}", file=sys.stderr)
      continue
    key = (normalize_pkg(m.group("dist")), m.group("ver"))
    digest = sha256_file(whl)
    entries.setdefault(key, [])
    if digest not in entries[key]:
      entries[key].append(digest)

  for spec_str in raw_hashes:
    if ":" not in spec_str or "==" not in spec_str:
      raise SystemExit(f"Error: invalid --hash format '{spec_str}'; expected pkg==ver:sha256")
    spec, sha = spec_str.split(":", 1)
    pkg, ver = spec.split("==", 1)
    sha = sha.strip().removeprefix("sha256:")
    key = (normalize_pkg(pkg), ver.strip())
    entries.setdefault(key, [])
    if sha not in entries[key]:
      entries[key].append(sha)

  return entries


def update_lockfile(
    path: Path, entries: dict[tuple[str, str], list[str]], dry_run: bool
) -> list[tuple[str, str, str]]:
  lines = path.read_text().splitlines(True)
  added: list[tuple[str, str, str]] = []

  i = 0
  while i < len(lines):
    m = REQ_LINE_RE.match(lines[i])
    if m:
      pkg_norm = normalize_pkg(m.group(1))
      ver = m.group(2)
      key = (pkg_norm, ver)
      if key in entries:
        j = i + 1
        existing_hashes: list[str] = []
        while j < len(lines) and HASH_LINE_RE.match(lines[j]):
          existing_hashes.append(lines[j].strip().rstrip("\\").strip())
          j += 1
        new_hashes = list(existing_hashes)
        for sha in entries[key]:
          hash_flag = f"--hash=sha256:{sha}"
          if hash_flag not in new_hashes:
            new_hashes.append(hash_flag)
            added.append((pkg_norm, ver, sha))
        if len(new_hashes) != len(existing_hashes):
          sorted_hashes = sorted(set(new_hashes))
          if not lines[i].rstrip().endswith("\\"):
            lines[i] = lines[i].rstrip() + " \\\n"
          replacement = [
              f"    {h} \\\n" if k < len(sorted_hashes) - 1 else f"    {h}\n"
              for k, h in enumerate(sorted_hashes)
          ]
          lines[i + 1 : j] = replacement
          i += len(replacement) + 1
          continue
    i += 1

  if added and not dry_run:
    path.write_text("".join(lines))
  return added


def main() -> int:
  parser = argparse.ArgumentParser(
      description="Append wheel SHA256 hashes to Python 3.15 Bazel lockfiles."
  )
  parser.add_argument("wheels", nargs="*", type=Path, help="Wheel (.whl) files to hash")
  parser.add_argument(
      "--wheels-dir",
      action="append",
      default=[],
      type=Path,
      help="Directory containing .whl files (repeatable)",
  )
  parser.add_argument(
      "--hash",
      action="append",
      default=[],
      dest="raw_hashes",
      help="Explicit pkg==ver:sha256 entry (repeatable)",
  )
  parser.add_argument(
      "--repos-root",
      type=Path,
      help="Parent directory containing grain/, tensorflow/, and text/ checkouts",
  )
  parser.add_argument(
      "--lockfile",
      action="append",
      default=[],
      type=Path,
      help="Explicit lockfile path to update (repeatable)",
  )
  parser.add_argument(
      "--print-build-arg",
      action="store_true",
      help="Print EXTRA_LOCKFILE_HASHES build-arg string and exit",
  )
  parser.add_argument(
      "--dry-run",
      action="store_true",
      help="Show hashes that would be added without modifying lockfiles",
  )
  args = parser.parse_args()

  entries = collect_entries(args.wheels, args.wheels_dir, args.raw_hashes)
  if not entries:
    parser.error("No wheels or --hash entries provided.")

  if args.print_build_arg:
    parts = [
        f"{pkg}=={ver}:{sha}"
        for (pkg, ver), shas in sorted(entries.items())
        for sha in shas
    ]
    print(",".join(parts))
    return 0

  lockfiles: list[Path] = list(args.lockfile)
  if args.repos_root:
    for rel in DEFAULT_LOCKFILE_RELPATHS:
      candidate = args.repos_root / rel
      if candidate.is_file():
        lockfiles.append(candidate)
  if not lockfiles:
    parser.error("Provide --repos-root and/or --lockfile (or --print-build-arg).")

  total_added = 0
  for lf in lockfiles:
    if not lf.is_file():
      raise SystemExit(f"Error: lockfile not found: {lf}")
    added = update_lockfile(lf, entries, dry_run=args.dry_run)
    prefix = "[dry-run] " if args.dry_run else ""
    if added:
      total_added += len(added)
      print(f"{prefix}Updated {lf}:")
      for pkg, ver, sha in added:
        print(f"  + {pkg}=={ver}  sha256:{sha}")
    else:
      print(f"{prefix}Unchanged {lf} (no matching new hashes)")

  print(f"Done ({total_added} hash(es) {'would be ' if args.dry_run else ''}added).")
  return 0


if __name__ == "__main__":
  raise SystemExit(main())
