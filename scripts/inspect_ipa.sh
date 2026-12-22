#!/usr/bin/env bash
set -euo pipefail

if [[ $# -lt 1 ]]; then
  echo "用法: $0 /path/to/app.ipa"
  exit 1
fi

IPA_PATH="$1"
if [[ ! -f "${IPA_PATH}" ]]; then
  echo "错误：找不到 IPA 文件: ${IPA_PATH}"
  exit 1
fi

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "${TMP_DIR}"' EXIT

echo "==> 解压 IPA: ${IPA_PATH}"
unzip -q "${IPA_PATH}" -d "${TMP_DIR}"

APP_DIR="$(find "${TMP_DIR}/Payload" -maxdepth 1 -name '*.app' | head -n 1)"
if [[ -z "${APP_DIR}" ]]; then
  echo "错误：Payload 中未找到 .app 目录"
  exit 1
fi

INFO_PLIST="${APP_DIR}/Info.plist"
EXEC_NAME="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "${INFO_PLIST}" 2>/dev/null || basename "${APP_DIR}" .app)"
BIN_PATH="${APP_DIR}/${EXEC_NAME}"

echo "==> App 目录: $(basename "${APP_DIR}")"
echo "==> 主二进制: ${EXEC_NAME}"
echo ""

echo "--- Info.plist 关键字段 ---"
plutil -p "${INFO_PLIST}" | grep -E "CFBundleIdentifier|CFBundleShortVersionString|MinimumOSVersion|UIDesignRequiresCompatibility" || true
echo ""

echo "--- 脱壳状态 (cryptid=0 表示已脱壳) ---"
otool -l "${BIN_PATH}" | grep -A 4 LC_ENCRYPTION_INFO || echo "未找到 LC_ENCRYPTION_INFO"
echo ""

echo "--- 编译 SDK 与最低系统版本 ---"
otool -l "${BIN_PATH}" | grep -A 5 LC_BUILD_VERSION || otool -l "${BIN_PATH}" | grep -A 4 LC_VERSION_MIN_IPHONEOS || true
echo ""

echo "--- 已包含的 App Extensions (.appex) ---"
find "${APP_DIR}/PlugIns" -maxdepth 1 -name '*.appex' 2>/dev/null || echo "无"
