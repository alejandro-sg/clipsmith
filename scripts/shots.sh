#!/bin/sh
# Pictures of the window with real takes. Usage: scripts/shots.sh FOLDER drums,pad
# Runs under another name, so your own settings stay as they are.
set -eu
cd "$(dirname "$0")/.."
mkdir -p "$1"
swift build --scratch-path .build/dev -Xswiftc -DDEV
cp .build/dev/debug/Clipsmith .build/dev/ClipsmithShots
CLIPSMITH_SHOTS=$1 CLIPSMITH_FOCUS=$2 .build/dev/ClipsmithShots
