#!/bin/bash
# Standalone regression tests for ResourceValidator / ICNSConverter.
# Compiles only the required sources; no app bundle, EFI mount or GUI needed.
set -euo pipefail

export DEVELOPER_DIR=/Library/Developer/CommandLineTools
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"
BUILD="$ROOT/.build/tests"

mkdir -p "$BUILD"
srcs=(
  "$ROOT/Sources/Core.swift"
  "$ROOT/Sources/ICNSConvert.swift"
  "$ROOT/Sources/ResourceValidator.swift"
  "$HERE/main.swift"
)

/usr/bin/swiftc -O "${srcs[@]}" -o "$BUILD/validator_tests"
"$BUILD/validator_tests"
