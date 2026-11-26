#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build/multi-source
sources=()
for source in Sources/ClaudeWatcher/*.swift; do
  [[ "$source" == */main.swift ]] || sources+=("$source")
done
xcrun swiftc -swift-version 5 -module-cache-path "${CLANG_MODULE_CACHE_PATH:-$PWD/.build/ModuleCache}" "${sources[@]}" Tests/MultiSourceCheck.swift -o .build/multi-source/check
.build/multi-source/check
