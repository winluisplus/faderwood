#!/bin/bash
# Runs every test class in parallel. Classes are named one by one because `swift test` crashes inside
# XCTest's class listing on some macOS 13 / Xcode 15.2 machines, even for an empty package.
# Usage: scripts/test.sh [ClassName[/testName] ...]
cd "$(dirname "$0")/.." || exit 1
swift build --build-tests 2>&1 | grep -E 'error|warning: [^u'"'"']' | sort -u
[ "${PIPESTATUS[0]}" -eq 0 ] || exit 1
bundle=.build/debug/FaderwoodPackageTests.xctest
names=("$@"); [ $# -gt 0 ] || names=($(grep -hoE 'class [A-Za-z]+: XCTestCase' Tests/FaderwoodTests/*.swift | awk '{print $2}' | tr -d ':'))
# The window tests wait on a real run loop, so each one runs on its own.
[ $# -gt 0 ] || names=(${names[@]/AppTests/} $(sed -n '/class AppTests/,/^}/p' Tests/FaderwoodTests/AppTests.swift | grep -oE 'func test[A-Za-z]+' | sed 's|func |AppTests/|'))
logs=$(mktemp -d); pids=()
for n in "${names[@]}"; do xcrun xctest -XCTest "FaderwoodTests.$n" "$bundle" > "$logs/${n//\//.}" 2>&1 & pids+=($!); done
failed=0
for i in "${!pids[@]}"; do
  wait "${pids[$i]}" || { failed=1; echo "FAILED ${names[$i]}"; }
  f="$logs/${names[$i]//\//.}"; grep -E 'error:|LOAD|Fatal' "$f" | sed -E 's|^.*/Tests/FaderwoodTests/||' | cut -c1-240 | head -25
  grep -E 'Executed [0-9]+ test' "$f" | tail -1 | sed "s|^[[:space:]]*|${names[$i]}: |"
done
rm -rf "$logs"; exit $failed
