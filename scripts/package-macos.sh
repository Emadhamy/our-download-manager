#!/bin/bash
#agra: package-macos.sh
# بناء صورة قرص ماك (.dmg) من مخرجات Flutter Desktop.
# الاستخدام: sh scripts/package-macos.sh
set -e

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
APP="$ROOT/mobile/flutter_app"
VERSION="0.0.1"

APP_BUNDLE=$(ls -d "$APP"/build/macos/Build/Products/Release/*.app 2>/dev/null | head -n 1)
if [ -z "$APP_BUNDLE" ]; then
  echo "لم يتم العثور على تطبيق ماك (.app). شغّل أولاً: sh scripts/build-desktop.sh macos" >&2
  exit 1
fi

ARCH=$(uname -m) # arm64 أو x86_64
DMG_NAME="odm-macos-${VERSION}-${ARCH}.dmg"
DMG_PATH="$ROOT/dist/$DMG_NAME"

echo "== إنشاء ملف .dmg =="
rm -f "$DMG_PATH"
hdiutil create -volname "Our Download Manager" \
  -srcfolder "$APP_BUNDLE" \
  -ov -format UDZO \
  -o "$DMG_PATH"
echo "تم الإنشاء: $DMG_PATH"
