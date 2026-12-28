#!/bin/bash
# 確認編出來的 App 只支援 iPhone（UIDeviceFamily 是 [1]）。
# XcodeGen 會在 target 那層套預設值「1,2」，寫在整個專案那層的 "1" 會被蓋掉；2026-12-26 送審時才發現 build 86 也支援 iPad。
# 支援 iPad 的版本一旦上架就不能拿掉，所以編錯就停，不上傳。用法：check-iphone-only.sh <BroccoliCam.app>
set -euo pipefail
FAMILY=$(plutil -extract UIDeviceFamily json -o - "$1/Info.plist" | tr -d ' \n')
echo "UIDeviceFamily：$FAMILY"
if [ "$FAMILY" != "[1]" ]; then
  echo "::error::App 不是只支援 iPhone（UIDeviceFamily=${FAMILY}），看 project.yml 的 TARGETED_DEVICE_FAMILY。"
  exit 1
fi
