#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
BUILD_DIR="$ROOT_DIR/build"
APP_BUNDLE="$BUILD_DIR/SuperMenu.app"
APP_MACOS_DIR="$APP_BUNDLE/Contents/MacOS"
APP_RES_DIR="$APP_BUNDLE/Contents/Resources"
APP_TPL_DIR="$APP_RES_DIR/Templates"
EXT_BUNDLE="$APP_BUNDLE/Contents/PlugIns/SuperMenuFinder.appex"
EXT_MACOS_DIR="$EXT_BUNDLE/Contents/MacOS"

rm -rf "$BUILD_DIR"
mkdir -p "$APP_MACOS_DIR" "$APP_TPL_DIR" "$EXT_MACOS_DIR"

echo "==> 生成内置 Office 空白模板 (.docx / .xlsx / .pptx)"
python3 "$ROOT_DIR/Resources/generate_templates.py" "$APP_TPL_DIR"

echo "==> 编译 FinderSync 扩展: SuperMenuFinder.appex"
swiftc -O -application-extension \
  "$ROOT_DIR/Sources/Shared/Models.swift" \
  "$ROOT_DIR/Sources/Shared/ConfigStore.swift" \
  "$ROOT_DIR/Sources/FinderExtension/FinderSync.swift" \
  -framework AppKit \
  -framework FinderSync \
  -framework Foundation \
  -framework UniformTypeIdentifiers \
  -Xlinker -e -Xlinker _NSExtensionMain \
  -o "$EXT_MACOS_DIR/SuperMenuFinder"

cp "$ROOT_DIR/Resources/ExtensionInfo.plist" "$EXT_BUNDLE/Contents/Info.plist"

echo "==> 编译主程序: SuperMenu.app"
swiftc -O \
  "$ROOT_DIR/Sources/Shared/Models.swift" \
  "$ROOT_DIR/Sources/Shared/ConfigStore.swift" \
  "$ROOT_DIR/Sources/HostApp/ActionExecutor.swift" \
  "$ROOT_DIR/Sources/HostApp/SettingsView.swift" \
  "$ROOT_DIR/Sources/HostApp/SuperMenuApp.swift" \
  -framework AppKit \
  -framework SwiftUI \
  -framework CryptoKit \
  -framework ServiceManagement \
  -framework UniformTypeIdentifiers \
  -o "$APP_MACOS_DIR/SuperMenu"

cp "$ROOT_DIR/Resources/HostInfo.plist" "$APP_BUNDLE/Contents/Info.plist"
if [[ -f "$ROOT_DIR/Resources/AppIcon.icns" ]]; then
  cp "$ROOT_DIR/Resources/AppIcon.icns" "$APP_RES_DIR/AppIcon.icns"
fi

echo "==> 代码签名（先签沙盒扩展，再签主程序）"
codesign --force --sign - \
  --entitlements "$ROOT_DIR/Resources/Extension.entitlements" \
  "$EXT_BUNDLE"
codesign --force --sign - "$APP_BUNDLE"

echo "==> 编译完成: $APP_BUNDLE"

if [[ "${1:-}" == "--install" ]]; then
  echo "==> 安装到 /Applications/SuperMenu.app 并注册 FinderSync 扩展"
  pkill -x SuperMenu 2>/dev/null || true
  pkill -x SuperMenuFinder 2>/dev/null || true
  rm -rf "/Applications/SuperMenu.app"
  cp -R "$APP_BUNDLE" "/Applications/SuperMenu.app"
  touch "/Applications/SuperMenu.app"

  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister \
    -f "/Applications/SuperMenu.app" >/dev/null 2>&1 || true

  pluginkit -a "/Applications/SuperMenu.app/Contents/PlugIns/SuperMenuFinder.appex" || true
  pluginkit -e use -i "com.codingcn.SuperMenu.FinderSync" || true

  echo "==> 安装完成！"
fi
