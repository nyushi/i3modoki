#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
export HOME="$PWD/.local" CFFIXED_USER_HOME="$PWD/.local" TMPDIR="$PWD/.local/tmp" CLANG_MODULE_CACHE_PATH="$PWD/.local/modules"
mkdir -p "$TMPDIR"
swiftc -O -whole-module-optimization "${1:-Sources/Core}"/*.swift scripts/benchmark/main.swift -o .local/benchmark
.local/benchmark
