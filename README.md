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
docker build ${PLATFORM_FLAG} . -f llvm-22.1.7-py315-ubuntu20.04.Dockerfile -t llvm:22.1.7-ubuntu20.04${EXTRA_TAG}

# 3. Build unified CUDA 12.9 + LLVM 22.1.7 + Python 3.15 toolchain
cd ../cuda-12.9-toolchain-py315
docker build ${PLATFORM_FLAG} . -f cuda-12.9-toolchain-py315-ubuntu20.04.Dockerfile -t cuda-12.9-toolchain:py315-ubuntu20.04${EXTRA_TAG}

# 4. Build missing PyPI cp315 dependency wheels (h5py, dm-tree, blosc, array-record, grain)
cd ../../../../h5py/3.16.0/linux_${ARCH}/ubuntu20.04
docker build ${PLATFORM_FLAG} . -f h5py-3.16.0-py315-ubuntu20.04.Dockerfile -t h5py:3.16.0-py315-ubuntu20.04${EXTRA_TAG}

cd ../../../../dm-tree/0.1.10/linux_${ARCH}/ubuntu20.04
docker build ${PLATFORM_FLAG} . -f dm-tree-0.1.10-py315-ubuntu20.04.Dockerfile -t dm-tree:0.1.10-py315-ubuntu20.04${EXTRA_TAG}

cd ../../../../blosc/1.11.4/linux_${ARCH}/ubuntu20.04
docker build ${PLATFORM_FLAG} . -f blosc-1.11.4-py315-ubuntu20.04.Dockerfile -t blosc:1.11.4-py315-ubuntu20.04${EXTRA_TAG}

cd ../../../../array-record/0.10.0/linux_${ARCH}/ubuntu20.04
docker build ${PLATFORM_FLAG} . -f array-record-0.10.0-py315-ubuntu20.04.Dockerfile -t array-record:0.10.0-py315-ubuntu20.04${EXTRA_TAG}

cd ../../../../grain/0.2.14/linux_${ARCH}/ubuntu20.04
docker build ${PLATFORM_FLAG} . -f grain-0.2.14-py315-ubuntu20.04.Dockerfile -t grain:0.2.14-py315-ubuntu20.04${EXTRA_TAG}

# 5. Build TensorFlow 2.21 and downstream packages
cd ../../../../tensorflow/r2.21/linux_${ARCH}/ubuntu20.04
docker build ${PLATFORM_FLAG} . -f tensorflow-r2.21.0.3-py315-ubuntu20.04.Dockerfile -t tensorflow:r2.21.0.3-py315-ubuntu20.04${EXTRA_TAG} --build-arg GIT_BUILD_NUMBER=20261211
```

Downstream packages (`tensorflow-io/0.37.4`, `tensorflow-text/r2.21`, `tensorflow-metadata/1.19.0.1`, `array-record/0.10.0`, and `grain/0.2.14`) each have matching `*-py315-ubuntu20.04.Dockerfile` files under `linux_x86_64/ubuntu20.04/` and `linux_arm64/ubuntu20.04/`.
