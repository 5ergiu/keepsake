#!/bin/zsh
set -euo pipefail
umask 077
cd "${0:A:h}"

# Exercise the Rust → Swift contract without access to a Photos library.
out=$(mktemp -d "${TMPDIR:-/tmp}/keepsake-test.XXXXXXXX")
trap '[[ -d "$out" ]] && /bin/rm -r -- "$out"' EXIT
cargo fmt --check
cargo clippy --locked --all-targets -- -D warnings
KEEPSAKE_TEST_FIXTURE="$out/plan.json" cargo test --locked
test -s "$out/plan.json"

swiftc -swift-version 6 -typecheck macOS/{App,Core}/*.swift
swiftc -swift-version 6 -parse-as-library macOS/Analysis/*.swift -o "$out/Analyze"
swiftc -swift-version 6 macOS/Core/*.swift Tests/Geometry.swift -o "$out/check"
"$out/check" "$out" "$out/plan.json"
swiftc -swift-version 6 macOS/Core/*.swift Tests/WorkflowTests.swift -o "$out/workflow"
"$out/workflow" "$out" "$out/plan.json.stories"
mkdir "$out/cache"
(
  cd "$out"
  printf '%s\n' '{"path":"Arrival.jpg","id":"00000000-0000-4000-8000-000000000001","version":"fixture"}' | ./Analyze cache
  test -s cache/00000000-0000-4000-8000-000000000001.json
  if ./Analyze </dev/null 2>/dev/null; then
    print -ru2 "Expected missing cache directory to be rejected"
    exit 1
  fi
)
