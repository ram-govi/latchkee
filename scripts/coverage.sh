#!/usr/bin/env bash
# Line-coverage gate for LatchkeeCore and LatchkeeSecurity (design item 56).
#
# Run after `swift test --enable-code-coverage`. SwiftPM's own JSON
# (`swift test --show-codecov-path`) is exported against one test bundle only,
# so this exports the merged profile against every test bundle with llvm-cov.
#
# Usage: scripts/coverage.sh            # check the gates
#        scripts/coverage.sh --report   # print coverage, never fail
set -euo pipefail

# Gates: each module's coverage measured in the Phase 4 step 1 pull request,
# capped at 85% (the design's target).
# (bash 3.2 on macOS has no associative arrays.)
gate_for() {
  case "$1" in
    LatchkeeCore) echo 85 ;;
    LatchkeeSecurity) echo 81 ;;
  esac
}

cd "$(dirname "$0")/.."
# Derive the build folder from the codecov path: `swift build --show-bin-path`
# would rebuild the tests without coverage.
# scripts/ci-local.sh builds into its own folder and passes it here.
scratch=()
[[ -n "${LATCHKEE_SCRATCH_PATH:-}" ]] && scratch=(--scratch-path "$LATCHKEE_SCRATCH_PATH")
codecov_dir=$(dirname "$(swift test ${scratch[@]+"${scratch[@]}"} --show-codecov-path)")
bin_path=$(dirname "$codecov_dir")
profdata="$codecov_dir/default.profdata"
[[ -f "$profdata" ]] || { echo "No coverage data at $profdata; run swift test --enable-code-coverage first." >&2; exit 1; }

# Each bundle's main executable only: older SwiftPM builds one
# LatchkeePackageTests bundle with a .dSYM inside Contents/MacOS, newer
# SwiftPM one bundle per test target.
objects=()
while IFS= read -r bundle; do
  binary="$bundle/Contents/MacOS/$(basename "$bundle" .xctest)"
  [[ -f "$binary" ]] && objects+=("$binary")
done < <(find "$bin_path" -maxdepth 1 -name '*.xctest' -type d | sort)
(( ${#objects[@]} > 0 )) || { echo "No test bundles under $bin_path." >&2; exit 1; }

args=("${objects[0]}")
for object in "${objects[@]:1}"; do args+=(-object "$object"); done
json=$(xcrun llvm-cov export -summary-only -instr-profile "$profdata" "${args[@]}")

status=0
for module in LatchkeeCore LatchkeeSecurity; do
  read -r covered count < <(jq -r --arg dir "/Sources/$module/" '
    [.data[0].files[] | select(.filename | contains($dir)) | .summary.lines]
    | "\(map(.covered) | add // 0) \(map(.count) | add // 0)"' <<<"$json")
  if (( count == 0 )); then
    echo "$module: no lines found in coverage data" >&2
    status=1
    continue
  fi
  percent=$(awk -v c="$covered" -v n="$count" 'BEGIN { printf "%.2f", 100 * c / n }')
  gate=$(gate_for "$module")
  echo "$module: $percent% of $count lines (gate $gate%)"
  if [[ "${1:-}" != --report ]] && awk -v p="$percent" -v g="$gate" 'BEGIN { exit !(p < g) }'; then
    echo "::error::$module line coverage $percent% is below the gate of $gate%."
    status=1
  fi
done
[[ "${1:-}" == --report ]] && exit 0
exit $status
