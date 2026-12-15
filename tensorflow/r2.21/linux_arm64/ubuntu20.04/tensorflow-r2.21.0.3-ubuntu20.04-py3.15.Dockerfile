# syntax=docker/dockerfile:1

ARG TARGET=tensorflow
ARG BASE_IMAGE=cuda-12.9-toolchain:ubuntu20.04-py3.15-arm64

# Use the CUDA 12.9 + LLVM 22.1.7 + Python 3.15 runtime image
# (common/linux_arm64/ubuntu20.04/cuda-12.9-toolchain)
FROM --platform=linux/arm64 ${BASE_IMAGE} AS build

WORKDIR /workspace/tensorflow

# Enable busting the cache and forcing a git refresh and new bazel build
ARG GIT_BUILD_NUMBER 0

# Initialize the TensorFlow repo
RUN git init /workspace/tensorflow && git config --global --add safe.directory /workspace/tensorflow && \
    git remote add origin https://github.com/andersensam/tensorflow && \
    git -c protocol.version=2 fetch --no-tags --prune --no-recurse-submodules --depth=1 origin && \
    git checkout r2.21

# Enable busting the cache and forcing just a new bazel build
ARG BAZEL_BUILD_NUMBER 0
ARG WHEELS_INDEX_URL="https://storage.googleapis.com/axlearn-wheels/py3.15/wheels.html"
# Optional comma-separated "pkg==ver:sha256" entries to append to the lockfile
# before building (useful when bootstrapping a new arch before pushing lockfile updates)
ARG EXTRA_LOCKFILE_HASHES=""
RUN python3.15 - "${EXTRA_LOCKFILE_HASHES}" requirements_lock_3_15.txt <<'PYEOF'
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

# Copy the CUDA + Python 3.15 config into the image
COPY tf_r2.21.0.3_ubuntu20.04_py3.15_arm64.brc .tf_configure.bazelrc
ENV HERMETIC_PYTHON_VERSION=3.15
RUN --mount=type=cache,target=/root/.cache/bazel,id=bazel-cache-r2.21.0.3-ubuntu20.04-py3.15-arm64 \
    bazel build //tensorflow/tools/pip_package:wheel --repo_env=WHEEL_NAME=tensorflow --repo_env=WHEELS_INDEX_URL=${WHEELS_INDEX_URL} --config=cuda --config=cuda_wheel \
        --copt=-Wno-gnu-offsetof-extensions --copt=-Wno-error --copt=-Wno-c23-extensions --verbose_failures \
        --copt=-Wno-macro-redefined --features=-layering_check --features=-use_header_modules --copt=-DBORINGSSL_PREFIX=TF \
        --linkopt=--rtlib=compiler-rt \
        --linkopt=--unwindlib=libgcc \
        --host_linkopt=--rtlib=compiler-rt \
        --host_linkopt=--unwindlib=libgcc

# Export the wheels
RUN --mount=type=cache,target=/root/.cache/bazel,id=bazel-cache-r2.21.0.3-ubuntu20.04-py3.15-arm64 \
    cp /workspace/tensorflow/bazel-bin/tensorflow/tools/pip_package/wheel_house/*.whl /workspace && \
    chmod u+w /workspace/tensorflow-*.whl && \
    wheel tags --platform-tag=manylinux_2_31_aarch64 --remove /workspace/tensorflow-*.whl && \
    mkdir -p /mnt/export && cp -rf /workspace/*.whl /mnt/export

FROM scratch AS tensorflow
COPY --from=build /mnt/export /wheels
