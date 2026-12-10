# MacRazer

## Nothing ticks with nobody looking

MacRazer runs for weeks in the menu bar, and most of that time nobody is looking at it. CPU,
memory and disk use with the popover closed must stay flat.

- Anything that repeats gets an `// idle:` note, on the line where it starts or in the comment
  lines directly above, saying how it stops or what it costs when nobody is looking.
  `Scripts/idle-check.sh` enforces it in CI for a repeating `Timer`, a `TimelineView`, a `repeatForever` animation, a
  display link, a loop (`while`, `repeat`, `for`) that sleeps, and a function that schedules
  itself again. Work rescheduled through another function (a poll whose tick schedules the next
  one), or through another name for self (`strong.tick()`), can't be seen by the check: note it
  by hand, as `scheduleNextPoll` does.
- Never call `withAnimation` from a loop that awaits, a repeating timer, or a function that
  schedules itself. While the view isn't drawn, the animations never finish and pile up until
  the app freezes (#220). Drive the motion from a `TimelineView`,
  which only ticks on screen, with an implicit `.animation(_:value:)`. The check refuses all three, note or not.
- Prefer a `TimelineView` (paused, or only in the view tree while shown) to a timer or a task
  loop for anything visual. Stop game loops, clocks and polls when their view goes off screen,
  the screens sleep or lock, or the user switches away.
- Save on change or on a slow cadence, never on every tick.
- `Scripts/ci-local.sh` runs every check locally.
