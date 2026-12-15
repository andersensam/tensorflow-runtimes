# syntax=docker/dockerfile:1

ARG TARGET=tensorflow-text
ARG BASE_IMAGE=cuda-12.9-toolchain:ubuntu20.04-py3.15-arm64

# Use the CUDA 12.9 + LLVM 22.1.7 + Python 3.15 runtime image
FROM --platform=linux/arm64 ${BASE_IMAGE} AS tensorflow-text-build

RUN mkdir -p /workspace/text
WORKDIR /workspace/text

# Enable busting the cache and forcing a git refresh and new bazel build
ARG GIT_BUILD_NUMBER 0

# Initialize the TensorFlow Text repo
RUN git init /workspace/text && git config --global --add safe.directory /workspace/text && \
    git remote add origin https://github.com/andersensam/text && \
    git -c protocol.version=2 fetch --no-tags --prune --no-recurse-submodules --depth=1 origin && \
    git checkout 2.21

# Enable busting the cache and forcing just a new bazel build
ARG BAZEL_BUILD_NUMBER 0
ARG WHEELS_INDEX_URL="https://storage.googleapis.com/axlearn-wheels/py3.15/wheels.html"
# Optional comma-separated "pkg==ver:sha256" entries to append to the lockfile
# before building (useful when bootstrapping a new arch before pushing lockfile updates)
ARG EXTRA_LOCKFILE_HASHES=""
RUN python3.15 - "${EXTRA_LOCKFILE_HASHES}" oss_scripts/pip_package/requirements_lock_3_15.txt <<'PYEOF'
import re, sys
entries, path = sys.argv[1], sys.argv[2]
if not entries.strip():
    sys.exit(0)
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

# Set the env since we aren't using the normal build targets
ENV PYTHON_BIN_PATH="/opt/python3.15/bin/python3.15" \
    PYTHON_LIB_PATH="/opt/venv/lib/python3.15/site-packages" \
    HERMETIC_PYTHON_VERSION=3.15 \
    HERMETIC_CUDA_VERSION="12.9.2" \
    HERMETIC_CUDNN_VERSION="9.8.0" \
    HERMETIC_CUDA_COMPUTE_CAPABILITIES="compute_90,compute_100,compute_101,compute_103,compute_120,sm_90a,sm_100a,sm_101a,sm_103,sm_103a,sm_120a" \
    HERMETIC_NCCL_VERSION="2.27.7" \
    CLANG_CUDA_COMPILER_PATH="/opt/llvm/bin/clang" \
    CPP_PATH="/opt/llvm/bin/clang++" \
    CXX="/opt/llvm/bin/clang++" \
    GCC_PATH="/opt/llvm/bin/clang" \
    CC="/opt/llvm/bin/clang" \
    CLANG_COMPILER_PATH="/opt/llvm/bin/clang"

# Copy the configs into the image
COPY text_r2.21_ubuntu20.04_py3.15_arm64.brc .bazelrc
COPY text_r2.21_ubuntu20.04_py3.15_arm64.tfc .tf_configure.bazelrc
# Use the TensorFlow cache, if it exists since it pulls many of the same deps
RUN --mount=type=cache,target=/root/.cache/bazel,id=bazel-cache-r2.21.0.3-ubuntu20.04-py3.15-arm64 \
    bazel run --experimental_repo_remote_exec --repo_env=USE_PYWRAP_RULES=False --repo_env=WHEELS_INDEX_URL=${WHEELS_INDEX_URL} \
      //oss_scripts/pip_package:build_pip_package -- /workspace/text/dist

# Export the wheels
RUN --mount=type=cache,target=/root/.cache/bazel,id=bazel-cache-r2.21.0.3-ubuntu20.04-py3.15-arm64 \
    cp /workspace/text/dist/*.whl /workspace && \
    chmod u+w /workspace/tensorflow_text-*.whl && \
    wheel tags --platform-tag=manylinux_2_31_aarch64 --remove /workspace/tensorflow_text-*.whl && \
    mkdir -p /mnt/export && cp -rf /workspace/*.whl /mnt/export

FROM scratch AS tensorflow-text
COPY --from=tensorflow-text-build /mnt/export /wheels
