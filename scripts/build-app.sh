#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release
APP=build/LyricsBar.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$(swift build -c release --show-bin-path)/LyricsBar" "$APP/Contents/MacOS/LyricsBar"
cp Resources/Info.plist "$APP/Contents/Info.plist"
# 图标由 scripts/make-icon.swift 生成（改图标后重新运行它）
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
codesign --force --sign - "$APP"
# 发布用的安装包：文件名固定为 LyricsBar.zip，install.sh 从 Release 的 latest 地址下载它
# --norsrc：不打包 macOS 的扩展属性和 ._ 文件
rm -f build/LyricsBar.zip
ditto -c -k --norsrc --keepParent "$APP" build/LyricsBar.zip
echo "Built $APP and build/LyricsBar.zip"
