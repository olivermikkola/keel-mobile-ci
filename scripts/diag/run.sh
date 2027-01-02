#!/bin/bash
mkdir -p artifacts/diag
SIM="$(python3 scripts/ios-simulator.py --family iPhone)"
xcrun simctl boot "$SIM" 2>/dev/null; xcrun simctl bootstatus "$SIM" -b
for v in main fix; do
  cp scripts/diag/$v.swift.txt Sources/LocalViews.swift
  xcodebuild build-for-testing -project KeelMobile.xcodeproj -scheme KeelMobile -destination "platform=iOS Simulator,id=$SIM" \
    -derivedDataPath build/ios-simulator CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- > artifacts/diag/build-$v.log 2>&1 || { tail -40 artifacts/diag/build-$v.log; exit 1; }
  for t in testNormalText testLargeText; do
    # What the app is doing 35 and 60 seconds in; a healthy run is over or idle by then.
    ( for s in 35 25; do sleep $s; p=$(pgrep -f 'KeelMobile.app/KeelMobile$|KeelMobile.app/Keel' | head -1)
        [ -n "$p" ] && { ps -o %cpu=,etime= -p $p; sample $p 3 -mayDie -file artifacts/diag/sample-$v-$t-$s.txt; } > artifacts/diag/ps-$v-$t-$s.txt 2>&1; done ) & w=$!
    xcodebuild test-without-building -xctestrun "$(ls build/ios-simulator/Build/Products/*.xctestrun | head -1)" -destination "platform=iOS Simulator,id=$SIM" \
      -parallel-testing-enabled NO -only-testing:KeelMobileUITests/ScrollHangDiagUITests/$t > artifacts/diag/test-$v-$t.log 2>&1
    echo "RESULT $v $t exit $?" | tee -a artifacts/diag/results.txt
    grep -E "idle notification|passed \(|failed \(|error:" artifacts/diag/test-$v-$t.log | cut -c1-200
    wait $w
  done
done
