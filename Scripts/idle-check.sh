#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# Nothing ticks when nothing is on screen. MacRazer runs for weeks in the menu bar, mostly
# with nobody looking, so anything that repeats has to say how it stops or stays cheap:
#
#   - A repeating Timer, a TimelineView, a repeatForever animation, or a loop that sleeps
#     (`while`/`repeat` with `Task.sleep`) needs an `// idle:` comment on its line or in the
#     three lines above, saying what it costs when nobody is looking.
#   - `withAnimation` inside a loop that sleeps is refused outright. Run while the view isn't
#     drawn, the animations never finish and pile up until the app freezes (#220). Drive the
#     motion from a TimelineView, which only ticks on screen, with an implicit `.animation`.
#
#     Scripts/idle-check.sh [files or folders...]    (default: Sources)
set -euo pipefail
cd "$(dirname "$0")/.."

paths=("$@")
[ ${#paths[@]} -eq 0 ] && paths=(Sources)

find "${paths[@]}" -name '*.swift' -print0 | xargs -0 awk '
    function idle_near() { return (cur ~ /\/\/ idle:/ || p1 ~ /\/\/ idle:/ || p2 ~ /\/\/ idle:/ || p3 ~ /\/\/ idle:/) }
    function count(s, ch,   n) { n = gsub(ch, "", s); return n }
    function report(line, msg) { printf "%s:%d: %s\n", FILENAME, line, msg; bad = 1 }
    FNR == 1 { p1 = p2 = p3 = ""; inloop = 0 }
    {
        cur = $0
        code = $0
        sub(/\/\/.*/, "", code)
        if (code ~ /^[ \t]*$/) { p3 = p2; p2 = p1; p1 = cur; next }

        if (code ~ /TimelineView[ \t]*\(|repeatForever|repeats:[ \t]*true|Timer\.publish|makeTimerSource|CADisplayLink/ && !idle_near())
            report(FNR, "repeats: add an `// idle:` comment saying what it costs with nobody looking")

        if (!inloop && code ~ /^[ \t]*(while|repeat)([ \t]|\{)/ && code ~ /\{[ \t]*$/) {
            inloop = 1; start = FNR; loopidle = idle_near(); depth = 0; sleeps = 0; nanim = 0
        }
        if (inloop) {
            depth += count(code, "\\{") - count(code, "\\}")
            if (code ~ /Task\.sleep/) sleeps = 1
            if (code ~ /withAnimation/) anim[++nanim] = FNR
            if (depth <= 0) {
                inloop = 0
                if (sleeps && !loopidle)
                    report(start, "loop that sleeps: add an `// idle:` comment saying how it stops with nobody looking")
                if (sleeps) for (i = 1; i <= nanim; i++)
                    report(anim[i], "withAnimation in a loop that sleeps: animations pile up while the view is not drawn; use a TimelineView")
            }
        }
        p3 = p2; p2 = p1; p1 = cur
    }
    END { exit bad }
'
