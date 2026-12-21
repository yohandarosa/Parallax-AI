#!/bin/bash
set -e
cd "$(dirname "$0")/.."
xcodebuild -project Parallax.xcodeproj -scheme Parallax -configuration Debug -destination 'generic/platform=iOS Simulator' -derivedDataPath "$PWD/.build" CODE_SIGNING_ALLOWED=NO ONLY_ACTIVE_ARCH=NO ARCHS=arm64 build
