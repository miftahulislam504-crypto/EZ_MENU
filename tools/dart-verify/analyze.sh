#!/usr/bin/env bash
# Static check without the Flutter SDK.
#
# The Dart analyzer cannot resolve package:flutter here, so it reports thousands
# of "undefined" errors on code that is fine. This script keeps only the
# findings that are NOT in baseline_keys.txt (the same kind of noise taken from
# the Phase 2 code, which is known to build). What is left is syntax errors,
# typos, missing project symbols, wrong argument names on project classes,
# unused imports and variables, and Flutter names not used before. The last kind
# are listed for a human to check.
#
# Usage: tools/dart-verify/analyze.sh [--update-baseline] [paths...]   (default: lib test)
set -u
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../.." && pwd)"
export PATH="${DART_BIN:-/home/claude/dart/bin}:$PATH"
[ -f "${DART_BIN:-/home/claude/dart/bin}/../version" ] || printf '3.14.1' > "${DART_BIN:-/home/claude/dart/bin}/../version"
update=0
if [ "${1:-}" = "--update-baseline" ]; then update=1; shift; fi
paths=("$@"); [ ${#paths[@]} -eq 0 ] && paths=(lib test)
# A private copy of the sources (the analyzer follows symlinks to the real path and then loses the package
# configuration), so that several runs can happen at once.
tmp="$(mktemp -d)"
cp -r "$root/lib" "$tmp/lib"
[ -d "$root/test" ] && cp -r "$root/test" "$tmp/test"
mkdir -p "$tmp/.dart_tool"
cat > "$tmp/.dart_tool/package_config.json" <<JSON
{"configVersion": 2, "packages": [
  {"name": "ez_menu", "rootUri": "file://$tmp", "packageUri": "lib/", "languageVersion": "3.9"},
  {"name": "flutter_test", "rootUri": "file://$here/flutter_test_shim", "packageUri": "lib/", "languageVersion": "3.0"}
]}
JSON
raw="$(mktemp)"
(cd "$tmp" && dart analyze --format=machine "${paths[@]}" > "$raw" 2>&1)
rm -rf "$tmp"
if [ $update -eq 1 ]; then
  awk -F'|' 'NF>=8 {m=$8; for(i=9;i<=NF;i++) m=m"|"$i; print $3"|"m}' "$raw" | sort -u > "$here/baseline_keys.txt"
  echo "baseline updated: $(wc -l < "$here/baseline_keys.txt") keys"; rm -f "$raw"; exit 0
fi
awk -F'|' -v base="$here/baseline_keys.txt" -v root="$tmp/" '
  BEGIN { while ((getline l < base) > 0) seen[l] = 1 }
  NF>=8 { m=$8; for(i=9;i<=NF;i++) m=m"|"$i; key=$3"|"m
          if (!(key in seen)) { f=$4; sub(root,"",f); printf "%s:%s:%s  %s  %s\n", f, $5, $6, $3, m; n++ } }
  END { if (n == 0) print "analyze: nothing new"; else printf "analyze: %d finding(s) not in the baseline\n", n > "/dev/stderr" }
' "$raw" | sort
rm -f "$raw"
