#!/bin/bash
# Integration checks for the 2026-11-24 P1 fixes. No GUI / EFI / network.
set -euo pipefail

export DEVELOPER_DIR=/Library/Developer/CommandLineTools
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"
BUILD="$ROOT/.build/tests"

mkdir -p "$BUILD"
srcs=()
for f in "$ROOT"/Sources/*.swift; do
  [ "$(basename "$f")" = "main.swift" ] && continue
  srcs+=("$f")
done
srcs+=("$HERE/integration/main.swift")

/usr/bin/swiftc -O "${srcs[@]}" -o "$BUILD/p1_integration_tests"
OCTHEME_PRESETS="$ROOT/Presets" "$BUILD/p1_integration_tests"
