#!/bin/zsh
set -euo pipefail
umask 077
cd "${0:A:h}"
out=$(mktemp -d)
trap 'rm -rf -- "$out"' EXIT
cargo fmt --check
cargo clippy --locked --all-targets -- -D warnings
KEEPSAKE_TEST_FIXTURE="$out/plan.json" cargo test --locked
swiftc -typecheck -swift-version 6 Native/{App,Library,Design}.swift
swiftc -swift-version 6 -parse-as-library -typecheck Native/Analyze.swift
swiftc -swift-version 6 Native/{Library,Design}.swift Tests/Geometry.swift -o "$out/check"
"$out/check" "$out" "$out/plan.json"
