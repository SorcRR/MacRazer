#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# Runs the same checks as .github/workflows/ci.yml, on this Mac. GitHub CI only runs when
# started by hand, so this is the usual check before merging. Keep the two in step.
#
#     Scripts/ci-local.sh
set -euo pipefail
cd "$(dirname "$0")/.."

step() { printf '\n==> %s\n' "$1"; }

step "Check shell scripts"
bash -n Scripts/*.sh Tests/Scripts/*.sh
if command -v shellcheck >/dev/null; then
    shellcheck -S error Scripts/*.sh Tests/Scripts/*.sh
else
    echo "shellcheck not installed (brew install shellcheck): syntax check only"
fi

step "Test shell scripts"
./Tests/Scripts/release-test.sh

step "Test the release-notes drafter"
./Tests/Scripts/release-notes-test.sh

step "Check changelog structure"
./Tests/Scripts/changelog-test.sh

step "Check nothing ticks with nobody looking"
./Tests/Scripts/idle-check-test.sh
Scripts/idle-check.sh

step "Build"
swift build

step "Build universal release"
swift build -c release --arch arm64 --arch x86_64
bin="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/MacRazer"
for arch in arm64 x86_64; do lipo "$bin" -verify_arch "$arch"; done

step "Check minimum macOS"
# The deployment target makes the compiler reject newer APIs outside #available checks. This
# keeps it, Info.plist and the binary in step.
./Tests/Scripts/min-macos-test.sh "$bin"

step "Test"
swift test

printf '\nAll CI checks passed.\n'
