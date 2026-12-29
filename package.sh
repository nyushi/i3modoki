#!/bin/sh
set -eu
cd "$(dirname "$0")"
name=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleName' packaging/Info.plist)
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' packaging/Info.plist)
out=${I3MODOKI_OUT:-${MINI_WM_OUT:-local-app}}
mkdir -p .local/tmp "$out" logs
identity=${I3MODOKI_SIGN_IDENTITY:-${MINI_WM_SIGN_IDENTITY:-}}
if [ -z "$identity" ]; then
    identity=$(security find-identity -v -p codesigning | awk '/"Apple Development:/ { count++; id=$2 } END { if(count==1) print id }')
fi
if [ -z "$identity" ]; then
    echo "Set I3MODOKI_SIGN_IDENTITY to a code signing identity." >&2
    exit 1
fi
stage=$(mktemp -d "$PWD/.local/package.XXXXXX")
app="$stage/$name.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
(
    export HOME="$PWD/.local" CFFIXED_USER_HOME="$PWD/.local" TMPDIR="$PWD/.local/tmp" CLANG_MODULE_CACHE_PATH="$PWD/.local/modules" SWIFTPM_MODULECACHE_OVERRIDE="$PWD/.local/modules"
    swift build -c release --disable-sandbox --cache-path "$HOME/cache" --config-path "$HOME/config" --security-path "$HOME/security"
    swift packaging/Icon.swift "$app/Contents/Resources/i3modoki.icns"
)
cp packaging/Info.plist "$app/Contents/Info.plist"
cp .build/release/i3modoki "$app/Contents/MacOS/$name"
strip -S "$app/Contents/MacOS/$name"
plutil -lint "$app/Contents/Info.plist"
for field in CFBundleName CFBundleDisplayName CFBundleExecutable; do
    test "$(plutil -extract "$field" raw "$app/Contents/Info.plist")" = i3modoki
done
test "$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")" = local.i3modoki.desktop
codesign --force --sign "$identity" --timestamp=none "$app"
codesign --verify --strict --verbose=2 "$app"
if [ -e "$out/$name.app" ]; then
    mv "$out/$name.app" "$stage/previous.app"
fi
if ! mv "$app" "$out/$name.app"; then
    if [ -d "$stage/previous.app" ]; then mv "$stage/previous.app" "$out/$name.app"; fi
    exit 1
fi
cp packaging/START.md "$out/"
if [ ! -f "$out/i3modoki.json" ]; then
    if [ -f "$out/mini-wm.json" ]; then
        cp "$out/mini-wm.json" "$out/i3modoki.json"
    else
        cp packaging/i3modoki.json "$out/"
    fi
fi
(cd "$out" && /usr/bin/zip -qr "../$name-$version-macOS-arm64.zip" "$name.app" i3modoki.json START.md)
