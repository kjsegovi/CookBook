#!/bin/sh
# Generates the project and runs the app's tests in the iPhone Duo simulator.
cd "$(dirname "$0")/CookBook" && xcodegen generate --quiet && xcodebuild test -project CookBook.xcodeproj -scheme "CookBook Local" \
  -destination "${COOKBOOK_SIMULATOR:-platform=iOS Simulator,name=iPhone Duo,OS=latest}" -derivedDataPath ../build/cookbook
