#!/bin/sh
set -eu
cd "$(dirname "$0")"
export HOME="$PWD/.local" CFFIXED_USER_HOME="$PWD/.local" TMPDIR="$PWD/.local/tmp" CLANG_MODULE_CACHE_PATH="$PWD/.local/modules" SWIFTPM_MODULECACHE_OVERRIDE="$PWD/.local/modules"
mkdir -p "$TMPDIR"
swift "$1" --disable-sandbox --cache-path "$HOME/cache" --config-path "$HOME/config" --security-path "$HOME/security"
# Notify only an explicitly started lab after a successful build.
if [ "$1" = build ] && [ -d .lab/lock ] && [ ! -e .lab/stop ]; then
    touch .lab/rebuilt
fi
