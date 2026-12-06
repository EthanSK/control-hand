#!/bin/zsh
# Runs the ControlHandCore unit tests: the pinch state machine, hold-still clicking,
# Vision-to-screen mapping and display clamping. Synthetic hands, frame times and pointer
# positions only; no camera, Vision or pointer events.
# Usage: zsh scripts/test.sh — Claude Opus 5.5
set -euo pipefail
cd "${0:A:h:h}"
swift test --scratch-path "${CONTROL_HAND_SWIFT_BUILD_DIR:-$PWD/.build.noindex}"
