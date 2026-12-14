#!/usr/bin/env bash
# Hermetic macOS ARM64 build for h5py 3.16.0 (Python 3.15) with source-built HDF5 1.14.6.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../../.." && pwd)"
# shellcheck source=../../../common/macos_arm64/lib/hermetic_env.sh
source "${REPO_ROOT}/common/macos_arm64/lib/hermetic_env.sh"

ensure_isolated_tools
print_macos_env_summary

uv pip install --python "${PYTHON_BIN}" cmake "Cython>=3.0.0,<4" "numpy>=2.5.0,<3" packaging pkgconfig setuptools wheel

BUILD_DIR="${WORK_ROOT}/h5py-3.16.0"
HDF5_PREFIX="${BUILD_DIR}/hdf5-install"
rm -rf "${BUILD_DIR}"
mkdir -p "${BUILD_DIR}"
cd "${BUILD_DIR}"

echo ">>> Building HDF5 1.14.6 from source (deployment target ${MACOSX_DEPLOYMENT_TARGET})"
curl -fsSL -o hdf5-1.14.6.tar.gz \
  https://github.com/HDFGroup/hdf5/releases/download/hdf5_1.14.6/hdf5-1.14.6.tar.gz
tar -xf hdf5-1.14.6.tar.gz

cmake -S hdf5-1.14.6 -B hdf5-build \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_OSX_DEPLOYMENT_TARGET="${MACOSX_DEPLOYMENT_TARGET}" \
  -DCMAKE_OSX_ARCHITECTURES=arm64 \
  -DCMAKE_IGNORE_PREFIX_PATH="/opt/homebrew;/usr/local" \
  -DBUILD_SHARED_LIBS=ON \
  -DBUILD_STATIC_LIBS=OFF \
  -DHDF5_BUILD_HL_LIB=ON \
  -DHDF5_BUILD_CPP_LIB=OFF \
  -DHDF5_BUILD_TOOLS=OFF \
  -DHDF5_BUILD_EXAMPLES=OFF \
  -DBUILD_TESTING=OFF \
  -DHDF5_ENABLE_Z_LIB_SUPPORT=ON \
  -DCMAKE_INSTALL_PREFIX="${HDF5_PREFIX}"
cmake --build hdf5-build -j"$(macos_nproc)"
cmake --install hdf5-build
rm -rf hdf5-1.14.6 hdf5-1.14.6.tar.gz hdf5-build

echo ">>> Cloning and building h5py 3.16.0"
git clone --depth 1 --branch 3.16.0 https://github.com/h5py/h5py.git "${BUILD_DIR}/h5py"
cd "${BUILD_DIR}/h5py"

HDF5_DIR="${HDF5_PREFIX}" \
  "${PYTHON_BIN}" -m pip wheel --no-build-isolation --no-deps -w dist .

RAW_WHL="$(ls -1 dist/*.whl | head -n 1)"
"${REPO_ROOT}/common/macos_arm64/lib/audit_wheel.sh" \
  --wheel "${RAW_WHL}" \
  --out-dir "${WHEELS_OUT_DIR}" \
  --extra-search-dir "${HDF5_PREFIX}/lib" \
  --smoke-cmd "import h5py, numpy as np, tempfile, os; p = os.path.join(tempfile.mkdtemp(), 't.h5'); f = h5py.File(p, 'w'); f.create_dataset('d', data=np.arange(4)); f.close(); f = h5py.File(p, 'r'); assert list(f['d'][:]) == [0, 1, 2, 3]; print('SUCCESS: h5py', h5py.__version__, 'HDF5', h5py.version.hdf5_version)"

rm -rf "${BUILD_DIR}"
