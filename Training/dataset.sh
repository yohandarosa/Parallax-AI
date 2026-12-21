#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
mkdir -p .build/gemma
xcrun swiftc -O -module-cache-path .build/modules \
    App/Catalog/{Planets,Stars,Simbad,StellarProfile,Guide}.swift \
    App/AI/GuideFeatures.swift \
    Training/Dataset.swift -o .build/gemma/dataset
.build/gemma/dataset
