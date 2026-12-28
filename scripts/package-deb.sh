#!/bin/bash
#agra: package-deb.sh
# بناء حزمة تثبيت لينكس (.deb) من مخرجات Flutter Desktop.
# الاستخدام: sh scripts/package-deb.sh
set -e

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
APP="$ROOT/mobile/flutter_app"
APP_NAME="odm-app"
VERSION="0.0.1"
PKG_DIR="package/deb"

# 긍정: إيجاد مجلد الباندل الناتج من Flutter للينكس
BUNDLE_SRC=$(ls -d "$APP"/build/linux/*/release/bundle 2>/dev/null | head -n 1)
if [ -z "$BUNDLE_SRC" ]; then
  echo "لم يتم العثور على构建 لينكس. شغّل أولاً: sh scripts/build-desktop.sh linux" >&2
  exit 1
fi

PLATFORM_DIR=$(basename "$(dirname "$(dirname "$BUNDLE_SRC")")") # مثال: x64 أو arm64
DEB_ARCH="amd64"
[ "$PLATFORM_DIR" = "x64" ] && DEB_ARCH="amd64"
[ "$PLATFORM_DIR" = "arm64" ] && DEB_ARCH="arm64"

echo "== تنظيف وتجهيز مجلد الحزمة =="
rm -rf "$PKG_DIR"
mkdir -p "$PKG_DIR/DEBIAN"
mkdir -p "$PKG_DIR/usr/local/bin"
mkdir -p "$PKG_DIR/usr/lib/$APP_NAME"
mkdir -p "$PKG_DIR/usr/share/applications"
mkdir -p "$PKG_DIR/usr/share/icons/hicolor/256x256/apps"

echo "== نسخ ملفات البرنامج =="
cp -r "$BUNDLE_SRC"/* "$PKG_DIR/usr/lib/$APP_NAME/"
chmod +x "$PKG_DIR/usr/lib/$APP_NAME/odm_app"

# رابط تشغيلي PATH
ln -sf /usr/lib/$APP_NAME/odm_app "$PKG_DIR/usr/local/bin/odm-app"

echo "== إنشاء ملف دخول سطح المكتب (.desktop) =="
cat > "$PKG_DIR/usr/share/applications/odm-app.desktop" <<'EOF'
[Desktop Entry]
Name=Our Download Manager
GenericName=مدير تحميلات
Comment=مدير تحميلات حديث متعدد الاتصالات مع دعم الفيديو والواجهة العربية
Exec=odm-app
Icon=odm-app
Terminal=false
Type=Application
Categories=Network;FileTransfer;Download;
EOF

echo "== نسخ الأيقونة =="
if [ -f "$APP/linux/runner/resources/app_icon.png" ]; then
  cp "$APP/linux/runner/resources/app_icon.png" \
     "$PKG_DIR/usr/share/icons/hicolor/256x256/apps/odm-app.png"
fi

echo "== إنشاء ملف التحكم في الحزمة =="
cat > "$PKG_DIR/DEBIAN/control" <<EOF
Package: $APP_NAME
Version: $VERSION
Section: net
Priority: optional
Architecture: $DEB_ARCH
Depends: libgtk-3-0, liblzma5, libstdc++6
Maintainer: Emad Hamdy <emad@example.com>
Description: مدير تحميلات حديث متعدد المنصات (رست + فلتر)
 يدعم التحميل متعدد الاتصالات، تحميل الفيديو، استخراج الصوت،
 الطوابير والمجدولة، التشفير الاختياري، ودعم اللغة العربية الكامل RTL.
EOF

echo "== بناء الحزمة .deb =="
dpkg-deb --build "$PKG_DIR" "$ROOT/dist/odm-app_${VERSION}_${DEB_ARCH}.deb"
echo "تم الإنشاء: dist/odm-app_${VERSION}_${DEB_ARCH}.deb"
