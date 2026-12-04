#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

if ! command -v xcodebuild >/dev/null 2>&1; then
  echo '需要安装包含 iOS 26 SDK 的 Xcode，当前环境无法编译原生 iPhone App。' >&2
  exit 69
fi
sdk_version=$(xcrun --sdk iphoneos --show-sdk-version)
if [ "${sdk_version%%.*}" -lt 26 ]; then
  echo '请切换到包含 iOS 26 或更高 SDK 的 Xcode。' >&2
  exit 69
fi

build_action=${1:-build}
case "$build_action" in
  build)
    xcodebuild -project LumaCamera.xcodeproj -scheme LumaCamera -configuration Debug \
      -destination 'generic/platform=iOS Simulator' -derivedDataPath build \
      CODE_SIGNING_ALLOWED=NO build
    ;;
  test)
    test_device_id=$(xcrun simctl list devices available --json | python3 -c '
import json,sys
data=json.load(sys.stdin)["devices"]
for runtime in sorted(data, reverse=True):
    if "iOS-" not in runtime:
        continue
    major=int(runtime.split("iOS-",1)[1].split("-")[0])
    if major < 26:
        continue
    for device in data[runtime]:
        if device["name"].startswith("iPhone"):
            print(device["udid"])
            sys.exit(0)
sys.exit("未找到 iOS 26 及以上的 iPhone 模拟器，请先在 Xcode 安装运行时。")
')
    xcodebuild -project LumaCamera.xcodeproj -scheme LumaCamera -configuration Debug \
      -destination "platform=iOS Simulator,id=$test_device_id" -derivedDataPath build \
      -parallel-testing-enabled NO -resultBundlePath "build/Tests-$(date -u +%Y%m%dT%H%M%SZ).xcresult" \
      CODE_SIGNING_ALLOWED=NO test
    ;;
  device|ipa)
    xcodebuild -project LumaCamera.xcodeproj -scheme LumaCamera -configuration Release \
      -destination 'generic/platform=iOS' -derivedDataPath build \
      CODE_SIGNING_ALLOWED=NO build
    if [ "$build_action" = ipa ]; then
      python3 scripts/package-unsigned-ipa.py \
        build/Build/Products/Release-iphoneos/LumaCamera.app \
        build/ipa/Camrea-Pro-Max-Ultra-Plus-unsigned.ipa
    else
      echo '输出是未签名 .app，安装前需要签名。'
    fi
    ;;
  *) echo '用法：./scripts/build.sh [build|test|device|ipa]' >&2; exit 64 ;;
esac
