#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
tmp=$(mktemp -d -t OneFetch-build)
trap 'if command -v trash >/dev/null; then trash "$tmp"; else rm -rf "$tmp"; fi' EXIT
name=零一一键下载
app="$tmp/image/$name.app"
target="$HOME/Applications/$name.app"
case "${1:-}" in
    --install)
        if [[ -e "$target" || -L "$target" ]]; then
            [[ ! -L "$target" && $(plutil -extract CFBundleIdentifier raw "$target/Contents/Info.plist") == local.01player.Downloader ]] ||
                { echo "目标路径已被占用"; exit 1; }
        fi
        if pgrep -x OneFetch >/dev/null; then echo "请先退出旧版，再安装"; exit 1; fi ;;
    "") ;;
    *) echo '可选参数为 --install'; exit 2 ;;
esac
mkdir -p "$app/Contents/"{Resources,MacOS} "$tmp/Icon.iconset" "$tmp/art" dist
swiftc -swift-version 6 -default-isolation MainActor -enable-upcoming-feature NonisolatedNonsendingByDefault \
    -target arm64-apple-macos14.0 -parse-as-library -O -whole-module-optimization \
    -file-prefix-map "$PWD"=. Sources/OneFetch/*.swift -o "$app/Contents/MacOS/OneFetch"
cp 资源/Info.plist "$app/Contents/Info.plist"
swift 资源/图标.swift "$tmp/Icon.iconset" "$tmp/art"
cp "$tmp/art/Mark.png" "$app/Contents/Resources/"
iconutil -c icns "$tmp/Icon.iconset" -o "$app/Contents/Resources/Icon.icns"
codesign -s - --timestamp=none --force "$app"
codesign --verify --deep --strict "$app"
ln -s /Applications "$tmp/image/Applications"
installer="dist/01-Download-macOS-arm64.dmg"
hdiutil create -quiet -fs HFS+ -volname "$name" -srcfolder "$tmp/image" -format UDZO "$tmp/installer.dmg"
hdiutil verify -quiet "$tmp/installer.dmg"
mv "$tmp/installer.dmg" "$installer"
echo "$PWD/$installer"
if [[ ${1:-} == --install ]]; then
    mkdir -p "$HOME/Applications"
    if [[ -e "$target" ]]; then mv "$target" "$tmp/previous.app"; fi
    if ! mv "$app" "$target"; then
        if [[ -e "$tmp/previous.app" ]]; then mv "$tmp/previous.app" "$target"; fi
        exit 1
    fi
    echo "$target"
fi
