#!/bin/sh
set -eu
cd "$(dirname "$0")"
name=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleName' packaging/Info.plist)
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' packaging/Info.plist)
out=${I3MODOKI_OUT:-${MINI_WM_OUT:-local-app}}
archive="$(dirname "$out")/$name-$version-macOS-arm64.zip"
release=false
case "${1:-}" in
    --release) release=true ;;
    '') ;;
    *) echo "Usage: sh package.sh [--release]" >&2; exit 1 ;;
esac
if [ "$#" -gt 1 ]; then
    echo "Usage: sh package.sh [--release]" >&2
    exit 1
fi
identity=${I3MODOKI_SIGN_IDENTITY:-${MINI_WM_SIGN_IDENTITY:-}}
identity_file=.local/signing-identity
if [ "$release" = true ]; then
    # Pin the exact owner's certificate. Do not choose a different certificate
    # or allow ad-hoc signing for distribution, even via an environment override.
    if [ ! -f "$identity_file" ]; then
        echo "Release requires the owner's signing certificate fingerprint in .local/signing-identity." >&2
        exit 1
    fi
    pinned=$(tr '[:lower:]' '[:upper:]' < "$identity_file")
    case "$pinned" in
        *[!0-9A-F]*|'') echo "Invalid release signing fingerprint." >&2; exit 1 ;;
    esac
    if [ "${#pinned}" -ne 40 ]; then
        echo "Invalid release signing fingerprint." >&2
        exit 1
    fi
    if [ -n "$identity" ] && [ "$(printf '%s' "$identity" | tr '[:lower:]' '[:upper:]')" != "$pinned" ]; then
        echo "Release signing override does not match the owner's pinned identity." >&2
        exit 1
    fi
    if ! identities=$(/usr/bin/security find-identity -v -p codesigning); then
        echo "Could not check release signing identities." >&2
        exit 1
    fi
    if ! printf '%s\n' "$identities" | awk -v key="$pinned" '$2 == key && /"(Apple Development|Developer ID Application):/ { n++ } END { exit(n != 1) }'; then
        echo "The owner's pinned release signing identity is missing or invalid." >&2
        exit 1
    fi
    unset identities
    identity=$pinned
    if [ -e "$archive" ] || [ -L "$archive" ] || [ -L "$out" ] || { [ -d "$out" ] && [ -n "$(ls -A "$out")" ]; }; then
        echo "Release requires a new, empty output directory and archive path." >&2
        exit 1
    fi
elif [ -z "$identity" ] && [ -f "$identity_file" ]; then
    identity=$(cat "$identity_file")
fi
if [ -z "$identity" ]; then
    identity=$(security find-identity -v -p codesigning | awk '/"Apple Development:/ { count++; id=$2 } END { if(count==1) print id }')
fi
if [ -z "$identity" ]; then
    echo "Set I3MODOKI_SIGN_IDENTITY to a code signing identity." >&2
    exit 1
fi
mkdir -p .local/tmp "$out" logs
verify_release_signature() {
    /usr/bin/codesign --verify --deep --strict -R="certificate leaf = H\"$identity\"" "$1" >/dev/null 2>&1
}
stage=$(mktemp -d "$PWD/.local/package.XXXXXX")
app="$stage/$name.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
(
    export HOME="$PWD/.local" CFFIXED_USER_HOME="$PWD/.local" TMPDIR="$PWD/.local/tmp" CLANG_MODULE_CACHE_PATH="$PWD/.local/modules" SWIFTPM_MODULECACHE_OVERRIDE="$PWD/.local/modules"
    swift build -c release --disable-sandbox --cache-path "$HOME/cache" --config-path "$HOME/config" --security-path "$HOME/security"
    cp packaging/i3modoki.icns "$app/Contents/Resources/i3modoki.icns"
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
if [ "$release" = true ] && ! verify_release_signature "$app"; then
    echo "Built application did not verify against the pinned release signing identity." >&2
    exit 1
fi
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
if [ "$release" = true ]; then
    mkdir "$stage/check"
    if ! /usr/bin/unzip -q "$archive" -d "$stage/check" || ! verify_release_signature "$stage/check/$name.app"; then
        rm -f "$archive"
        echo "Release ZIP failed signature verification; archive removed." >&2
        exit 1
    fi
    echo "Release app and extracted archive verified with the pinned signing identity."
fi
