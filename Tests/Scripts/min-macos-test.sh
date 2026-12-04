#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-or-later
# Checks that the oldest macOS the app runs on is the same in all three places that set it:
# Package.swift (what the compiler enforces), Packaging/Info.plist (what Finder checks before
# launching) and the built binary itself, for each architecture. If they drift, the app could
# install on a macOS it crashes on, or refuse one it runs on.
#
#   ./Tests/Scripts/min-macos-test.sh path/to/MacRazer
set -euo pipefail

bin="${1:?usage: $0 path/to/built/MacRazer}"
# Make it absolute before moving to the repo root, so a relative path still works.
[[ -f "$bin" ]] || { echo "FAIL: no binary at $bin"; exit 1; }
bin="$(cd "$(dirname "$bin")" && pwd)/$(basename "$bin")"
cd "$(dirname "$0")/../.."

package=$(sed -nE 's/.*\.macOS\(\.v([0-9]+)\).*/\1.0/p' Package.swift)
plist=$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' Packaging/Info.plist)
[[ -n "$package" ]] || { echo "FAIL: no .macOS(.vN) in Package.swift"; exit 1; }
[[ "$package" == "$plist" ]] || { echo "FAIL: Package.swift says $package, Info.plist says $plist"; exit 1; }

for arch in arm64 x86_64; do
    minos=$(vtool -arch "$arch" -show-build "$bin" | awk '/minos/ { print $2; exit }')
    [[ "$minos" == "$package" ]] || { echo "FAIL: $arch binary needs macOS $minos, expected $package"; exit 1; }
done
echo "Minimum macOS is $package everywhere."
