#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
tmp=$(mktemp -d -t OneFetch-tests)
trap 'if command -v trash >/dev/null; then trash "$tmp"; else rm -rf "$tmp"; fi' EXIT
args=(--package-path . --scratch-path "$tmp")
plugin="$(xcode-select -p)/usr/lib/swift/host/plugins/testing"
if [[ -f "$plugin/libTestingMacros.dylib" ]]; then
    args+=(-Xswiftc -plugin-path -Xswiftc "$plugin")
fi
case "${1:-}" in
    --live) export ONEFETCH_LIVE=1 ;;
    "") unset ONEFETCH_LIVE ;;
    *) echo "可用参数为 --live"; exit 2 ;;
esac
swift test "${args[@]}"
