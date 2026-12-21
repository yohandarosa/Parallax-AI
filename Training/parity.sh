#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
mkdir -p .build/gemma
xcrun swiftc -Xcc -DACCELERATE_NEW_LAPACK -O -module-cache-path .build/modules App/AI/GuideModel.swift Training/Parity.swift -o .build/gemma/parity
.build/gemma/parity "$@"
