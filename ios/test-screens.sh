#!/bin/sh
# Walks through the app in the iPhone Duo simulator with made-up data and keeps pictures in ios/build/screens.
cd "$(dirname "$0")/.." || exit 1
COOKBOOK_FIXTURE_MEALS=1 node tests/fixtures/preview-backend.mjs & server=$!
trap 'kill $server' EXIT # ends the made-up server
sleep 3
node tests/fixtures/seed-log.mjs || exit 1
name=${COOKBOOK_PICTURES:-screens}
rm -rf "ios/build/$name" "ios/build/$name.xcresult"
cd ios/CookBook && xcodegen generate --quiet && xcodebuild test -project CookBook.xcodeproj -scheme "CookBook Screens" \
  -destination "${COOKBOOK_SIMULATOR:-platform=iOS Simulator,name=iPhone Duo,OS=latest}" -derivedDataPath ../build/cookbook ${COOKBOOK_ONLY:+-only-testing:CookBookUITests/ScreenTests/$COOKBOOK_ONLY} -resultBundlePath ../build/$name.xcresult
result=$?
xcrun xcresulttool export attachments --path ../build/$name.xcresult --output-path ../build/$name
exit $result
