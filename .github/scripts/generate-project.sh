#!/bin/bash
# 裝 xcodegen、產生 Xcode 專案。Intel 的機器用 brew 會從原始碼現編，要十幾分鐘，所以直接抓官方編好的（Intel、Apple 晶片都能跑）。
# 換版本時兩個值一起改，SHA256 在 GitHub release 頁上。
set -euo pipefail
VERSION=2.49.1
SHA256=85a9fc411a8d0c1679093b9cd56f6cc4d6b360758eb8a0819cc730e10730f63b
DIR="$RUNNER_TEMP/xcodegen-$VERSION"
curl -fsSL --retry 5 --retry-all-errors -o "$RUNNER_TEMP/xcodegen.zip" \
  "https://github.com/yonaskolb/XcodeGen/releases/download/$VERSION/xcodegen.zip"
echo "$SHA256  $RUNNER_TEMP/xcodegen.zip" | shasum -a 256 -c -
unzip -q -o "$RUNNER_TEMP/xcodegen.zip" -d "$DIR"
"$DIR/xcodegen/bin/xcodegen" --version
"$DIR/xcodegen/bin/xcodegen" generate
