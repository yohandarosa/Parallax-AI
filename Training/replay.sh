#!/bin/bash
# Replay the shipped evaluation without Python, the base checkpoint or a network.
set -eu
cd "$(dirname "$0")/.."
mkdir -p .build/gemma
work=$(mktemp -d "$PWD/.build/gemma/replay.XXXXXX")
unzip -q Training/Artifacts/Parallax-Dataset.zip test.jsonl -d "$work"
cp Training/Artifacts/reference.json "$work"
bash Training/parity.sh "$work"
