#!/usr/bin/env bash
set -euo pipefail

MELON_COMMIT="b86390e4428bf38ce4c1ce0e9ca446d6d25955e8" # tag 1.1
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK_DIR="${ROOT_DIR}/.build-melonds"
VENDOR_DIR="${ROOT_DIR}/Vendor/melonDS"

if [[ -f "${VENDOR_DIR}/lib/libcore.a" && -f "${VENDOR_DIR}/lib/libteakra.a" && -f "${VENDOR_DIR}/include/NDS.h" ]]; then
  echo "melonDS 1.1 ya compilado en ${VENDOR_DIR}"
  exit 0
fi

rm -rf "${WORK_DIR}" "${VENDOR_DIR}"
mkdir -p "${WORK_DIR}" "${VENDOR_DIR}/lib" "${VENDOR_DIR}/include"

echo "Clonando melonDS 1.1 (${MELON_COMMIT})..."
git clone --depth 1 --branch 1.1 https://github.com/melonDS-emu/melonDS.git "${WORK_DIR}/src"
ACTUAL_COMMIT="$(git -C "${WORK_DIR}/src" rev-parse HEAD)"
if [[ "${ACTUAL_COMMIT}" != "${MELON_COMMIT}" ]]; then
  echo "ERROR: commit inesperado de melonDS: ${ACTUAL_COMMIT} (esperado ${MELON_COMMIT})" >&2
  exit 1
fi

echo "Configurando CMake para iOS arm64 (sin JIT, sin OpenGL, sin Qt/SDL)..."
cmake -S "${WORK_DIR}/src" -B "${WORK_DIR}/build" -G Ninja \
  -DCMAKE_SYSTEM_NAME=iOS \
  -DCMAKE_OSX_ARCHITECTURES=arm64 \
  -DCMAKE_OSX_DEPLOYMENT_TARGET=16.0 \
  -DCMAKE_OSX_SYSROOT=iphoneos \
  -DCMAKE_BUILD_TYPE=Release \
  -DBUILD_QT_SDL=OFF \
  -DENABLE_JIT=OFF \
  -DENABLE_OGLRENDERER=OFF \
  -DENABLE_GDBSTUB=OFF \
  -DENABLE_LTO_RELEASE=OFF \
  -DENABLE_LTO=OFF

echo "Compilando libcore.a y libteakra.a..."
cmake --build "${WORK_DIR}/build" --target core teakra -j"$(sysctl -n hw.ncpu)"

cp "${WORK_DIR}/build/src/libcore.a" "${VENDOR_DIR}/lib/libcore.a"
cp "${WORK_DIR}/build/src/teakra/src/libteakra.a" "${VENDOR_DIR}/lib/libteakra.a"

echo "Copiando cabeceras..."
rsync -a --include='*/' --include='*.h' --include='*.hpp' --exclude='*' "${WORK_DIR}/src/src/" "${VENDOR_DIR}/include/"
rsync -a --include='*/' --include='*.h' --exclude='*' "${WORK_DIR}/build/src/" "${VENDOR_DIR}/include/"

rm -rf "${WORK_DIR}"
echo "Listo: ${VENDOR_DIR}"
