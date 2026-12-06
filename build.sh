#!/bin/bash
# Build the native Swift / AppKit OC Theme Studio app bundle.
set -euo pipefail

# 本机 Xcode 工具链损坏（clang 模块缓存 invalid），必须固定走 CLT：
# 不设时会撞上 /var/folders/.../ModuleCache/*.pcm is not a valid module file。
export DEVELOPER_DIR=/Library/Developer/CommandLineTools

HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"
APP="$ROOT/OC Theme Studio (Swift).app"
BUILD="$HERE/.build"

echo "==> 编译 Swift 源码"
mkdir -p "$BUILD"
/usr/bin/swiftc \
  -target x86_64-apple-macosx11.0 \
  -O \
  -o "$BUILD/OCThemeStudioSwift" \
  "$HERE"/Sources/*.swift

echo "==> 组装 .app bundle"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BUILD/OCThemeStudioSwift" "$APP/Contents/MacOS/OCThemeStudioSwift"
chmod +x "$APP/Contents/MacOS/OCThemeStudioSwift"
cp "$HERE/Info.plist" "$APP/Contents/Info.plist"

if [ -f "$ROOT/OC Theme Studio.app/Contents/Resources/app.icns" ]; then
  cp "$ROOT/OC Theme Studio.app/Contents/Resources/app.icns" "$APP/Contents/Resources/app.icns"
fi

# Seed the app with three generated sample themes for a fresh install.
mkdir -p "$APP/Contents/Resources/themes"
for d in "$ROOT"/themes/t_d000000*; do
  [ -d "$d" ] && cp -R "$d" "$APP/Contents/Resources/themes/"
done

# Curated icon pool + preset definitions used by "新建主题" and "识别启动项".
if [ -d "$HERE/Presets" ]; then
  rm -rf "$APP/Contents/Resources/Presets"
  cp -R "$HERE/Presets" "$APP/Contents/Resources/Presets"
fi

# Offline theme-store catalog (demo themes so the store works without a server).
if [ -d "$HERE/Store" ]; then
  rm -rf "$APP/Contents/Resources/Store"
  cp -R "$HERE/Store" "$APP/Contents/Resources/Store"
fi

# ocvalidate 1.0.8 (universal) from the QEMU toolkit. OCAT's bundled copy is
# pinned to 0.8.8, which reports false errors on current configs.
if [ -x "$ROOT/qemu-fa506iv/debug/extracted/Utilities/ocvalidate/ocvalidate" ]; then
  mkdir -p "$APP/Contents/Resources/OCTools"
  cp "$ROOT/qemu-fa506iv/debug/extracted/Utilities/ocvalidate/ocvalidate" \
    "$APP/Contents/Resources/OCTools/ocvalidate"
fi

# Bundled OCAuxiliaryTools (MIT, see Vendor/OCAuxiliaryTools-LICENSE.txt).
# The sidebar button launches this copy, falling back to /Applications.
if [ -d "$HERE/Vendor/OCAuxiliaryTools.app" ]; then
  cp -R "$HERE/Vendor/OCAuxiliaryTools.app" "$APP/Contents/Resources/OCAuxiliaryTools.app"
  /usr/bin/xattr -dr com.apple.quarantine \
    "$APP/Contents/Resources/OCAuxiliaryTools.app" 2>/dev/null || true
  cp "$HERE/Vendor/OCAuxiliaryTools-LICENSE.txt" \
    "$APP/Contents/Resources/OCAuxiliaryTools-LICENSE.txt"
fi

# Real QEMU boot preview runtime: QEMU binary, OVMF firmware and a read-only
# EFI base copied into the app bundle. The app never writes to this base.
if [ -d "$ROOT/qemu-fa506iv/install" ] && [ -d "$ROOT/qemu-fa506iv/efi-base" ]; then
  QEMU_RES="$APP/Contents/Resources/QEMU"
  QEMU_LIB="$QEMU_RES/lib"
  mkdir -p "$QEMU_RES" "$QEMU_LIB"
  cp -R "$ROOT/qemu-fa506iv/install/." "$QEMU_RES/"
  cp -R "$ROOT/qemu-fa506iv/efi-base" "$QEMU_RES/"

  # Rewrite Homebrew absolute dylib paths to paths inside the app bundle so the
  # DMG does not depend on the developer machine's /usr/local/opt layout.
  QEMU_BIN="$QEMU_RES/bin/qemu-system-x86_64"
  queue=("$QEMU_BIN")
  while [ "${#queue[@]}" -gt 0 ]; do
    bin="${queue[0]}"
    queue=("${queue[@]:1}")
    deps="$(/usr/bin/otool -L "$bin" 2>/dev/null \
      | /usr/bin/awk 'NR>1 {gsub(/^[ \t]+/, ""); split($0, a, " "); print a[1]}' \
      | /usr/bin/grep '^/usr/local/' || true)"
    while IFS= read -r dep; do
      [ -n "$dep" ] || continue
      leaf="$(/usr/bin/basename "$dep")"
      if [ ! -f "$QEMU_LIB/$leaf" ]; then
        cp "$dep" "$QEMU_LIB/$leaf"
        chmod u+w "$QEMU_LIB/$leaf"
        queue+=("$QEMU_LIB/$leaf")
      fi
      /usr/bin/install_name_tool -change "$dep" "@executable_path/../lib/$leaf" "$bin" 2>/dev/null || true
    done <<< "$deps"
  done
  for lib in "$QEMU_LIB"/*.dylib; do
    [ -f "$lib" ] || continue
    /usr/bin/install_name_tool -id "@executable_path/../lib/$(/usr/bin/basename "$lib")" "$lib" 2>/dev/null || true
  done
  echo "==> 已内置 QEMU、EFI 基底与 $(find "$QEMU_LIB" -maxdepth 1 -name '*.dylib' | wc -l | tr -d ' ') 个动态库"
fi

/usr/bin/plutil -lint "$APP/Contents/Info.plist"

# AppleDouble sidecars (._*) are produced when copying the embedded EFI base
# from HFS+/FAT. They are not real app resources; if they are sealed into the
# signature, writing the bundle into an HFS+ DMG changes them into resource
# forks and Finder reports "app is damaged". Remove them BEFORE signing.
/usr/bin/find "$APP" -type f -name '._*' -delete
/usr/bin/xattr -dr com.apple.quarantine "$APP" 2>/dev/null || true

if command -v /usr/bin/codesign >/dev/null 2>&1; then
  /usr/bin/codesign --force --deep --sign - "$APP"
  /usr/bin/codesign --verify --deep --strict "$APP"
fi

echo "==> 完成：$APP"
/usr/bin/du -sh "$APP"
