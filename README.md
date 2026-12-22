# tensorflow-runtimes

Containerized runtimes for building TensorFlow and related packages.

## How to use this repo

Each of the directories in the root of this repo represent a package to build, related to TensorFlow. Within the directories are target versions to build, platform to build on, and base image.

The reason for providing various base images is for `GLIBC` and `GLIBCXX` versioning.

In the Dockerfiles contained within this repo, there may be some shared build steps, found in the `common` directory. These (as of June 2026) include Python 3.12 and LLVM 22.1.7.

## Building TensorFlow

Building TensorFlow requires a sequence of steps to be completed, starting out with creating the common runtime images.

### Building TensorFlow 2.21.0.3 on an Ubuntu 20.04 (GLIBC 2.31) base:

```shell
# Build Python 3.12
cd common/linux_x86_64/ubuntu20.04/python-3.12
docker build . -f python-3.12-ubuntu20.04.Dockerfile -t python-3.12-ubuntu20.04
# Build LLVM 22.1.7
cd ../llvm-22.1.7
docker build . -f llvm-22.1.7-ubuntu20.04.Dockerfile -t llvm-22.1.7-ubuntu20.04
# Build the CUDA 12.9 toolchain
cd ../cuda-12.9-toolchain
docker build . -f cuda-12.9-toolchain-ubuntu20.04.Dockerfile -t cuda-12.9-toolchain-ubuntu20.04
# Build TensorFlow 
cd ../../../tensorflow/r2.21/linux_x86_64/ubuntu20.04
docker build . -f tensorflow-r2.21.0.3-ubuntu20.04.Dockerfile -t tensorflow-r2.21.0.3-ubuntu20.04 --build-arg GIT_BUILD_NUMBER=202606171005
```

Note that we use `--build-arg GIT_BUILD_NUMBER` to force a new git checkout.

There are also "expunge" dockerfiles provided throughout the repo to force bazel to clear the cache. They can be used by:

```shell
cd tensorflow/r2.21/linux_x86_64/ubuntu20.04
docker build . -f tensorflow-r2.21.0.3-ubuntu20.04-expunge.Dockerfile -t exp --build-arg GIT_BUILD_NUMBER=202606171005 --no-cache
```

### Building TensorFlow 2.21.0.3 on an Ubuntu 22.04 (GLIBC 2.35) base:

```shell
# Build Python 3.12
cd common/linux_x86_64/ubuntu22.04/python-3.12
docker build . -f python-3.12-ubuntu22.04.Dockerfile -t python-3.12-ubuntu22.04
# Build the CUDA 12.9 toolchain
cd ../cuda-12.9-toolchain
docker build . -f cuda-12.9-toolchain-ubuntu22.04.Dockerfile -t cuda-12.9-toolchain-ubuntu22.04
# Build TensorFlow 
cd ../../../tensorflow/r2.21/linux_x86_64/ubuntu22.04
docker build . -f tensorflow-r2.21.0.3-ubuntu22.04.Dockerfile -t tensorflow-r2.21.0.3-ubuntu22.04 --build-arg GIT_BUILD_NUMBER=202606171005
```

Note that for Ubuntu 22.04, we do not need to build LLVM from source, as the LLVM distribution natively works with GLIBC 2.35. Unless you have an explicit need for older GLIBC, using Ubuntu 22.04 is recommended for building TensorFlow.


### Building TensorFlow 2.21.0.3 on macOS:

To build TensorFlow on macOS, we need to use a different approach, as we are not using Docker. Please ensure that your target Python version is already installed. As of June 2026, only Python 3.12 has been tested for compilation.

```shell
# Build TensorFlow
cd tensorflow/r2.21/macos_arm64
bash build-tensorflow-r2.21.0.3-macos.sh
```

The script will download bazel and then build TensorFlow, dumping the wheel into the TensorFlow build directory.

### Building TensorFlow 2.19.0.4

The same process can be used for building TensorFlow 2.19.0.4, just changing out directories for the appropriate version.

## Python 3.15 + GLIBC 2.31 (`ubuntu20.04`) Runtimes (TensorFlow 2.21 Stack)

