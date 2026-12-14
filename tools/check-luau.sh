#!/usr/bin/env bash
# Syntax-check every Luau file, then run the pure suites.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"

if ! command -v luau >/dev/null 2>&1; then
    echo "check-luau: the standalone luau CLI is not on PATH" >&2
    echo "            https://github.com/luau-lang/luau/releases" >&2
    exit 2
fi

if command -v luau-compile >/dev/null 2>&1; then
    files=()
    while IFS= read -r -d '' file; do
        files+=("$file")
    done < <(find packages tests -name '*.luau' -print0)
    for file in "${files[@]}"; do
        luau-compile "$file" >/dev/null
    done
    echo "syntax: ${#files[@]} files"
else
    echo "syntax: luau-compile not found, skipped"
fi

(cd tests/luau && luau run_all.luau)
