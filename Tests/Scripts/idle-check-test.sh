#!/usr/bin/env bash
# Tests Scripts/idle-check.sh: it catches what froze the app in #220 (withAnimation in a loop
# that awaits), asks for an `// idle:` note on anything that repeats, and passes what has one.
#
#   ./Tests/Scripts/idle-check-test.sh
set -uo pipefail

cd "$(dirname "$0")/../.."
FAIL=0
fail() { FAIL=$((FAIL + 1)); echo "  ✗ $1"; }
ok()   { echo "  ✓ $1"; }

dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

# expect <name> <exit code> <swift source> [text the report must hold]
expect() {
    printf '%s\n' "$3" > "$dir/$1.swift"
    out=$(Scripts/idle-check.sh "$dir/$1.swift" 2>&1); got=$?
    if [ "$got" != "$2" ]; then fail "$1 (exit $got, wanted $2): $out"
    elif [ -n "${4:-}" ] && ! grep -qF -- "$4" <<<"$out"; then fail "$1 (no \"$4\" in: $out)"
    else ok "$1"; fi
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
}' "withAnimation"
expect loop-without-note 1 '
func run() async {
    while !Task.isCancelled {
        try? await Task.sleep(for: .seconds(1))
    }
}' "loop that sleeps"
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

expect for-loop 1 '
func wiggle() async {
    for _ in 0..<1000 { withAnimation { angle = 8 }; try? await Task.sleep(for: .seconds(3)) }
}'
expect two-line-condition 1 '
func run() async {
    // idle: only while shown
    while !Task.isCancelled,
          shown {
        withAnimation { angle = 8 }
        try? await Task.sleep(for: .seconds(3))
    }
}'
expect task-and-loop-on-one-line 1 '
func start() {
    Task { while !Task.isCancelled { try? await Task.sleep(for: .seconds(1)) } }
}'
expect braces-and-slashes-in-strings 1 '
func run() async {
    // idle: only while shown
    while !Task.isCancelled {
        load("https://x.com") { r in use(r) }
        log("}")
        withAnimation { angle = 8 }
        try? await Task.sleep(for: .seconds(3))
    }
}'
expect clock-sleep 1 '
func run() async {
    while !Task.isCancelled {
        try? await ContinuousClock().sleep(for: .seconds(3))
    }
}'
expect inner-loop-covered-by-outer 0 '
func run() async {
    // idle: only while shown
    while !Task.isCancelled {
        while waiting { try? await Task.sleep(for: .seconds(1)) }
    }
}'
expect repeat-while 0 '
func sync() async {
    repeat {
        again = false
        await once()
    } while again
    let after = 1
}'
expect reschedules-itself 1 '
func tick() {
    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.tick() }
}'
expect reschedules-itself-with-note 0 '
// idle: once a minute, a few property reads.
func tick() {
    DispatchQueue.main.asyncAfter(deadline: .now() + 60) { self.tick() }
}'
expect one-note-one-construct 1 '
// idle: the first one
let a = Timer(timeInterval: 1, repeats: true) { _ in }
let b = Timer(timeInterval: 1, repeats: true) { _ in }'
expect repeats-from-a-flag 1 '
let t = Timer(timeInterval: 1, repeats: again) { _ in tick() }'
expect protocol-funcs 0 '
protocol P {
    func show()
}
// idle: paused off screen
let v = TimelineView(.animation(paused: true)) { _ in }'