The Python 3.15 runtimes live side-by-side with the Python 3.12 runtimes, standardized on **Ubuntu 20.04 (GLIBC 2.31)** and **LLVM 22.1.7 + CUDA 12.9** for both `linux_x86_64` and `linux_arm64`.

```shell
# Set ARCH=x86_64 (EXTRA_TAG="", PLATFORM_FLAG="") or ARCH=arm64 (EXTRA_TAG="-arm64", PLATFORM_FLAG="--platform linux/arm64")
export ARCH=x86_64
export EXTRA_TAG=""
export PLATFORM_FLAG=""

# 1. Build Python 3.15.3 (includes source-built zstd 1.6.0 for stdlib compression.zstd)
cd common/linux_${ARCH}/ubuntu20.04/python-3.15
docker build ${PLATFORM_FLAG} . -f python-3.15-ubuntu20.04.Dockerfile -t python:3.15-ubuntu20.04${EXTRA_TAG}

# 2. Build LLVM 22.1.7 (uses Python 3.15 to bootstrap Ninja/CMake)
cd ../llvm-22.1.7
docker build ${PLATFORM_FLAG} . -f llvm-22.1.7-ubuntu20.04-py3.15.Dockerfile -t llvm:22.1.7-ubuntu20.04-py3.15${EXTRA_TAG}

# 3. Build unified CUDA 12.9 + LLVM 22.1.7 + Python 3.15 toolchain
cd ../cuda-12.9-toolchain
docker build ${PLATFORM_FLAG} . -f cuda-12.9-toolchain-ubuntu20.04-py3.15.Dockerfile -t cuda-12.9-toolchain:ubuntu20.04-py3.15${EXTRA_TAG}

# 4. Wave 1: Build independent cp315 dependency wheels (h5py, dm-tree, blosc, editdistance, mlcroissant, jsonpath-rw, orjson, apache-beam, pyiceberg, array-record)
cd ../../../../h5py/3.16.0/linux_${ARCH}/ubuntu20.04
docker build ${PLATFORM_FLAG} . -f h5py-3.16.0-ubuntu20.04-py3.15.Dockerfile -t h5py:3.16.0-ubuntu20.04-py3.15${EXTRA_TAG}

cd ../../../../dm-tree/0.1.10/linux_${ARCH}/ubuntu20.04
docker build ${PLATFORM_FLAG} . -f dm-tree-0.1.10-ubuntu20.04-py3.15.Dockerfile -t dm-tree:0.1.10-ubuntu20.04-py3.15${EXTRA_TAG}

cd ../../../../blosc/1.11.4/linux_${ARCH}/ubuntu20.04
docker build ${PLATFORM_FLAG} . -f blosc-1.11.4-ubuntu20.04-py3.15.Dockerfile -t blosc:1.11.4-ubuntu20.04-py3.15${EXTRA_TAG}

cd ../../../../editdistance/0.8.1/linux_${ARCH}/ubuntu20.04
docker build ${PLATFORM_FLAG} . -f editdistance-0.8.1-ubuntu20.04-py3.15.Dockerfile -t editdistance:0.8.1-ubuntu20.04-py3.15${EXTRA_TAG}

cd ../../../../mlcroissant/1.1.1/linux_${ARCH}/ubuntu20.04
docker build ${PLATFORM_FLAG} . -f mlcroissant-1.1.1-ubuntu20.04-py3.15.Dockerfile -t mlcroissant:1.1.1-ubuntu20.04-py3.15${EXTRA_TAG}

cd ../../../../jsonpath-rw/1.4.0/linux_${ARCH}/ubuntu20.04
docker build ${PLATFORM_FLAG} . -f jsonpath-rw-1.4.0-ubuntu20.04-py3.15.Dockerfile -t jsonpath-rw:1.4.0-ubuntu20.04-py3.15${EXTRA_TAG}

cd ../../../../orjson/3.13.0/linux_${ARCH}/ubuntu20.04
docker build ${PLATFORM_FLAG} . -f orjson-3.13.0-ubuntu20.04-py3.15.Dockerfile -t orjson:3.13.0-ubuntu20.04-py3.15${EXTRA_TAG}

cd ../../../../apache-beam/2.78.0/linux_${ARCH}/ubuntu20.04
docker build ${PLATFORM_FLAG} . -f apache-beam-2.78.0-ubuntu20.04-py3.15.Dockerfile -t apache-beam:2.78.0-ubuntu20.04-py3.15${EXTRA_TAG}

cd ../../../../pyiceberg/0.11.1/linux_${ARCH}/ubuntu20.04
docker build ${PLATFORM_FLAG} . -f pyiceberg-0.11.1-ubuntu20.04-py3.15.Dockerfile -t pyiceberg:0.11.1-ubuntu20.04-py3.15${EXTRA_TAG}

cd ../../../../array-record/0.10.0/linux_${ARCH}/ubuntu20.04
docker build ${PLATFORM_FLAG} . -f array-record-0.10.0-ubuntu20.04-py3.15.Dockerfile -t array-record:0.10.0-ubuntu20.04-py3.15${EXTRA_TAG}
# (Or build array-record 0.8.4.1 from array-record/0.8.4.1/linux_${ARCH}/ubuntu20.04)

# 5. Wave 2: Publish Wave 1 wheels to py3.15/wheels.html, update lockfile hashes, then build grain + TensorFlow 2.21
# (On a new arch such as linux_arm64, append Wave 1 wheel hashes to grain & tensorflow lockfiles first — see below.)
cd ../../../../grain/0.2.19/linux_${ARCH}/ubuntu20.04
docker build ${PLATFORM_FLAG} . -f grain-0.2.19-ubuntu20.04-py3.15.Dockerfile -t grain:0.2.19-ubuntu20.04-py3.15${EXTRA_TAG}
# (Or build grain 0.2.14 from grain/0.2.14/linux_${ARCH}/ubuntu20.04)

cd ../../../../tensorflow/r2.21/linux_${ARCH}/ubuntu20.04
docker build ${PLATFORM_FLAG} . -f tensorflow-r2.21.0.3-ubuntu20.04-py3.15.Dockerfile -t tensorflow:r2.21.0.3-ubuntu20.04-py3.15${EXTRA_TAG} --build-arg GIT_BUILD_NUMBER=20261214

# 6. Wave 3: Publish TensorFlow wheel to py3.15/wheels.html & GitHub release 2.21.0.3, update text lockfile hashes, then build tensorflow-io + tensorflow-text
cd ../../../../tensorflow-io/0.37.4/linux_${ARCH}/ubuntu20.04
docker build ${PLATFORM_FLAG} . -f tensorflow-io-0.37.4-ubuntu20.04-py3.15.Dockerfile -t tensorflow-io:0.37.4-ubuntu20.04-py3.15${EXTRA_TAG} --build-arg GIT_BUILD_NUMBER=20261214

cd ../../../../tensorflow-text/r2.21/linux_${ARCH}/ubuntu20.04
docker build ${PLATFORM_FLAG} . -f tensorflow-text-r2.21-ubuntu20.04-py3.15.Dockerfile -t tensorflow-text:r2.21-ubuntu20.04-py3.15${EXTRA_TAG} --build-arg GIT_BUILD_NUMBER=20261214
```

