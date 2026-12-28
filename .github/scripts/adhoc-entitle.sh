#!/bin/bash
# 封存時不簽章，再用臨時簽章把權限檔帶進 App；匯出時 Xcode 會照這份權限換成上架用的正式簽章。
# 為什麼不讓 Xcode 在封存時自動簽：每台用完就丟的雲端 Mac 都會跟 Apple 多要一張開發憑證，
# 機器名稱撞到舊憑證就整步失敗（Revoke certificate…），2026-12-28 連撞三次。上架簽章用不到開發憑證。
# 用法：APPLE_TEAM_ID=… adhoc-entitle.sh <BroccoliCam.app> <BroccoliCam.entitlements>
set -euo pipefail
APP="$1"
ENT="$RUNNER_TEMP/archive.entitlements"
cp "$2" "$ENT"
BUNDLE_ID=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Info.plist")
/usr/libexec/PlistBuddy \
  -c "Add :application-identifier string $APPLE_TEAM_ID.$BUNDLE_ID" \
  -c "Add :com.apple.developer.team-identifier string $APPLE_TEAM_ID" "$ENT"
# 這支只會簽最外層。以後 App 裡多了 framework 或小工具，要先改這裡，不能默默漏簽。
if [ -d "$APP/PlugIns" ] || [ -n "$(ls -A "$APP/Frameworks" 2>/dev/null)" ]; then
  echo "::error::App 裡有 Frameworks 或 PlugIns，adhoc-entitle.sh 要先補上內層的簽章。"
  exit 1
fi
codesign --force --sign - --entitlements "$ENT" --generate-entitlement-der "$APP"
codesign --verify --strict "$APP"
