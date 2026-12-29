#!/bin/sh
# Two simulators beside one server: node packages/sync/test/with-host.mjs sh packages/sync/test/pair.sh <file.xctestrun> <iPad id> <iPhone id> <folder for results>
run() { xcodebuild test-without-building -xctestrun "$1" -destination "id=$2" -parallel-testing-enabled NO -only-testing:FolioUITests/PairTests -resultBundlePath "$3.xcresult" > "$3.log" 2>&1; }
export TEST_RUNNER_FOLIO_PAIR=1
run "$1" "$2" "$4/pair-ipad" & a=$!
run "$1" "$3" "$4/pair-iphone" & b=$!
wait $a; x=$?
wait $b; y=$?
grep -hE "error:|Test Case.*(passed|failed)" "$4/pair-ipad.log" "$4/pair-iphone.log"
exit $((x + y))
