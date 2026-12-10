# MacRazer

## Nothing ticks with nobody looking

MacRazer runs for weeks in the menu bar, and most of that time nobody is looking at it. CPU,
memory and disk use with the popover closed must stay flat.

- Anything that repeats (a repeating `Timer`, a `TimelineView`, a `repeatForever` animation, a
  `while`/`repeat` loop with `Task.sleep`) gets an `// idle:` comment on its line or just above,
  saying how it stops or what it costs when nobody is looking. `Scripts/idle-check.sh` enforces
  this in CI.
- Never call `withAnimation` from a loop that sleeps. While the view isn't drawn, the animations
  never finish and pile up until the app freezes (#220). Drive the motion from a `TimelineView`,
  which only ticks on screen, with an implicit `.animation(_:value:)`. The check refuses it.
- Prefer a `TimelineView` (paused, or only in the view tree while shown) to a timer or a task
  loop for anything visual. Stop game loops, clocks and polls when their view goes off screen,
  the screens sleep or lock, or the user switches away.
- Save on change or on a slow cadence, never on every tick.
- Checks: `Scripts/ci-local.sh` runs everything locally.
