#!/usr/bin/env bash
# Build standalone ViewScanner.dylib (reusable view-hierarchy scanner).
set -euo pipefail
MIN_IOS="${MIN_IOS:-26.0}"; ARCH="${ARCH:-arm64}"
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "${DIR}/../.." && pwd)"
mkdir -p "${ROOT}/dist"
SDK_PATH="$(xcrun -sdk iphoneos --show-sdk-path)"
xcrun -sdk iphoneos clang -dynamiclib -isysroot "${SDK_PATH}" -arch "${ARCH}" \
  -miphoneos-version-min="${MIN_IOS}" -fobjc-arc -Os -Wall \
  -framework Foundation -framework UIKit -framework CoreGraphics -framework QuartzCore \
  -install_name "@rpath/ViewScanner.dylib" \
  -o "${ROOT}/dist/ViewScanner.dylib" "${DIR}/ViewScanner.m"
strip -x "${ROOT}/dist/ViewScanner.dylib"
echo "==> ${ROOT}/dist/ViewScanner.dylib"
