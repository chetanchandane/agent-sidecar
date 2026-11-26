#!/bin/bash
# Runs the actual panel and store without starting hooks, notifications, or focus monitoring.
# Requires a logged-in macOS desktop, but no XCTest or full Xcode installation.
set -euo pipefail
cd "$(dirname "$0")/.."

mkdir -p .build/panel-sizing
sources=()
for source in Sources/ClaudeWatcher/*.swift; do
  [[ "$source" == */main.swift ]] || sources+=("$source")
done

xcrun swiftc -swift-version 5 \
  -target "$(uname -m)-apple-macosx13.0" \
  -module-cache-path "${CLANG_MODULE_CACHE_PATH:-$PWD/.build/panel-sizing/ModuleCache}" \
  "${sources[@]}" Tests/PanelSizingCheck.swift \
  -o .build/panel-sizing/check
.build/panel-sizing/check
