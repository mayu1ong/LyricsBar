#!/bin/bash
# The Command Line Tools toolchain intermittently fails to load the swift-testing macro plugin
# ("plugin for module 'TestingMacros' not found"). Retry only that failure, from a clean build.
cd "$(dirname "$0")/.."
log=$(mktemp)
for attempt in 1 2 3 4; do
  swift test "$@" >"$log" 2>&1 && { grep -E "✘|run with" "$log" | tail -20; rm -f "$log"; exit 0; }
  if grep -q "plugin for module 'TestingMacros' not found" "$log" && \
     ! sed 's/\x1b\[[0-9;]*m//g' "$log" | grep -E "error:" | grep -vqE "TestingMacros|fatalError|Build failed|nonzero exit code|^ *[0-9]+ \|"; then
    echo "(macro plugin glitch, retry $attempt)" >&2; rm -rf .build; continue
  fi
  sed 's/\x1b\[[0-9;]*m//g' "$log" | grep -E "error:|✘|run with" | head -30; rm -f "$log"; exit 1
done
echo "gave up after repeated macro plugin failures" >&2; exit 1