### Multi-Arch (`linux_arm64`) Staged Lockfile Hash Updates

When bootstrapping a new architecture (such as `linux_arm64`), Bazel's `pip_parse` requires the new platform's SHA256 hashes for your custom wheels in three lockfiles (`grain/test_requirements_lock_3_15.txt`, `tensorflow/requirements_lock_3_15.txt`, and `text/oss_scripts/pip_package/requirements_lock_3_15.txt`).

Use `scripts/add_wheel_hashes.py` between waves to update all three lockfiles cleanly:

```shell
# After Wave 1 (h5py, dm-tree, blosc, editdistance, array-record):
# 1) Upload Wave 1 wheels and refresh gs://axlearn-wheels/py3.15/wheels.html
# 2) Append their SHA256 hashes to grain, tensorflow, and text lockfiles:
python3 scripts/add_wheel_hashes.py --wheels-dir /path/to/wave1-wheels --repos-root /path/to/repos
# 3) Commit and push grain (0.2.19) and tensorflow (r2.21), then build Wave 2 (grain, tensorflow).
#    (Alternatively, for a one-off build before pushing, pass:
#     --build-arg EXTRA_LOCKFILE_HASHES="$(python3 scripts/add_wheel_hashes.py --wheels-dir /path/to/wave1-wheels --print-build-arg)")

# After Wave 2 (grain, tensorflow):
# 1) Upload grain + tensorflow wheels and refresh gs://axlearn-wheels/py3.15/wheels.html
#    and attach the tensorflow wheel to GitHub release andersensam/tensorflow tag 2.21.0.3
# 2) Append the tensorflow wheel SHA256 hash to text's lockfile:
python3 scripts/add_wheel_hashes.py --wheels-dir /path/to/wave2-wheels --repos-root /path/to/repos
# 3) Commit and push text (2.21), then build Wave 3 (tensorflow-io, tensorflow-text).
```

