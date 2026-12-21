#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
mkdir -p .build
xcrun swiftc -O -whole-module-optimization -module-cache-path .build/modules App/Catalog/Stars.swift \
    Benchmarks/Canvas.swift -o .build/canvas-benchmark
.build/canvas-benchmark
