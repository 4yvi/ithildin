#!/usr/bin/env bash
# Rewrites Tests/Fixtures and FlagData.swift from the mock-up.   Usage: Tools/golden/export.sh path/to/mockup.html
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
JSC=/System/Library/Frameworks/JavaScriptCore.framework/Versions/Current/Helpers/jsc
MOCKUP="${1:?path to the mock-up html}"

"$JSC" "$ROOT/Tools/golden/export.js" -- "$MOCKUP" "$ROOT/Tests/Fixtures" "$ROOT/Sources/PixelCore/FlagData.swift"
