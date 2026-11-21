#!/usr/bin/env bash
# Runs the same steps as .github/workflows/ci.yml, which calls this script, so
# a change can be checked on this Mac before it is pushed.
#
# Usage: scripts/ci-local.sh            # every step, in CI's order
#        scripts/ci-local.sh build|test|coverage|app
set -euo pipefail
cd "$(dirname "$0")/.."

# A build folder of its own, so an editor or language server building into
# .build at the same time can't replace the test bundles mid-run.
export LATCHKEE_SCRATCH_PATH=.build/ci
scratch=(--scratch-path "$LATCHKEE_SCRATCH_PATH")

step_build() {
  echo "== Build (warnings fail)"
  # A clean build, so the warning check sees every file, not just changed ones.
  rm -rf "$LATCHKEE_SCRATCH_PATH"
  swift build "${scratch[@]}" --build-tests --enable-code-coverage 2>&1 | tee build.log
  if grep -q "warning:" build.log; then
    grep "warning:" build.log
    exit 1
  fi
}

step_test() {
  echo "== Test"
  swift test "${scratch[@]}" --skip-build --enable-code-coverage
}

step_coverage() {
  echo "== Coverage"
  scripts/coverage.sh
}

step_app() {
  echo "== Build app (warnings fail)"
  xcodebuild -project Latchkee.xcodeproj -scheme Latchkee -configuration Debug \
    -derivedDataPath .build/xcode CODE_SIGNING_ALLOWED=NO build 2>&1 | tee app-build.log | tail -5
  if grep -E "^/.*(warning|error):" app-build.log; then exit 1; fi
}

case "${1:-all}" in
  build) step_build ;;
  test) step_test ;;
  coverage) step_coverage ;;
  app) step_app ;;
  all) step_build; step_test; step_coverage; step_app; echo "== All CI steps passed" ;;
  *) echo "usage: $0 [build|test|coverage|app]" >&2; exit 2 ;;
esac
