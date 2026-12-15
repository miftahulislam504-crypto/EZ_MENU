#!/usr/bin/env bash
# Runs the pure-Dart unit tests with the stand-in flutter_test (see README.md).
# Usage: tools/dart-verify/run_tests.sh [test files or folders...]   (default: test/)
set -u
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../.." && pwd)"
export PATH="${DART_BIN:-/home/claude/dart/bin}:$PATH"
work="$(mktemp -d)"
cat > "$work/package_config.json" <<JSON
{"configVersion": 2, "packages": [
  {"name": "ez_menu", "rootUri": "file://$root", "packageUri": "lib/", "languageVersion": "3.9"},
  {"name": "flutter_test", "rootUri": "file://$here/flutter_test_shim", "packageUri": "lib/", "languageVersion": "3.0"}
]}
JSON
targets=("$@")
[ ${#targets[@]} -eq 0 ] && targets=("$root/test")
files=$(for t in "${targets[@]}"; do find "$t" -name '*_test.dart' 2>/dev/null; [ -f "$t" ] && echo "$t"; done | sort -u)
pass=0; fail=0; skip=0; tests=0
for f in $files; do
  out=$(dart --packages="$work/package_config.json" "$f" 2>&1); code=$?
  if echo "$out" | grep -q "RESULT passed="; then
    n=$(echo "$out" | sed -n 's/.*RESULT passed=\([0-9]*\).*/\1/p'); tests=$((tests + n))
    if [ $code -eq 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "== FAIL $f"; echo "$out" | grep -v "^RESULT" | head -25; fi
  elif echo "$out" | grep -qE "package:flutter/|dart:ui|Not found: 'dart:ui'|package:flutter_riverpod|package:go_router|package:supabase"; then
    skip=$((skip + 1)); echo "-- skipped (needs Flutter or a package): ${f#$root/}"
  else
    fail=$((fail + 1)); echo "== ERROR $f"; echo "$out" | head -15
  fi
done
echo "files passed=$pass failed=$fail skipped=$skip  tests passed=$tests"
rm -rf "$work"
[ $fail -eq 0 ]
