#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# Nothing ticks with nobody looking. MacRazer runs for weeks in the menu bar, mostly with
# nobody looking, so anything that repeats has to say how it stops or stays cheap:
#
#   - A repeating Timer, a TimelineView, a repeatForever animation, a loop that sleeps, or a
#     function that schedules itself again needs an `// idle:` note, on its line or in the
#     comment lines directly above, saying what it costs when nobody is looking.
#   - `withAnimation` in a loop that awaits, a repeating timer or a function that schedules
#     itself is refused outright. Run while the view isn't
#     drawn, the animations never finish and pile up until the app freezes (#220). Drive the
#     motion from a TimelineView, which only ticks on screen, with an implicit `.animation`.
#
# The work is in idle-check.py, which reads Swift with strings and comments taken out.
#
#     Scripts/idle-check.sh [files or folders...]    (default: Sources)
set -euo pipefail
exec python3 "$(dirname "$0")/idle-check.py" "$@"
