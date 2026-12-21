#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
xcrun swiftc -D GUIDE_BENCH -target arm64-apple-macos26.0 -Xcc -DACCELERATE_NEW_LAPACK -O -module-cache-path .build/modules \
    App/Catalog/{Planets,Stars,Simbad,Guide,StellarProfile}.swift \
    App/AI/{GuideFeatures,GuideModel,Intelligence}.swift \
    Training/Compare.swift -o .build/gemma/compare
.build/gemma/compare