expect for-await 1 '
func watch() async {
    for await e in events { withAnimation { show(e) } }
}' "withAnimation"
expect sleep-in-condition 1 '
func poll() async {
    while (try? await Task.sleep(for: .seconds(1))) != nil { check() }
}' "loop that sleeps"
expect repeat-while-sleeps 1 '
func poll() async {
    repeat { check() } while (try? await Task.sleep(for: .seconds(1))) != nil
}' "loop that sleeps"
expect interpolation-with-quotes 1 '
func run() async {
    let u = "\(host ?? "{")"
    print("\(url ?? "http://x")"); while !Task.isCancelled { try? await Task.sleep(for: .seconds(1)) }
}' "loop that sleeps"
expect note-on-attribute-line 0 '
@MainActor // idle: once a minute
func tick() {
    DispatchQueue.main.asyncAfter(deadline: .now() + 60) { self.tick() }
}'
expect multi-line-timer 0 '
// idle: once a minute
let t = Timer(
    timeInterval: 60,
    repeats: true) { _ in tick() }'
expect static-reschedule 1 '
static func tick() {
    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { Self.tick() }
}' "schedules itself"
expect closure-in-condition 1 '
func run() async {
    while let x = items.first(where: { $0 > 1 }) { try? await Task.sleep(for: .seconds(1)) }
}' "loop that sleeps"
expect posix-sleep 1 '
func spin() {
    while !done { usleep(1000) }
}' "loop that sleeps"
expect regex-literal 0 '
let r = #/a//b{/#
let s = /x{/'
expect line-numbers-after-continued-string 1 '
let s = """
    one \
    two
    """
func run() async {
    while true { try? await Task.sleep(for: .seconds(1)) }
}' ":7:"
expect unreadable-file 2 '
let a = "never closed'

expect force-unwrap-then-divide 0 '
let w = size!/2; let s = "a/b"'
expect for-as-argument-label 0 '
struct D {
    init(for device: Int) { Task { try? await Task.sleep(for: .seconds(1)) } }
}
protocol P { init(for d: Int) }
struct V { var body: some View { Text("x").task { try? await Task.sleep(for: .seconds(1)) } } }'
expect noted-inner-loop 0 '
func scan() {
    for d in devices {
        // idle: bounded, five tries
        while busy(d) { usleep(1000) }
    }
}'
expect default-closure-argument 1 '
func tick(done: @escaping () -> Void = {}) {
    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.tick() }
}' "schedules itself"
expect after-delay 1 '
@objc func tick() {
    perform(#selector(tick), with: nil, afterDelay: 1)
}' "schedules itself"
expect idle-in-prose 1 '
func run() async {
    // Runs while idle: forever
    while true { try? await Task.sleep(for: .seconds(1)) }
}' "loop that sleeps"
expect note-above-a-case 1 '
switch x {
// idle: about case a
case .a:
    let t = Timer(timeInterval: 1, repeats: true) { _ in }
}' "repeats"

expect label-on-its-own-line 0 '
struct D {
    func load(
        for device: Int
    ) async {
        try? await Task.sleep(for: .seconds(1))
    }
}'
expect noted-inner-loop-sleeping-in-its-condition 0 '
func scan() async {
    for d in devices {
        // idle: bounded
        while (try? await Task.sleep(for: .seconds(1))) != nil { check(d) }
    }
}'
expect noted-inner-repeat-while 0 '
func scan() async {
    for d in devices {
        // idle: bounded
        repeat { check(d) } while (try? await Task.sleep(for: .seconds(1))) != nil
    }
}'
expect one-note-per-wrapped-property 1 '
// idle: autoconnected only while shown
@State private var a = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
@State private var b = Timer.publish(every: 1, on: .main, in: .common).autoconnect()' ":4:"
expect animation-in-a-rescheduling-function 1 '
// idle: noted
func wiggle() {
    withAnimation { angle = 8 }
    DispatchQueue.main.asyncAfter(deadline: .now() + 3) { self.wiggle() }
}' "withAnimation"
expect animation-in-a-repeating-timer 1 '
// idle: noted
let t = Timer(timeInterval: 3, repeats: true) { _ in withAnimation { angle = 8 } }' "withAnimation"
expect display-link-type 0 '
final class C { var link: CADisplayLink? }'
expect if-else-branches 0 '
#if DEBUG
func a() {
#else
func a(x: Int) {
#endif
    print(1)
}'

# A relative path works from any folder.
mkdir -p "$dir/sub" && printf 'let x = 1\n' > "$dir/sub/ok.swift"
if (cd "$dir" && "$OLDPWD/Scripts/idle-check.sh" sub/ok.swift >/dev/null); then ok "relative-path"; else fail "relative-path"; fi

echo
if [ "$FAIL" -gt 0 ]; then echo "$FAIL idle-check test(s) failed"; exit 1; fi
echo "Idle check tests passed."
