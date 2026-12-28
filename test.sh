#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p .build/ModuleCache
flags=(-swift-version 5 -target "$(uname -m)-apple-macos14.0" -module-cache-path "$PWD/.build/ModuleCache" -warnings-as-errors)
swiftc "${flags[@]}" -typecheck Sources/*.swift
files=()
for f in Sources/*.swift; do
    if [[ "$f" != Sources/main.swift ]]; then files+=("$f"); fi
done
swiftc "${flags[@]}" "${files[@]}" Tests/main.swift -o .build/tests
swiftc "${flags[@]}" Sources/Click.swift Sources/Cycle.swift Sources/Windows.swift Tests/Dock/main.swift -o .build/dock-tests
.build/dock-tests
.build/tests "$@"
