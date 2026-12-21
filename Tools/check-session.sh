#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
mkdir -p .build
xcrun swiftc -Xcc -DACCELERATE_NEW_LAPACK -O -module-cache-path .build/modules \
    App/UI/Display.swift \
    App/AI/{SessionGuide,GuideFeatures,GuideModel}.swift \
    App/Catalog/{Planets,Stars,Simbad,Guide,StellarProfile}.swift \
    Tests/CheckSession.swift -o .build/check-session
.build/check-session