### Orchestrated Builds (`scripts/build-all.sh`)

To build the stack in dependency order (`python` -> `llvm` -> `cuda` -> deps -> `tensorflow` -> downstream) on a fresh or existing host without rebuilding images that already exist locally, use `scripts/build-all.sh` (or the `x86_64` / `arm64` wrappers):

```shell
# Preview the exact build plan for a host (defaults: --python 3.15 --cuda 12.9 --ubuntu 20.04 --array-record-version 0.10.0 --grain-version 0.2.19)
./scripts/build-all-arm64.sh --dry-run

# Build with older array-record 0.8.4.1 / grain 0.2.14 instead of defaults
./scripts/build-all-x86_64.sh --array-record-version 0.8.4.1 --grain-version 0.2.14 --targets array-record,grain --dry-run

# Fresh host: build base toolchains + Wave 1 deps, then export them for upload
./scripts/build-all-arm64.sh --stage wave1 --git-build-number 20261214 --export

# After publishing Wave 1 wheels & updating lockfile hashes, build through Wave 2 (grain + tensorflow) and export
./scripts/build-all-arm64.sh --stage wave2 --git-build-number 20261214 --bazel-build-number 1 --export

# Full stack through Wave 3 (tensorflow-io, tensorflow-text, tensorflow-metadata) and export
./scripts/build-all-arm64.sh --stage all --git-build-number 20261214 --export

# Force rebuild of specific image(s) only (existing images are skipped unless --rebuild or --rebuild-targets is passed)
./scripts/build-all-x86_64.sh --rebuild-targets tensorflow,tensorflow-text --git-build-number 20261215 --export

# Select an older Python/CUDA/Ubuntu stack when needed (avoids building unrelated versions)
./scripts/build-all-x86_64.sh --python 3.12 --cuda 12.9 --ubuntu 22.04 --dry-run
```

`GIT_BUILD_NUMBER`, `BAZEL_BUILD_NUMBER`, `EXTRA_LOCKFILE_HASHES`, `TF_WHEEL_URL`, `ARRAY_RECORD_VERSION`, `ARRAY_RECORD_WHEEL_URL`, and `WHEELS_INDEX_URL` (auto-selected by `--python`: `py3.15/wheels.html` for 3.15, `wheels.html` for 3.12; override with `--wheels-index-url`) are automatically forwarded only to Dockerfiles that declare each `ARG`.

Full plain-text build logs (`--progress plain`) are saved per target and summarized under `build-logs/<timestamp>-<arch>-py<ver>-cuda<ver>/` (symlinked at `build-logs/latest`, gitignored; override with `--log-dir <dir>` or disable with `--no-logs`).

> **Avoiding BuildKit's 2 MiB step log cap:** BuildKit's default `dockerd` limit clips any single `RUN` step's log output after 2 MiB before `docker build` receives it. To capture complete untruncated logs on a build host (especially for LLVM / TensorFlow builds), configure `dockerd` once with:
> ```shell
> sudo mkdir -p /etc/systemd/system/docker.service.d
> printf '[Service]\nEnvironment="BUILDKIT_STEP_LOG_MAX_SIZE=-1"\nEnvironment="BUILDKIT_STEP_LOG_MAX_SPEED=-1"\n' | sudo tee /etc/systemd/system/docker.service.d/buildkit-logs.conf
> sudo systemctl daemon-reload && sudo systemctl restart docker
> ```

