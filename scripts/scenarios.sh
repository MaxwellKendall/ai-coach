#!/bin/zsh
# TKL-751: the Lifter Pro scenarios (Tests/CoreTests/LifterScenarioTests.swift), run on the simulator through the app's
# own store and Planner with the stub week designer: no network, no model, no API spend. Each passing or failing
# scenario's designer prompt (what the week's designer was told) is written to build/scenarios/<scenario>.txt.
# usage: scripts/scenarios.sh [test name, e.g. benchTooEasyAddsToBench]   (npm run scenarios [-- name])
#   SCENARIO_SIMULATOR=<name>: run on another simulator.
cd "${0:A:h}/.."
only="AICoachTests/LifterScenarioTests${1:+/$1()}"
out=build/scenarios
bundle=$out/scenarios.xcresult
log=$out/scenarios.log
rm -rf $out && mkdir -p $out
xcodegen generate >/dev/null
node scripts/xcode-run.mjs -scheme AICoach -destination "platform=iOS Simulator,name=${SCENARIO_SIMULATOR:-iPhone 17 Pro}" \
  -resultBundlePath $bundle "-only-testing:$only" test > $log 2>&1
code=$?
grep -aE "[✔✘] (Test|Suite)|recorded an issue|error:|\*\* .* \*\*" $log
mkdir -p $out/raw
xcrun xcresulttool export attachments --path $bundle --output-path $out/raw >/dev/null 2>&1 && \
  python3 -I scripts/scenario-attachments.py $out/raw $out
exit $code
