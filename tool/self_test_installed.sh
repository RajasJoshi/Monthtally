#!/usr/bin/env bash
# Runs an installed Monthtally (from the .deb or the Arch package) in its
# self-test mode and checks the report. It writes only into a new temporary
# folder and never uploads.
#
#   tool/self_test_installed.sh [program]    # default: monthtally on PATH
#
# Needs a display; in CI it runs under xvfb-run.
set -euo pipefail
bin=${1:-monthtally}
out=$(mktemp -d)
code=0
echo "Running $bin"
MONTHTALLY_SELF_TEST="$out" timeout 180 "$bin" || code=$?
if [ -f "$out/self-test.json" ]; then cat "$out/self-test.json"; else echo "No self-test report"; fi
if [ "$code" -ne 0 ] || ! grep -q '"ok": true' "$out/self-test.json" 2>/dev/null; then
  echo "Self-test failed (exit code $code)" >&2
  exit 1
fi
echo "Self-test passed"
