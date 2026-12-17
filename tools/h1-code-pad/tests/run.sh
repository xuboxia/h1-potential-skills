#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp="$(mktemp -d "${TMPDIR:-/tmp}/h1-code-pad-test.XXXXXXXX")"
trap 'rm -rf "$tmp"' EXIT
src=assets/Sources
sources=()
for file in "$src"/*.swift; do
  [[ "$(basename "$file")" == main.swift ]] || sources+=("$file")
done
xcrun swiftc -swift-version 5 -target "$(uname -m)-apple-macos14.0" "${sources[@]}" tests/main.swift -o "$tmp/tests"
"$tmp/tests" "$tmp" "$@"
