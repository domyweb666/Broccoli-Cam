#!/bin/bash
# 上傳前核對匯出的 ipa：正式簽章、iCloud 權限都在、不是除錯版、build 編號對。少一樣就停，不上傳。
# 用法：check-ipa.sh <匯出資料夾> <build 編號>
set -euo pipefail
IPA=$(ls "$1"/*.ipa | head -1)
DIR="$RUNNER_TEMP/ipa-check"
rm -rf "$DIR"; mkdir -p "$DIR"
unzip -q "$IPA" -d "$DIR"
APP=$(ls -d "$DIR"/Payload/*.app)
fail() { echo "::error::$1"; exit 1; }
codesign --verify --strict "$APP" || fail "簽章驗不過"
INFO=$(codesign -dvv "$APP" 2>&1)
grep -q "Authority=.*Distribution" <<< "$INFO" || fail "不是上架用的 Distribution 簽章"
codesign -d --entitlements "$DIR/ent.plist" --xml "$APP" 2>/dev/null
get() { /usr/libexec/PlistBuddy -c "Print :$1" "$DIR/ent.plist" 2>/dev/null || true; }
C=iCloud.org.domyweb.broccolicam
get com.apple.developer.icloud-container-identifiers | grep -q "$C" || fail "少了 iCloud 容器權限"
get com.apple.developer.ubiquity-container-identifiers | grep -q "$C" || fail "少了 iCloud 雲碟權限"
get com.apple.developer.icloud-services | grep -q CloudDocuments || fail "少了 iCloud 文件權限"
[ "$(get get-task-allow)" != "true" ] || fail "這是除錯版的簽章"
BUILD=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP/Info.plist")
[ "$BUILD" = "$2" ] || fail "build 編號是 ${BUILD}，應該是 $2"
bash "$(dirname "$0")/check-iphone-only.sh" "$APP"
echo "核對通過：build ${BUILD}，iCloud 環境：$(get com.apple.developer.icloud-container-environment)"
