#!/bin/sh
# Offline render test for the synth core. Usage: Tools/RenderTest/run.sh [output-dir]
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-/tmp}"
swiftc -O -o "$OUT/rendertest" AciDruid/Audio/DSP.swift AciDruid/Audio/Params.swift \
  AciDruid/Audio/SynthCore.swift AciDruid/Model/Patterns.swift Tools/RenderTest/main.swift
"$OUT/rendertest" "$OUT"
