#!/bin/sh
# Renders the real open→waveform→timeline pipeline for a video to PNG and
# opens it in Preview. Usage: scripts/preview-waveform.sh <video>
set -e
[ -n "$1" ] || { echo "usage: $0 <video>" >&2; exit 1; }
cd "$(dirname "$0")/.."
swift build > /dev/null
OUT=".build/visual-output/preview-$(basename "$1").png"
mkdir -p .build/visual-output
.build/debug/CutterApp --snapshot "$1" "$OUT"
echo "$OUT"
open "$OUT"
