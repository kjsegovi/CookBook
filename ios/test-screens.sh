#!/bin/sh
# Walks through the app in the iPhone Duo simulator with made-up data and keeps pictures in ios/build/screens.
cd "$(dirname "$0")/.." || exit 1
COOKBOOK_FIXTURE_MEALS=1 node tests/fixtures/preview-backend.mjs & server=$!
trap 'kill $server' EXIT # ends the made-up server
for try in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do sleep 2; curl -s -o /dev/null http://127.0.0.1:54321/ && break; done
node tests/fixtures/seed-log.mjs || exit 1
name=${COOKBOOK_PICTURES:-screens}
only="-skip-testing:CookBookUITests/ScreenTests/test5Dark -skip-testing:CookBookUITests/ScreenTests/test6Wide" # these need another simulator
[ -n "$COOKBOOK_ONLY" ] && only= && for test in $COOKBOOK_ONLY; do only="$only -only-testing:CookBookUITests/ScreenTests/$test"; done
[ "${COOKBOOK_TIMES:-1}" -gt 1 ] && only="$only -test-iterations $COOKBOOK_TIMES"
rm -rf "ios/build/$name" "ios/build/$name.xcresult"
cd ios/CookBook && xcodegen generate --quiet && xcodebuild test -project CookBook.xcodeproj -scheme "CookBook Screens" \
  -destination "${COOKBOOK_SIMULATOR:-platform=iOS Simulator,name=iPhone Duo,OS=latest}" -derivedDataPath ../build/cookbook $only -resultBundlePath ../build/$name.xcresult
result=$?
xcrun xcresulttool export attachments --path ../build/$name.xcresult --output-path ../build/$name
exit $result
