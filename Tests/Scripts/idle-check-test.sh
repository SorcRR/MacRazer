#!/usr/bin/env bash
# Tests Scripts/idle-check.sh: it catches what froze the app in #220 (withAnimation in a loop
# that sleeps), asks for an `// idle:` note on anything that repeats, and passes what has one.
#
#   ./Tests/Scripts/idle-check-test.sh
set -uo pipefail

cd "$(dirname "$0")/../.."
FAIL=0
fail() { FAIL=$((FAIL + 1)); echo "  ✗ $1"; }
ok()   { echo "  ✓ $1"; }

dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

# expect <name> <0|1> <swift source>
expect() {
    printf '%s\n' "$3" > "$dir/$1.swift"
    if Scripts/idle-check.sh "$dir/$1.swift" >/dev/null; then got=0; else got=1; fi
    if [ "$got" = "$2" ]; then ok "$1"; else fail "$1 (exit $got, wanted $2)"; fi
}

expect freeze 1 '
func wiggle() {
    // idle: says it stops
    Task {
        while !Task.isCancelled {
            withAnimation { angle = 8 }
            try? await Task.sleep(for: .seconds(3))
        }
    }
}'
expect loop-without-note 1 '
func run() async {
    while !Task.isCancelled {
        try? await Task.sleep(for: .seconds(1))
    }
}'
expect loop-with-note 0 '
func run() async {
    // idle: only while on screen
    while !Task.isCancelled {
        if let x { use(x) }
        try? await Task.sleep(for: .seconds(1))
    }
}'
expect loop-without-sleep 0 '
func drain() {
    while let next = queue.popFirst() {
        withAnimation { handle(next) }
    }
}'
expect timeline-without-note 1 '
var body: some View {
    TimelineView(.animation) { _ in Text("x") }
}'
expect timeline-with-note 0 '
var body: some View {
    // idle: paused off screen
    TimelineView(.animation(paused: !shown)) { _ in Text("x") }
}'
expect repeating-timer 1 '
let t = Timer(timeInterval: 1, repeats: true) { _ in tick() }'
expect one-shot-timer 0 '
let t = Timer(timeInterval: 1, repeats: false) { _ in tick() }'
expect note-in-a-comment-only 0 '
// TimelineView(.animation) is mentioned here, repeats: true too, in a comment.
let x = 1'

echo
if [ "$FAIL" -gt 0 ]; then echo "$FAIL idle-check test(s) failed"; exit 1; fi
echo "Idle check tests passed."