### Exporting Built Wheels

Collect `/wheels/*.whl` from all locally built Python 3.15 package images into a single `wheels-scratch:ubuntu20.04-py3.15[-arm64]` scratch image and a runnable `export` image (`ubuntu:20.04` + `/wheels`):

```shell
# x86_64:
./scripts/export-wheels-x86_64.sh
# arm64:
./scripts/export-wheels-arm64.sh

# Optional: filter by wave (--wave 1|2|3|all), require all images (--strict),
# or extract directly to disk (--output ./out)

# Mount and copy/upload wheels interactively:
mkdir -p "$(pwd)/wheels"
docker run --rm -v "$(pwd)/wheels:/mnt" -it export /bin/bash
```

Downstream packages (`editdistance/0.8.1`, `mlcroissant/1.1.1`, `jsonpath-rw/1.4.0`, `orjson/3.13.0`, `apache-beam/2.78.0`, `pyiceberg/0.11.1`, `tensorflow-io/0.37.4`, `tensorflow-text/r2.21`, `tensorflow-metadata/1.19.0.1`, `array-record/0.8.4.1`, `array-record/0.10.0`, `grain/0.2.14`, and `grain/0.2.19`) each have matching `*-ubuntu20.04-py3.15.Dockerfile` files under `linux_x86_64/ubuntu20.04/` and `linux_arm64/ubuntu20.04/`.

## Python 3.15 `macos_arm64` Builds (Ephemeral Tart VM)

To build reproducible `macosx_12_0_arm64` Python 3.15 wheels without host macOS version drift or `/opt/homebrew` contamination, use an ephemeral [Tart](https://github.com/cirruslabs/tart) VM on any Apple Silicon Mac (`brew install cirruslabs/cli/tart`).

Each run clones a pinned public macOS OCI image (default `ghcr.io/cirruslabs/macos-sequoia-xcode:16.3`), isolates `PATH` and `DEVELOPER_DIR`, installs standalone Python 3.15.3 via `uv` (`python-build-standalone`), repairs and audits every wheel (`delocate-wheel`, `otool -L` Homebrew/local ban, `vtool` `minos <= 12.0`, `codesign --verify`, and a clean-venv smoke test), copies the verified wheels out to `wheels-macos-arm64/`, and destroys the VM on exit.

```shell
# Preview the macOS build plan (defaults to --array-record-version 0.10.0 --grain-version 0.2.19)
./scripts/build-macos-tart.sh --dry-run

# Wave 1: build independent cp315 deps (h5py, dm-tree, blosc, editdistance, mlcroissant, jsonpath-rw, apache-beam, pyiceberg, array-record)
./scripts/build-macos-tart.sh --stage wave1 --memory 16384

# Upload Wave 1 wheels and refresh gs://axlearn-wheels/py3.15/wheels.html, then update lockfile hashes:
python3 scripts/add_wheel_hashes.py --wheels-dir ./wheels-macos-arm64 --repos-root /path/to/repos

# Wave 2: build grain + TensorFlow 2.21 (use 32 GB RAM if host allows; reuse Bazel disk cache across VMs)
./scripts/build-macos-tart.sh --stage wave2 --memory 32768 --disk-size 220 \
  --bazel-cache-dir "${HOME}/.cache/bazel-macos-py315" --auto-lockfile-hashes

# Wave 3: build tensorflow-io, tensorflow-text, and tensorflow-metadata
./scripts/build-macos-tart.sh --stage all --memory 32768 --disk-size 220 \
  --bazel-cache-dir "${HOME}/.cache/bazel-macos-py315" --auto-lockfile-hashes
```

- Pass `--local` on an already-ephemeral CI macOS runner (such as GitHub Actions `macos-15`) to run the same hermetic scripts without nested virtualization.
- Optional: bake a reusable local base VM with `uv` + Python 3.15.3 + Bazelisk + `delocate` pre-installed via `common/macos_arm64/tart/macos-sequoia-py3.15.pkr.hcl` and pass `--vm-image macos-sequoia-py3.15`.
- On headless macOS 15+ hosts accessed over SSH, `Virtualization.framework` requires an unlocked keychain: `security unlock-keychain login.keychain`.
