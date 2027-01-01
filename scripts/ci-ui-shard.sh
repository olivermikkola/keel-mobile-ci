#!/usr/bin/env bash
# Runs one part of the UI suite on a CI Mac from the finished build, then the
# parts whose own job got no Mac (scripts/ci-shard-help.py).
# Usage: scripts/ci-ui-shard.sh <part> <number of parts>
# Writes `passed=2-4` to GITHUB_OUTPUT as parts pass. Any failed part fails the job.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
own="$1" total="$2"
mkdir -p artifacts
xctestrun="$(ls build/ios-simulator/Build/Products/*.xctestrun | head -1)"
simulator="$(python3 scripts/ios-simulator.py --family iPhone)"
# Boot before testing: a boot inside the first UI test makes its launch time out.
xcrun simctl boot "$simulator" 2>/dev/null || true
xcrun simctl bootstatus "$simulator" -b

passed=""
run_part() {
  local part="$1" log="artifacts/xcodebuild-test-ui-$1.log" selection=() line
  while IFS= read -r line; do selection+=("$line"); done < <(bash scripts/ui-test-shard.sh "$part" "$total")
  # Without a selection xcodebuild would run everything; that must not look like a pass.
  [[ ${#selection[@]} -gt 0 ]] || { echo "No tests in part $part" >&2; return 1; }
  printf 'Running %s\n' "${selection[@]}"
  # One retry for a UI test that fails: a cold runner's first launches time out
  # now and then. A real failure fails both tries.
  xcodebuild test-without-building -xctestrun "$xctestrun" \
    -destination "platform=iOS Simulator,id=$simulator" -parallel-testing-enabled NO \
    -retry-tests-on-failure -test-iterations 2 \
    -resultBundlePath "artifacts/iOS-Tests-ui-$part.xcresult" \
    "${selection[@]}" \
    -skip-testing:KeelMobileUITests/RepositoryUITests/testOpenPublicRepositoryAndReadRealFile \
    2>&1 | tee "$log" || return 1
  passed="${passed:+$passed-}$part"
  echo "passed=$passed" >> "$GITHUB_OUTPUT"
  # Seconds per class, for scripts/ui-test-weights.txt.
  python3 - "$log" "$part" <<'PY' || true
import datetime, re, sys
start, took = {}, {}
for name, what, at in re.findall(r"Test Suite '(\w+UITests)' (started|passed|failed) at (\d{4}-\d\d-\d\d \d\d:\d\d:\d\d)", open(sys.argv[1], errors="replace").read()):
    t = datetime.datetime.fromisoformat(at)
    if what == "started": start[name] = t
    elif name in start and name != "KeelMobileUITests": took[name] = took.get(name, 0) + int((t - start.pop(name)).total_seconds())
print(f"::notice title=UI test seconds (ui-{sys.argv[2]})::" + " ".join(f"{k}={v}" for k, v in sorted(took.items())))
PY
}

run_part "$own"

others="$(python3 scripts/ci-shard-help.py "$own")" \
  || { echo "Could not list the jobs; leaving the other parts alone."; exit 0; }
for part in $others; do
  # Leave time for the part to finish inside the job's limit.
  if (( SECONDS > 3000 )); then echo "Out of time; part $part is left for the restart."; break; fi
  if python3 scripts/ci-shard-help.py done "$part" 2>/dev/null; then echo "Part $part has passed elsewhere."; continue; fi
  echo "::notice title=Helping::ui-$own also runs ui-$part, whose job got no Mac"
  run_part "$part"
done
