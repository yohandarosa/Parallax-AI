#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
mkdir -p .build
xcrun swiftc -module-cache-path .build/modules \
    Vendor/ZeroKit/Sources/ZeroKitIOS/IdleFrameRate.swift \
    App/Rendering/SystemTransition.swift \
    App/UI/Display.swift \
    App/AI/{SessionGuide,GuideFeatures}.swift \
    App/Catalog/{Planets,Stars,Simbad,Guide,StellarProfile}.swift \
    Tests/Check.swift -o .build/check
.build/check
