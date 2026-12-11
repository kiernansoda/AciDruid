#!/bin/sh
set -e
cd "$(dirname "$0")/../.."
OUT="${1:-/tmp}"
swiftc -O -o "$OUT/filtertest" AciDruid/Audio/DSP.swift Tools/FilterTest/main.swift
"$OUT/filtertest"
