# Changelog

All notable changes to this project. Format loosely follows
[Keep a Changelog](https://keepachangelog.com/). The project is **pre-release** (0.x) —
expect rough edges until 1.0.

## [Unreleased]

### Added
- **Basilisk V4 HyperSpeed lighting over the dongle is confirmed.** An owner's test dimmed the lights,
  turned them red and put them back, so MacRazer no longer asks for a report on it there.

### Fixed
- **Goliathus Chroma 3XL brightness.** MacRazer now sends it to the light the mousepad accepts, as
  on the other Goliathus pads. It still needs a test from an owner who sees the light change.

### Changed
- **A kinder lump of coal.** The note a player gets when they're taken off the Santa leaderboard no
  longer calls them a cheater. It says why, and the way to tell me I got it wrong is still there.

## [0.16.1] — 2026-12-31

### Added
- **Cheaters get the coal.** I caught a cheater on the Santa leaderboard and reset their score, so
  the places are fair again. From now on, a player taken off the board for cheating gets a lump of
  coal in the popover and can't join again that season. "I didn't cheat…" opens a form to tell me
  I got it wrong, and then I can put you back with your score. The game and the rest of the app
  keep working.

### Fixed
- **Cobra HyperSpeed lighting over Bluetooth.** A new colour now reaches the light underneath too.
  It used to change only the logo. Thanks to Eduard.

### Changed
- **The Bluetooth device test uses the new colour command** on every mouse except the Basilisk
  V3 X HyperSpeed and DeathAdder V2 Pro, so a report can show whether it works on others.

## [0.16.0] — 2026-12-30

### Added
- **Mamba 2015 on its cable.** Battery, DPI and polling rate passed a device test. Its lights
  don't take MacRazer's commands yet, so lighting stays hidden.
- **Naga V2 HyperSpeed and Basilisk X HyperSpeed DPI over Bluetooth.** DPI passed a Bluetooth
  test on each, so MacRazer now changes it there.
- **Cobra Pro and Basilisk Mobile DPI over Bluetooth.** DPI passed a Bluetooth test on each, so
  MacRazer now changes it there.
- **Pro Click V2 over Bluetooth.** Battery and DPI passed a Bluetooth test. Lighting stays hidden
  there until a test confirms it.
- **Pro Click Mini over Bluetooth.** Battery and DPI passed a Bluetooth test. It has no lights.
- **Naga V3 Pro side buttons over Bluetooth, experimental.** Configure Buttons now lists its twelve
  side buttons as Side 1 to Side 12 there, as on the Naga V2 HyperSpeed. On the dongle and the
  cable they can't be remapped yet, and the page says so.
- **The newer DeathAdder V3 Pro on its cable.** Battery, DPI and polling rate all passed a device
  test. It has no lights.
- **DeathStalker V2 Pro keyboard.** It gets a card under Other Razer devices, with colour, effect
  and brightness, and its battery on the cable. MacRazer used to take it for a mouse. It passed
  a test on its cable; its dongle is untested.
- **Basilisk X HyperSpeed's DPI button over Bluetooth, experimental.** Configure Buttons can set it
  to a mouse button, a shortcut, Double Click or a media key, and put DPI Cycle back. Nobody has
  tried it on a real mouse yet.
- **Basilisk V4 HyperSpeed on its dongle: lighting and brightness.** The mouse reports its
  brightness in a different place than it's set, which k4ton found and tested on theirs. So
  MacRazer now shows the lighting controls there, and changes go to the onboard profile in
  use. The device test checks it, so more owners can confirm it. Thanks to k4ton. The polling
  rate passed four more device tests and is now confirmed.
- **Basilisk V3 Pro's big side button over Bluetooth, experimental.** From the factory it's a DPI
  clutch that the mouse handles itself, so MacRazer never saw it pressed. Configure Buttons can
  now set it to another action, and put the clutch back.

### Changed
- **The DPI button's help says what happens on the dongle.** Double Click and media keys work over
  Bluetooth only, so on a Basilisk the page now says to restore DPI Cycle before switching.
- **Basilisk V3 X HyperSpeed: the trigger button is explained on the dongle too.** Configure
  Buttons now says there, as it does over Bluetooth, why the trigger on the side can't be
  remapped while it's set to Hypershift: the mouse handles it itself, and macOS never sees it.
  It also says what to change in Razer Synapse on Windows first.
- **Leave a Tip clicks are counted.** The Leave a Tip buttons now open Ko-fi through MacRazer's
  server, which counts which button was clicked and the app version. It's anonymous, like the
  update check, and nothing is sent unless you click.

### Fixed
- **Basilisk V3 brightness reaches the light underneath.** MacRazer dimmed only the logo and
  the wheel, so the underglow likely stayed lit even at 0%, and the device test's dimming
  looked like it did nothing. No Basilisk V3 owner has confirmed this yet.
- **Profiles saved before a mouse had lighting controls stay active.** Once MacRazer learned a
  mouse's lighting, an older profile lost its active mark soon after you applied it, because it
  never held a brightness. Now its brightness isn't compared.
- **No more repeated tries at access macOS refused.** When macOS took away or refused
  Accessibility or Input Monitoring, MacRazer kept trying in the background, and macOS could
  answer each try with its own prompt over your work. MacRazer now stops after a refusal and
  tries again only when you open it, press Re-check or grant the access.
- **Christmas decorations hold still on macOS 13 Ventura.** Two M1 Macs on Ventura crashed inside
  Apple's graphics driver while MacRazer's window was being drawn. The falling snow and twinkling
  lights are the likely trigger, so they no longer move there. The presents and games still work.

## [0.15.0] — 2026-12-24

### Added
- **Naga V2 HyperSpeed side buttons, experimental.** Configure Buttons now lists its twelve side
  buttons as Side 1 to Side 12, on the dongle and over Bluetooth. Give each one a shortcut, a
  mouse button, a media key or Launchpad. A button left on None types its number as before.
  MacRazer tells the side buttons from your keyboard by listening to the mouse itself, so it
  needs Input Monitoring. Your keyboard's keys always go through. The mappings come back on
  their own after sleep, a screen lock or a reconnect.
- **One mouse, one set of settings on every connection.** A mouse can show up as a new mouse
  on its dongle, its cable or Bluetooth, and its settings then seem to be gone. When that
  happens, MacRazer now asks once: "Is this the same mouse?" Say yes and every connection
  uses the same mappings, profiles, DPI and battery history. If both sides already had
  settings, you pick which set to keep, and the other is kept for later. The window doesn't
  take focus, and it waits while the screen is locked or a device test runs.
- **Settings › Mice.** Lists the mice MacRazer has seen, their connections and when each was
  last seen. Unlink a mouse, forget a "different mouse" answer, or link two by hand. This
  list stays on this Mac and is never sent.
- **The device test checks side buttons that type keys.** On a Naga, or any mouse whose side
  buttons type keys, the side keypad step now asks you to press each side button once. MacRazer
  listens to the mouse and times each press against what macOS sees, to find out whether it can
  tell the side buttons from your keyboard. It works over Bluetooth too, and it only reads. It
  notes only the keys your mouse sends. The keypad memory check is still there on
  the cable and the dongle, behind its own button.
- **Battery on keyboard cards.** The DeathStalker V2 Pro TKL's card shows its charge, and a
  bolt while it charges. If the keyboard is asleep or off, the last known charge is dimmed.
- **DeathAdder V4 Pro: the device test tries polling above 1000 Hz.** MacRazer offers up to
  1000 Hz on this mouse for now. The test tries 8000 Hz with a newer command and puts your
  rate back, to find out whether MacRazer can offer more.
- **Naga V2 Pro on its dongle.** Battery, DPI, polling rate and lighting passed a device test.
- **Orochi V2 DPI over Bluetooth.** DPI passed two device tests over Bluetooth, so MacRazer now
  changes it there.
- **Orochi V2 over Bluetooth, on its newer id.** Some Orochi V2s show up over Bluetooth
  under a different id. MacRazer now knows that one too, and shows its battery.
- **DeathAdder V2 X HyperSpeed DPI over Bluetooth.** DPI passed two device tests over
  Bluetooth, so MacRazer now changes it there.
- **DeathAdder Chroma.** DPI and polling rate passed a device test. Its lights don't take
  MacRazer's commands yet, so lighting stays hidden.
- **Basilisk Mobile over Bluetooth.** Battery passed a Bluetooth test. Changing DPI and
  lighting there waits for a test that tries them.
- **Pro Click over Bluetooth.** Battery passed a Bluetooth test. Changing DPI there waits for a
  test that tries it.
- **DeathAdder V2 Pro over Bluetooth.** Battery, DPI and lighting passed a Bluetooth test.
- **Naga V2 Pro over Bluetooth.** DPI passed a Bluetooth test. Its battery is shown but not
  confirmed yet, and lighting waits for a test that tries it.
- **Basilisk V3 Pro 35K Phantom Green Edition lighting, on its cable.** The colour and the
  brightness passed a second device test, so the lighting controls are on.

### Changed
- **The update's progress bar no longer jumps.** On a fast connection the download used to go
  from 0 to 100% in a blink. Now the bar takes at least 2.5 seconds to fill, and you see it
  full before the install starts. A slow download still follows the real progress.
- **A roomier window after an update.** The "Updated to" window is wider, so the release notes
  wrap less. Done and Leave a Tip are bigger, and Leave a Tip is now burgundy.

### Fixed
- **Basilisk V4 HyperSpeed on its dongle: the polling rate changes.** The dongle ignores the
  command the cable takes and needs its own, which k4ton found and tested on their mouse.
  The picker offers 125, 500 and 1000 Hz, and applying a profile no longer fails because of
  the rate. Thanks to k4ton. The device test still checks it, so more owners can confirm it.
- **Long device reports keep the lighting effect reads.** When a report is too big to send
  whole, the lighting test's command log is cut first. The effect reads now stay, including
  the ones taken while the mouse should be red, so a report where the red didn't show still
  says what the mouse held.
- **Your colour comes back after sleep over Bluetooth.** Some mice, like the Basilisk V3 X
  HyperSpeed, forget their colour when they sleep and wake up in Razer's colour cycle, while
  MacRazer still showed the colour you picked. MacRazer now sends your colour again when the
  mouse reconnects over Bluetooth.
- **Fewer wrong readings over Bluetooth next to Razer's app.** Razer's app and MacRazer both
  see everything the mouse sends, and MacRazer could take an answer meant for Razer's app as
  its own. That is likely why a full Naga V2 Pro read 10% in a device test. MacRazer now spots
  the usual case and asks again.

## [0.14.0] — 2026-12-18

### Added
- **A side keypad check in the device test, for Nagas.** It finds out how MacRazer could
  remap the number keys on a Naga's side. First it tries to take the keypad for itself,
  which changes nothing on the mouse. Then it sets side button 1 to a spare key (F16 to F19)
  in the mouse's memory, asks you to press it, and puts it back. If MacRazer quits before
  putting it back, it does so the next time it runs with that mouse plugged in. You can skip it.
- **Diamondback Chroma.** DPI and polling rate passed a device test. Its lights don't take
  the commands MacRazer sends, so lighting stays hidden.
- **Pro Click V2: lighting confirmed.** The device test's red colour reached the mouse on the
  dongle and on the cable, so the test no longer asks about lighting.
- **Pro Click V2 Vertical Edition over Bluetooth.** Battery and DPI passed a Bluetooth test.
  Lighting stays hidden until a test shows the colour. Some of these mice don't offer Razer's
  Bluetooth service. MacRazer then asks you to use the dongle or cable, as before, instead of
  trying to reach the mouse over and over.
- **DeathAdder V2 X HyperSpeed over Bluetooth.** Battery passed a Bluetooth test. Changing DPI
  waits for a test.
- **DeathAdder 2000 on its cable.** DPI and polling rate passed two device tests. Its lights
  don't take the commands MacRazer sends, so lighting stays hidden.
- **Naga Pro over Bluetooth.** Battery and DPI passed a Bluetooth test. Lighting stays hidden
  until a test shows the colour reaching every light.
- **Basilisk V3 Pro and Basilisk V4 Pro over Bluetooth.** Battery and DPI passed a Bluetooth
  test on each. Lighting stays hidden until a test shows the colour.
- **Basilisk X HyperSpeed, Naga V2 HyperSpeed and Orochi V2 over Bluetooth.** Battery passed a
  Bluetooth test on each. Changing DPI waits for a test.
- **Naga V3 Pro and Basilisk V4 HyperSpeed over Bluetooth: DPI.** You can now switch between
  the mouse's DPI stages. Both passed a Bluetooth test.
- **Naga X: lighting.** Colour, effects and brightness now reach the scroll wheel and the side
  buttons. A device test passed on both.
- **Pro Click V2 Vertical Edition: lighting confirmed.** Its colour passed device tests on the
  cable and the dongle, so everything MacRazer offers for this mouse is now verified (#251).
- **DeathStalker V2 Pro TKL keyboard, on its dongle and its cable.** It now gets a card under
  Other Razer devices, with colour, effect and brightness. MacRazer used to take it for a mouse.
  While it charges on the cable with the dongle still plugged in, it shows one card, not two.
- **Cobra Pro over Bluetooth: side buttons that went dead can be reset.** Razer Synapse can
  leave the side buttons switched off in the mouse's own memory. Configure Buttons now spots
  that on the Cobra Pro and offers to put Back and Forward back.
- **Turn off mouse lights with the display.** A new switch in Settings, under General, off by
  default. When the display sleeps, the mouse's lights go off. When it wakes, they come back
  at the brightness they had, each zone at its own. If MacRazer quits or the mouse is
  unplugged while they're off, they come back the next time the two are together. A wireless
  mouse that has gone to sleep gets its lights back once it wakes. Works on one-colour lights
  like the DeathAdder Essential's (#246).
- **Cobra HyperSpeed: set each light separately.** A button next to the brightness slider
  opens a Lights page, with a slider for the logo and one for the light underneath, and a
  drawing that shows which is which. The main slider still sets both. While they differ, the
  Lighting row says "Mixed", and Match all on the Lights page brings them level. A profile
  remembers each light. Other mice get the button once a test shows their lights can differ.
- **Cobra HyperSpeed: the DPI button on its cable.** Plugged in by cable, the DPI button takes
  the same actions and gestures as over Bluetooth. DPI Cycle stays with the mouse itself. Any
  other choice needs MacRazer running, with Accessibility and Input Monitoring. On the dongle
  the button keeps cycling DPI, also right after you unplug the cable. If the mouse ever
  arrives on the dongle with MacRazer still handling the button, MacRazer gives it back (#194).

### Fixed
- **Cobra HyperSpeed: the DPI button's menu says what a press does.** It used to name your
  saved action even while MacRazer couldn't carry it out, for example with Input Monitoring
  missing. Now it names that action only while MacRazer is handling the button, and otherwise
  what the mouse does by itself. The line under the menu says why the action waits.
- **The lighting test works on a mouse whose lights start off.** It turns them on before it
  dims them, side strips included, and leaves them off again at the end. Before, there was
  nothing to see go dark, so the test failed. The report now also says which colour each light
  kept after the red.
- **Switching DPI over Bluetooth keeps everything the mouse stores with its stages.** Some mice
  keep two extra bytes with each DPI stage, and MacRazer used to set them to zero. It also
  set a stage's vertical DPI to its horizontal one. Both now go back unchanged. If the mouse
  doesn't send all of those bytes, MacRazer locks its stages and says why.
- **Cobra HyperSpeed: brightness now reaches the light underneath.** The slider only moved the
  logo, so the light underneath stayed lit even at 0. Now both follow it, on the cable, the
  dongle and Bluetooth. Move the slider once after updating to bring them level.
- **Mamba Wireless: lighting on every onboard profile.** Colour and brightness always went to
  the mouse's first profile, so nothing changed while another was in use. They now go to the
  one in use, on the cable and the receiver. Three tests on the second profile passed.
- **Bluetooth lighting test.** On mice like the Naga Pro, the test skipped its colour check
  because of a light the mouse doesn't have. It now runs.
- **Bluetooth test reports include all of the mouse's DPI stages.** They were cut off after the
  first, which hid why the DPI check was skipped on some mice.
- **Basilisk V4 HyperSpeed on its dongle: no more polling rate picker.** The dongle refuses to
  change the rate, so the picker did nothing. Applying a profile there also no longer fails
  because of it. The cable still has the picker. A profile saved on the dongle no longer stores
  a polling rate, so using it on the cable leaves the rate alone.
- **Reports no longer say they weren't sent when they were.** Passing a report on can take the
  server close to ten seconds, and MacRazer stopped waiting after ten. It now waits up to 30.
  This covers device, issue and crash reports, and holiday feedback.
- **Bluetooth: a mouse is found with another Razer device connected.** With a Razer keyboard
  or a second mouse also on Bluetooth, MacRazer tried only the first one it saw, and the mouse
  could stay out of reach. It now tries each in turn and takes the one that is your mouse.

## [0.13.0] — 2026-12-12

### Added
- **Naga 2014 and Abyssus Essential, on their cables.** Each passed a device test for DPI
  and polling rate. The Naga 2014's lights don't take the commands MacRazer sends yet. The
  Abyssus Essential's light dimmed, but the colour check went unanswered. So lighting stays
  hidden on both for now. If you own one, run the device test to help.
- **Sleep timer and low battery level for the Viper Ultimate, checked on the dongle.** The
  popover's Power Management row now shows on the Viper Ultimate, on its dongle and its cable.
  It sets how long the mouse idles before it sleeps (1 to 15 minutes) and the charge at which
  it flags a low battery (5% to 25%, what OpenRazer's driver accepts). Both use OpenRazer's
  commands and are read back after each change. On the dongle, docked and undocked, every
  value tried read back as set, and the mouse went dark at the 1 minute setting. The cable
  hasn't been tried, nor what the mouse does at the threshold, so a failed change shows an
  error under the control. `swift run MacRazer idle [seconds]` and `lowbattery [percent]`
  read and set them from a terminal. They are not part of a profile.
- **Mouse Dock Chroma lighting.** The Viper Ultimate's charging dock gets its own card in
  the popover, like the Thunderbolt docks: static, breathing, spectrum, off and brightness for
  its light ring. All of them were checked on a real dock. It has no wave, as in OpenRazer.
- **Naga V3 Pro over Bluetooth.** MacRazer now knows its Bluetooth ID, so it shows the
  battery there. DPI and lighting answered a Bluetooth test but haven't been set over
  Bluetooth yet. Run the device test over Bluetooth to help confirm them.
- **Mamba Wireless lighting, on its cable and its receiver.** A device test passed on each
  link, with the mouse on its first onboard profile. Battery, DPI and polling rate now work
  over the receiver too. The colour, effect and brightness controls are shown for the logo
  and scroll wheel, back on the cable and new on the receiver. An earlier test on the second
  profile saw no change, so lighting stays untested there. Run the device test to help
  confirm it.
- **Presents are power-ups.** From Christmas Day until the season ends, each opened present
  can be used once for two minutes of play: the clock runs only while the popover or Settings
  is open. Every gift is one of three: Slow-mo (characters stay out 1.5 seconds longer), Rush
  (no wait between peeks) or Lucky (half the peeks, on average, are Rudolph or Little
  Krampus). The golden mouse and golden chocolate are all three at once. Every player's
  three presents include at least one Slow-mo. A running one shows under the score with its
  time left; the same kind again adds two minutes.
- **Naga Epic on its cable, with DPI still to confirm.** Battery and polling rate passed a
  device test. This older mouse takes its DPI with a different command, which MacRazer now
  has, but nobody has tried it on the mouse yet. If you own one, run the device test to help
  confirm it. It has no DPI stages to edit, and its scroll wheel light can't be changed yet.
- **Naga Trinity lighting, still untested on some profiles.** Its colour, effect and
  brightness controls are back, for the logo, scroll wheel and side keypad. They now change
  the onboard profile the mouse is using. Before, they always changed the first one, and
  owners on another profile saw nothing happen. If the colour still won't change, quit
  Razer's software: it seems to put its own colours back. Run the device test to help
  confirm it.
- **A warning when Razer's software may be blocking your mouse.** Synapse and its helper
  services can stop MacRazer from changing anything, even with the Synapse app closed. When a
  change to the mouse fails and Razer's software is running, the popover now names it and
  suggests quitting or uninstalling it. When the mouse works, it says nothing: Synapse sits
  fine beside MacRazer on some Macs. The device test also warns on its first screen, so you
  can quit it before you start.
- **Cobra Pro over Bluetooth.** MacRazer now knows the Cobra Pro's Bluetooth ID, so it shows
  the battery there. DPI and lighting answered a Bluetooth test but haven't been set over
  Bluetooth yet, so they wait for a test with the new checks. Thanks to Eduard for the report.
- **Basilisk V3 Pro 35K Phantom Green Edition on its dongle.** Battery, DPI and polling rate
  passed a device test. Lighting stays hidden, as on its cable, until a test confirms it.
- **Viper Mini Signature Edition on its dongle.** Battery, DPI and polling rate passed a
  device test over the dongle, as they did on the cable. It has no lighting.
- **The Bluetooth test can check DPI and lighting.** After its reads, it offers to run two
  checks. It switches the mouse to its next DPI stage, reads it back, and switches back. Then
  it dims the lights and turns them red for three seconds each, and asks if you saw it, like
  the full test. Red is only tried when the lights are one plain colour, which it puts back
  and reads again. With any other effect it skips red. It only sends what MacRazer already
  sends to the Cobra HyperSpeed and Basilisk V3 X HyperSpeed over Bluetooth. A report with
  these checks can confirm DPI and lighting over Bluetooth, so mice with a Bluetooth row
  that still needs them are asked for a test again.
- **The Bluetooth test can record what your DPI button sends.** It has its own screen. If you
  start it, MacRazer switches the mouse to a mode where it hands that button to the Mac, asks
  you to tap it and then hold it, and switches the mouse back. The screen shows when it hears
  each one. The report shows whether the DPI button on your model could be remapped. It needs
  Input Monitoring, and it doesn't record typing. The Basilisk V3 X HyperSpeed is left out,
  since that mode may drop its Bluetooth connection.
- **"Test it over Bluetooth" in the popover.** When a Razer mouse is on Bluetooth and
  MacRazer can't control it there, the notice now has a button that opens the Bluetooth test
  straight away. The test window also leads with the Bluetooth test when the mouse is on
  Bluetooth, even with its dongle or cable still plugged in. Nothing needs unplugging.
- **Usage stats count Razer mice on Bluetooth.** A Razer mouse on Bluetooth that MacRazer
  can't control there is now counted, with its Bluetooth product ID and name. It shows in
  "What's sent" first. Only shared if you turned usage stats on.

### Changed
- **The presents open in their own window.** The popover has one line for them, with Open,
  so it keeps its usual height. The window has the boxes to open and a Use button for each
  opened gift, and keeps one height as presents are opened and used. The line stays until Jan 6
  while there are presents to use. From Christmas Day its gift wiggles every few seconds until
  the first one is opened.
- **The presents line looks like a present:** red wrapping with a gold ribbon and an Open tag,
  apart from the app's own cards. Opening a present no longer nudges the others sideways or
  cuts its name off mid-animation.
- **The Santa leaderboard's list scrolls in its own rounded box,** under a header and your own
  card that stay put. A short board shows whole.
- **Nothing peeks in the popover while the holiday banner is showing.** Santa and the others,
  the "Catch Santa" hint and the "Nice catch!" join card wait until you answer it or it goes.
  The popover has a question to ask, and nothing should jump out over it.
- **Cobra Pro is fully supported on its dongle and cable.** Battery, DPI, polling rate and
  lighting passed device tests on both. Thanks to Eduard and the other owners who sent one.
- **The Basilisk Ultimate's lighting test uses the profile the mouse is on.** Over the dongle,
  the test always changed the first onboard profile. One owner was on the third and saw no
  change, which may be why. Its lighting controls stay hidden over the dongle until a test
  confirms them.
- **Thunderbolt 5 Dock Chroma and Huntsman Mini lighting are confirmed.** Each passed a
  lighting test: the brightness dimmed and came back, and a static red landed. Their cards no
  longer ask for a test. The Huntsman Mini's JP layout still does.
- **Viper V4 Pro polling rate on its dongle is confirmed.** Two more device tests set 500 Hz
  and put the rate back, for three passes in all. The dongle no longer asks for a test.
- **The Santa leaderboard shows every player.** It showed the top ten, then your own row after
  a gap. Now the list has everyone, best first, with your row in its place, and the page
  scrolls once it's taller than the popover. It needs the Worker from the same day, which
  sends every player. Against an older Worker the page still shows the top ten and your row.
- **After the last level.** At level 7 the score card said "Top level reached" under a bar
  that stops filling. It now says "All levels completed. Keep catching to compete for 1st
  place.", or "to hold 1st place" when you're first on the leaderboard.

### Fixed
- **Every Naga's Buttons page now says why its side keypad doesn't show up.** The keypad's
  buttons type number keys, which MacRazer can't tell from your keyboard's, so it can't remap
  them yet. Only the Naga Trinity said so before, so other Nagas got no answer at all.
- **Basilisk V3 settings now reach the onboard profile in use.** On a profile other than
  the first, DPI and lighting changes were accepted but the mouse didn't change. MacRazer
  now sends them, and the device test, to the profile the mouse is using. Thanks to Mat for
  tracking it down.
- **A wired mouse that answers on another connection now works.** One Basilisk V3 stayed
  silent on the connection MacRazer tried first and answered on another. MacRazer now
  tries the mouse's other connections on a cable too, as it already did for mice it
  hadn't confirmed yet. Thanks to Mat for the report.
- **The device test no longer fails green-only lights.** The DeathAdder Essential's light
  has one colour of its own, so it can't turn red. The test still tried, and owners rightly
  said no, which reported a working mouse as broken. On mice like it, the test now only
  dims the light and asks about that. A light that is off comes on first, so the dim can
  be seen.
- **Windows grow with what's in them again.** Since 0.12.0 a window could keep its old size
  when its content got longer, which cut off the rest. In the device test that could hide a
  question and the buttons below it. The device test's window is also bigger now, so its
  steps fit without it changing size. A window that grows also moves up now if it would run
  off the bottom of the screen.
- **Cobra Pro brightness reaches the scroll wheel.** The slider only moved the logo, and the
  scroll wheel kept the brightness it had. Both now move together.
- **White text in Settings on macOS 13 Ventura.** On the Dark and Razer Green themes the
  Settings window could still show black text, while the popover was already right. The
  other windows get the same fix.
- **Bluetooth test reports list only your mouse.** They also listed every other Bluetooth
  keyboard, mouse or similar device connected to the Mac, by name, and that name often has
  yours in it. With a second Bluetooth mouse connected, the report could also carry that
  mouse's product ID.
- **The first click after the right-click menu works.** When you opened a window from the
  right-click menu, the first button you pressed in it did nothing.
- **A window you click stays in front.** With the popover open, clicking another MacRazer
  window closed the popover and then put that window behind your other apps.
- **The Bluetooth test's checks can run again.** If you looked away while the lights changed,
  press Run the checks again.
- **"Show full report" opens when you click its text**, not only the arrow. The same goes for
  "What's sent" in Settings and in crash reports.
- **A possible crash after Check for Updates.** Choosing it from the right-click menu opened
  the popover in a way that could make MacRazer quit a moment later, if macOS hit an error
  while opening it. Crash reports now also include the last such error, so the cause of a
  crash like this can be found. It's kept on your Mac unless you send a report.
- **The Mouse Dock Chroma no longer counts as a mouse.** It showed up as one in usage stats, and
  could open the window that offers the device test for a mouse MacRazer doesn't fully support.
- **The device test reads the right low-battery threshold.** It asked the mouse with
  command 0x07/0x82, which OpenRazer uses for dock brightness, not the threshold. It now
  uses 0x07/0x81. In reports from older versions, `lowBatteryThreshold` holds that other
  byte, not the threshold: a Viper Ultimate set to 20% answered 85 there, not 51.

## [0.12.1] — 2026-12-05

### Fixed
- **The old version closes after an update.** When a Santa score was waiting to be sent, the
  old copy hung while quitting: it stayed in the menu bar saying "Restarting…", and its Quit
  did nothing. The quit after an update, or after Reopen MacRazer, now gets the score out and
  closes. A copy left hanging by 0.11.0 or 0.12.0 is closed by the new version when it starts:
  asked to quit first, then forced after 10 seconds. A copy that still won't go gets a note in
  the Updated window on how to close it by hand.

## [0.12.0] — 2026-12-05

### Added
- **How to catch Santa, for new players.** Until the first catch, the popover's footer shows
  the four characters and says where they hide, with a link to the Santa leaderboard. The first
  catch brings a one-time card asking to join the leaderboard. Before anything is caught, the
  leaderboard page shows the board with Join locked until the first catch. With Reduce Motion
  on there are no characters, so there's no hint either.
- **A thank-you when the holidays end.** From January 7, players who joined the Santa
  leaderboard and caught something get a window with their final place. The top three see a
  podium with Santa and his crew running laps around it. Then comes a short feedback form: a
  reaction, three questions, and an optional name and email. It sends only what's typed, and
  the board name, place and catches only if that box stays ticked. Closed without sending, it
  asks once more on a later day, and a second close ends it for the season. For a few days
  after it first opens, a "Leave feedback on the holiday theme" link in the popover (three
  days) and in Settings (a week) opens the form again, until a note is sent.
- **Runs on macOS 13 Ventura.** The same download works on Ventura now, as well as on macOS 14
  and later. Nothing else changes on newer macOS. Three icons are new in later macOS, so
  Ventura shows a similar older icon in their place.
- **Reset side buttons over USB.** The Viper Ultimate (wireless dongle and cable) joins the
  Cobra HyperSpeed's Bluetooth reset: when Synapse has put Ctrl+arrows or a macro on Back and
  Forward, Configure Buttons now says so and offers to write the factory blocks back, with a
  read-back. Over USB the reset goes to the profile the mouse is using, and no other.
- **Naga Trinity side plates on the Buttons page.** The 7 and 12 button side plates type
  number keys, not mouse buttons, so the page never heard them and didn't say why. It now
  says so when a Naga Trinity is connected. Remapping them on the mouse itself is being
  looked at.
- **Huntsman Mini keyboard lighting.** It gets its own card in the popover, for its colour,
  effect and brightness, like the Cynosa Chroma. It's untested, so the card offers the
  lighting test. The Japanese layout is listed too.
- **Mamba Wireless on its cable.** Battery, DPI and polling rate work. Lighting stays hidden
  for now: the test saw no change, and the mouse was on its second onboard profile, like the
  Naga Trinity. Its next test uses the profile in use. Its receiver is listed too, untested,
  so the test asks about it.
- **Thunderbolt 4 and 5 Dock Chroma lighting.** The dock gets its own card in the popover, as
  a keyboard or mousepad does, for its colour, effect and brightness. Both are untested, so
  the card offers the lighting test. The Thunderbolt 5 one is a guess until someone runs it.
- **Test an untested accessory from its tag.** The orange UNTESTED tag on a keyboard,
  mousepad or dock card now has a play icon. Click it to open the lighting test, even while
  the card is closed.
- **Gestures that follow the pointer.** In a gesture, Mission Control, Space Left and Space
  Right no longer type a keyboard shortcut. They are driven as the trackpad's own dock swipe
  events, so the Spaces transition or Mission Control follows the pointer while the button is
  held, and the Dock finishes it or snaps it back when you let go. With the default slots the
  desktop moves with the hand, as on a trackpad. After a 12 point dead zone the stronger axis
  is locked. A hold heading for another action can still turn into a swipe until that fires at
  50 points. The direction follows your slots: moving towards the slot that holds Space Left
  goes to the Space on the left. Moving back past the start goes into the opposite slot's
  swipe only when that is the same swipe the other way, and otherwise stops at the start, so
  a swipe up taken back down never turns into the Launchpad below it. Letting go sends the end
  with the hand's velocity, so a flick finishes a short swipe, and cancels when the pointer was
  coming back at 100 points per second or more. Slower counts as a stop, so settling and then
  nudging back a point or two before letting go still finishes a swipe that is nearly done. The
  end is sent again after 0.2 s and 0.5 s in case the Dock misses it, and a hold that ends
  early, or a quit during one, cancels an open swipe. App Exposé follows the pointer too. Each
  of them does so only while its gesture is on in System Settings › Trackpad › More Gestures
  (Mission Control, Swipe between full-screen applications for the Spaces, and App Exposé,
  which is off out of the box), as the Dock ignores the swipe otherwise. Then the slot is its
  keyboard shortcut, fired once at 50 points. The settings are read at each press of the
  button. Launchpad, a custom shortcut, a media key or a mouse click in a slot fire once at 50
  points too. macOS 27 ignores these event fields, so there each frame goes out as one event
  with the swipe attached as an IOHIDEvent, through private IOKit and SkyLight calls looked up
  at run time, and signed by the Natural scrolling setting so it still goes the way of your
  slots. If one of those calls is missing, the four presets stay keyboard shortcuts (⌃↑ ⌃↓ ⌃←
  ⌃→), which have to be on in System Settings › Keyboard › Keyboard Shortcuts › Mission
  Control. The event formats are undocumented macOS behaviour, learned from Mac Mouse Fix, the
  macOS 27 sign from OpenLogi (both credited in NOTICE.md), and written independently. Tried
  on a real mouse on macOS 26.3: the Spaces animation follows the pointer for horizontal
  swipes and a vertical swipe was driven; App Exposé as a swipe did nothing there, with its
  trackpad gesture off. On macOS 27.2.1, with a Cobra HyperSpeed over Bluetooth, the Spaces
  and Mission Control swipes follow the pointer too, and did nothing with their trackpad
  gestures off. The shortcuts in their place then are covered by unit tests but not yet tried
  on the mouse. Not tried on macOS 27: App Exposé as a swipe with its trackpad gesture on, and
  Natural scrolling turned off. The constants have not been tuned.
- **A setting to turn off the swipes that follow the pointer.** The gesture editor has a
  checkbox, "Mission Control and Spaces follow the pointer", on by default. Off, in a gesture
  Mission Control, App Exposé and the two Space presets fire once as their keyboard shortcuts
  when the pointer has moved 50 points, like any other action, for mouse buttons and for the
  DPI button's long press alike. It is one setting for the app, not per mouse and not part of
  a profile. Changing it during a hold ends the hold and cancels an open swipe. The checkbox
  shows only where macOS can do the swipes that follow the pointer.
- **The Cobra HyperSpeed's DPI button over Bluetooth.** It can be remapped as the Basilisk V3
  X HyperSpeed's can: a function the mouse can do itself (a mouse button, a key it can type)
  is written to the button's entry (0x60) and works without MacRazer. Anything else, a gesture
  included, works through the mouse's driver mode: while the button has such an action,
  MacRazer switches the mouse to it, and the firmware stops acting on the button and reports
  it as two private keys, one when a short press is let go and one held from about a second
  into a long press until the release. A gesture is hold and swipe: hold the button until it
  starts, then swipe, and Mission Control and the Spaces follow the pointer; if the mouse
  disconnects during a swipe, the swipe snaps back. A short press runs the gesture's Click, a
  long press let go without a swipe its Hold, a sixth slot only this button has. Click starts
  as DPI Cycle, which MacRazer carries out by stepping the DPI stage, as the firmware no longer
  does in driver mode, so a short press still cycles DPI. Hold starts as None, and None and DPI
  Cycle are choices of their own in every slot. Any other action runs on a short press, and on
  a long press as soon as the firmware recognises it, about a second in: once, and not again
  when the button is let go. The entry keeps DPI Cycle, so with MacRazer closed the button
  cycles DPI as it came. The Basilisk V3 X keeps its F20 bridge, unchanged, and driver mode
  isn't used there.
- **Driver mode is set up, kept up and given back.** It needs Accessibility and Input
  Monitoring, and without them the button keeps cycling DPI. Accessibility granted while
  MacRazer runs is picked up without a relaunch; Input Monitoring took effect only after a
  reopen on macOS 26.3, so the Buttons page says so and has a Reopen MacRazer button, which
  quits the way Quit does. The first time MacRazer finds Input Monitoring is what the DPI
  button is missing, it asks macOS for it, so that macOS lists MacRazer there with a switch;
  the page's Input Monitoring button asks too. On macOS 27.2.1 with an ad-hoc signed build,
  after a `tccutil reset`, MacRazer still did not appear in the list and had to be added with
  the + button; the cause is not established. Driver mode doesn't survive the mouse sleeping or
  reconnecting, so MacRazer sets it on each connection and after a wake, checks it about every
  30 seconds, and tries a failed change at most 3 times per connection. After waking, the Cobra
  HyperSpeed accepts driver mode and reads it back, then resets itself to normal mode as it
  finishes starting, which left gestures dead and the button cycling DPI for up to 30 seconds.
  So MacRazer reads the mode again 1 second and 3 seconds after setting it on a new connection
  or after a wake, and puts it back if it went. While it is on, the mouse's own notifications
  that it is starting up or going to sleep, or that its firmware changed the DPI, have it read
  at once, at most once a second; a DPI change MacRazer made in the last 2 seconds doesn't
  count. Normal mode is written back when the action is cleared and when MacRazer quits, while
  the mouse is connected, and no longer to a mouse that just reconnected: the mode doesn't
  outlast a disconnect. After a crash the button does nothing until the mouse sleeps or
  MacRazer runs again and gives the mode back. On a real Cobra HyperSpeed a trace captured the
  mode write taken and read back, the link staying up, the two keys as described and normal
  mode restored on quit, and the finished feature was then used on it. The fix for the wake
  came from a trace and hasn't been tried on the mouse yet. The device-mode key and the key
  report were learned from OpenRazer, OpenSnek, OpenSynapse and ergo-control (credited in
  NOTICE.md); no code from them is used.
- **A gesture trace for bug reports.** The hidden `gestureDebugLog` default writes a trace to
  `~/Library/Logs/MacRazer/gesture.log`: gesture holds, pointer movement, how dock swipes are
  sent on this Mac, F20 timing, the mouse's raw HID reports (never which key a keyboard typed,
  only F13 to F20), Razer's Bluetooth characteristics, read-only probes once per connection,
  device-mode changes and the DPI button's private keys.

### Changed
- **Ornata V3 lighting is confirmed on its other id.** Two device tests passed: brightness
  dimmed and came back, and a static red landed. Its card no longer asks for a test.
- **Mamba Elite lighting.** Its colour, effect and brightness controls are on now, side strips
  included. The first device test that also dims the side strips passed in full.
- **The Naga Trinity's test reads its side keypad on the profile in use.** The test already
  read the button table, but only on the first onboard profile. It now also reads the side
  plate's buttons on the profile the mouse says it's using, or the first one if it doesn't
  say. It only reads, and changes nothing on the mouse. The answers show where a remap on
  the mouse itself would have to go.
- **Viper V4 Pro polling rate over its dongle.** The picker is back. It was hidden after two
  tests where the rate didn't change, and a newer test changed it fine. It's still marked
  untested, so the test keeps asking until more owners confirm it.
- **The Cobra Pro asks for a test, and the Razer Cobra is confirmed.** Both were marked fully
  supported from the start, with OpenRazer's values. The wired Cobra has since passed two
  device tests with MacRazer: DPI, polling rate and lighting all worked, so it stays fully
  supported. Nobody has tested the Cobra Pro yet. Its controls stay as they were, and the app
  now asks its owners to run the device test, again on each release until a report confirms it.
- **"Untested" instead of "limited support".** A mouse the app knows, with controls that
  haven't all been confirmed by a test yet, now says "Connected · untested" in the popover.
  "Limited support" is kept for a mouse the app doesn't know.
- **Basilisk V3 Pro 35K lighting on the cable.** Its earlier test reports split, and each
  fail was the dim step. The test now dims the underglow too, and a report from 0.11.0 saw
  the light dim and turn red. The popover now shows its lighting controls on the cable, as
  it already did on the dongle.
- **Pro Click V2 Vertical Edition effects reach a second zone.** A test report showed a new
  colour didn't take while Spectrum was running. The mouse answers on a second lighting
  zone, so effects now go there too, as they do on the Pro Click V2. Its lighting is still
  untested until a device test turns it red.
- **DeathAdder V2 Mini lighting.** Its third test report saw the light dim and turn red, so
  the popover now shows its lighting controls.
- **Test your mouse again after each update.** If your mouse still isn't fully supported,
  each new release asks you once to test it, since it may work better now. If you already
  sent a report, the ask says "test your mouse again". This starts after the first ask and
  its reminder. The popover card's Hide is now Not Now, which lasts until the next release,
  and so does Got It. "Don't ask for this mouse" still stops every ask for good, and a card
  that points at another connection now has "Don't Ask Again" too. If you hid the card in an
  earlier version, it stays off.
- **Pro Click V2 lighting effects.** Its owner says it has lights, but every light refuses
  brightness, so the app left lighting out. Now the popover shows its lighting effects the
  way it does for the Vertical Edition, with no brightness slider. Effects also go to a
  second lighting zone the mouse answers on. These effects are untested until a device test
  turns the mouse red. Run the test to help. A profile saved before this leaves the
  lighting as it is.
- **Naga Trinity lighting is hidden for now.** Two of three test reports saw no change,
  though the mouse accepted every write. The likely cause is its onboard profiles: the app
  writes to the first one, and the mouse may be using another. The lighting card comes back
  once a device test shows the light change.
- **The device test on a Naga Trinity now tests the profile in use.** The mouse keeps
  several onboard profiles, and the test always wrote to the first one. Two reports saw no
  lighting change, and a write to a profile that isn't in use may be why. The test's lighting
  and DPI steps now go to the active profile. The app's own settings don't change yet, until
  a report shows this was the cause.
- **Ornata V3 Tenkeyless tested.** Brightness and a static colour both worked in two reports,
  so its UNTESTED tag comes off.
- **The DPI button's write checks first.** On both mice, MacRazer reads the DPI button's entry
  before every write and writes nothing if it can't confirm the entry is the DPI button, or
  while the mouse is on an onboard profile other than 1, which the write doesn't reach. Over
  something saved there that it doesn't recognise, such as a macro from another app, it writes
  only DPI Cycle, the button's own function: the section offers that as Restore DPI Cycle, so
  the button is never stuck with it. It reads the entry back after, and says plainly if the
  mouse didn't take the change. The section is called DPI Button now, since DPI Cycle is also a
  choice in it.

### Fixed
- **Profiles icon on macOS 14.** The Profiles row in the popover had a blank icon on macOS 14,
  because its symbol is new in macOS 15. It now shows a similar older icon there.
- **The lighting effect shows as set after a relaunch.** A mouse set to Spectrum, say, showed
  Static in the app after a restart. MacRazer can't read the effect from the mouse, so it now
  remembers the effect and colour it last set on each mouse. It shows them again, and sends
  nothing.
- **No more "unknown subview" warning in the system log** when a window opens. The glass and
  tint behind each window now sit inside the window's own content, and so does the holiday
  background, instead of in the part of the window AppKit draws itself.
- **Windows open centred.** They were centred while still a sliver, before their content had
  given them a size, and then grew out to one side.

## [0.11.0] — 2026-11-28

### Added
- **Holiday decorations, Dec 1 to Jan 6.** The popover gets pine branches with twinkling
  lights, a little snow, a tree in the menu bar and a countdown to Christmas, with a star from
  Christmas Day and fireworks on New Year's Day. The first time the popover opens, a card offers
  to keep them or turn them off, and Settings › Appearance has a switch all season. Your own
  theme never changes underneath, and on Jan 7 everything goes back on its own. Reduce Motion
  and Low Power Mode keep it still.
  - **Catch Santa:** he peeks out of a card now and then. Click him for a point. Rudolph is
    worth two. Seven levels, each a little faster. In Settings it's elves, and now and then
    Little Krampus for three.
  - **Presents under the tree** on Dec 25 and 26: three for each person, opened in place with
    a shake and a little confetti. Socks, a banana, a lump of coal and more, with a rare golden
    mouse and a very rare golden chocolate. They wait, wrapped, on Christmas Eve.
  - **A Santa leaderboard**, if you join: pick a festive name (or shuffle for one) from the
    score line's link. The top ten and your own place, with everyone's presents. Opening the
    board only fetches it. Only players who join send anything about themselves: the name, the
    score, the catches and the presents, under a key made from this Mac that can't be matched
    with anything else. Leave any time, from the
    board or Settings › Privacy, and your row is deleted. A new board starts each December.
  - **An anonymous holiday count** for the reports page: whether the decorations are on, and
    whether they were kept or turned off. No ID for the Mac, like the daily mouse count.
- **Gesture mode for the extra buttons.** In Configure Buttons, choose Gesture… for a button,
  then hold it and move the mouse up, down, left or right to run a different action for each
  direction. Press and release without moving and its Click action runs. The defaults are
  Mission Control up, Launchpad down, the next Space left and the previous Space right, so
  the Spaces move the way a trackpad drags the desktop; Click is what the button did before.
  Each of the five slots takes any normal action: a shortcut preset, Launchpad, a recorded
  shortcut, a mouse click, a media key or None. A swipe fires once per hold, as soon
  as the movement along the stronger axis reaches 50 points. The pointer isn't frozen while
  you hold the button, and pointer drags are only watched while a button is a gesture.
- **Launchpad for any button.** It has no keyboard shortcut, so MacRazer opens the app itself.
  On macOS 26 that's Apps, which replaced Launchpad, and the menus call it Apps there. It's in
  every button's shortcut list, next to Mission Control and the Spaces, and it's the gesture's
  default for a swipe down.
- **A one-time check-up for a fully supported mouse.** After two days of using MacRazer with
  your mouse, it asks once whether you'd like to check that everything works on your Mac. The
  report helps catch anything a firmware update breaks. Anyone who updated from an earlier
  version isn't asked, and Settings › "Ask me to help test my mouse" turns it off.
- **A thank-you in Configure Buttons.** The first time a button you remapped does its new
  job, Configure Buttons shows a short note with a Leave a Tip button, once. Anyone who had
  mappings before this version doesn't see it.
- **An App Exposé ⌃↓ shortcut preset.** It's in the shortcut list of every button.
- **More mice from test reports.**
  - **Polling confirmed with the newer command** on the Viper 8KHz, both Basilisk V4 Pro
    links and the Mouse Dock Pro, which goes up to 8000 Hz.
  - **DeathAdder Essential (2018):** DPI and polling work, and its green light dims.
  - **Mamba Elite:** DPI and polling work. Lighting waits on a test.
  - **Basilisk Essential:** DPI, polling and lighting work.
  - **Naga Left Handed Edition:** DPI, polling and lighting all passed.
  - **Lancehead Tournament Edition:** lighting works now, side strips included, so the
    popover shows its lighting controls.
  - **Viper V4 Pro on the cable:** polling confirmed, up to 8000 Hz. Over the dongle the rate
    doesn't change yet, so the popover hides the picker there.
  - **Naga Classic Edition:** DPI, polling and lighting all passed. Thanks to spellbook.
  - **DeathAdder Elite:** lighting works now, so it's fully supported.
  - **DeathAdder V3** and the **Pro Click V2 Vertical Edition on its cable:** polling
    confirmed.
  - **DeathAdder Essential White Edition:** DPI and polling work, and its white light dims.
  - **Basilisk V3 Pro 35K Phantom Green Edition on its cable:** battery, DPI and polling
    work. Lighting waits on a test.
  - **Basilisk V3 Pro 35K over its dongle:** lighting works now, so the popover shows its
    lighting controls. On the cable it still waits on a clear result.
  - **Basilisk V3 35K:** DPI, polling and lighting all passed.
  - **Basilisk Ultimate on its cable:** lighting works now, and colours reach the side
    strips too, so the popover shows its lighting controls.
  - **Basilisk:** lighting works now, so it's fully supported.
  - **Mouse Dock V2 Pro** and the **Basilisk V4 HyperSpeed on its cable:** polling
    confirmed. The dock goes up to 8000 Hz.
  - **Orochi V2 on its other dongle:** battery, DPI and polling all passed.
  - **Mamba 2015 Wireless on its dock:** battery, charging, DPI and polling work. Its
    lighting needs older commands the app doesn't send yet.
  - **Mamba HyperFlux:** DPI, polling and lighting all passed. It runs on its mat's power,
    so the popover shows no battery.
- **Cynosa Lite tested.** It lost its UNTESTED tag after passing the lighting test.
- **Joro keyboard.** It gets its own lighting card, with brightness and a static colour
  tested. Before, the app took it for a mouse.

### Changed
- **A closed update card comes back after a week.** Closing the "Update available" card used
  to hide that version until a newer one came out or you checked by hand. Now the same version
  is offered again a week later. With automatic updates on, a version you closed the card for
  is never installed on its own: it waits for your click.
- **Two columns by default on a smaller screen.** On a screen under 1000 points tall, the
  popover now starts in two columns, so it stays on the screen with a few sections open. Your
  own pick in Settings › Appearance still wins.

### Fixed
- **The device test no longer asks which mouse is on the dock for a Mamba.** The Mamba
  HyperFlux and the Mamba Wireless on its dock each report as the mouse itself.
- **A remapped button is never left held down in an app.** A remapped button's release was
  swallowed whenever the button was still remapped, whatever had happened to its press. A
  press let through while the mouse was offline can bring the mapping back before the button
  is released, and the app that saw the press then kept the button held down. The other way
  round, remapping a button to None mid-press let a release through whose press no app had
  seen. Each release now goes the way its press went. So do the key repeats and release of
  the Basilisk V3 X's DPI button (F20), also when the event tap restarts while it is held.
- **Lists on the Buttons page are English on any Mac.** On a Mac set to another language, the
  notice about side buttons saved to other functions read "Back sends ⌃V y Forward sends ⌃C"
  in Spanish, and the note naming apps that may take a side button's clicks joined them the
  same way. The sentences around them are English, so the lists are now English too.
- **Battery history keeps a whole long charge.** It saved a reading every 4 seconds, even
  when nothing changed, and hit its limit after about a day of use. A long-lasting mouse lost
  the start of its charge from the usage chart and the estimate. A steady reading is now kept
  about once a minute, so the file is far smaller too.
- **Mouse Dock Pro: a mouse with lights put on after one without is found.** The dock now
  asks again every couple of minutes, so its lighting controls come back.
- **Test This Mouse: a zone left red no longer counts as put back.** And on mice with several
  lights, the test no longer copies the logo's effect onto every zone when it restores.
- **Test This Mouse: tilting the wheel left and right shows two chips.** Both tilts send the
  same input, so they shared one chip, and a person could answer that a button didn't show up.
- **Test This Mouse: no extra "Media key" chip.** Some mice send a blank input with every media
  key. It showed as a chip, and a report with it in could be turned down when sent.
- **The device test can now confirm lighting on mice without brightness.** The Pro Click V2
  Vertical Edition takes colours but has no brightness to dim. The test used to stop there and
  say it had no lights. Now it turns the mouse red and asks if you saw it.
- **The device test's dim reaches the underglow and side strips.** The red went to every
  light, but the dim only reached the logo and scroll wheel. On a Basilisk V3 Pro 35K the
  underglow stayed lit, so the dim looked like it failed. Now those lights dim too, and come
  back to their own brightness.
- **Test This Mouse puts your own colour back.** The lighting test used to end on the app's
  colour, so a mouse set to red elsewhere came back in MacRazer's colour. It now reads each
  zone's effect first and puts that back. A zone that doesn't say still gets the app's.
- **Mouse Dock Pro lighting follows the mouse on it.** The dock's lights are the docked
  mouse's lights. The app now asks that mouse which zones it has. A mouse without lights,
  like the Basilisk V4 HyperSpeed, no longer gets lighting controls that do nothing. Test
  This Mouse no longer fails such a dock at the first step.
- **Test This Mouse on single-axis mice.** The Basilisk Essential answers a DPI read with 0
  for the second axis, and the DPI test failed it even when the DPI took. On mice known to
  do that, a 0 there passes now.
- **A mouse another app holds says so.** Some apps that remap keys or mice take a mouse for
  themselves, and then MacRazer can't reach it. The popover only said Offline, and the device
  test said no mouse was connected. Both now say another app is using the mouse and name a
  few that can do it. Thanks to fortinmike for the log that showed it (#139).
- **Mission Control and the Space shortcuts open from a button.** A button set to Mission
  Control, Space Left or Space Right did nothing: macOS stores those shortcuts with the Fn
  flag a real arrow key carries, and MacRazer saved the arrow without it. The three are now
  saved with it, and a recorded shortcut keeps it too. A button set before this update works
  too, without setting it again: arrows, F-keys and keys like Home and End now always go out
  with the flags a real press carries.
- **Profiles and remaps no longer vanish after a restart.** A mouse still asleep when the
  Mac starts missed MacRazer's first read of its serial number, so the popover and Configure
  Buttons showed none of its profiles or remaps until MacRazer was reopened. It now uses the
  serial the mouse last had on that port, and asks again until the mouse answers.

## [0.10.0] — 2026-11-19

### Added
- **Reverse scrolling on Razer mice.** A switch under Settings › General reverses wheel
  and tilt scrolling on Razer mice while trackpads and other mice keep their directions.
  Off by default, saved once for the app, and active while MacRazer is running with
  Accessibility permission. The macOS Natural scrolling preference stays as set.
- **Reset side buttons saved in the mouse.** If Razer Synapse saved other functions to a
  Cobra HyperSpeed's side buttons (a keyboard shortcut, say), they never reach Configure
  Buttons as buttons. On Bluetooth the page now says what they send and offers Reset Side
  Buttons, which puts Back and Forward back in the mouse itself. No Windows needed.
- **Polling rate on the HyperPolling mice.** The Basilisk V4 Pro and V4 HyperSpeed, Viper
  V4 Pro, Viper 8KHz, DeathAdder V3 and both Mouse Docks refuse the classic polling command.
  They now get the newer one, so the polling picker shows on them. The 8000 Hz models offer
  2K, 4K and 8K too. Each change is read back, and the device test checks polling there as
  well, so a report can confirm it. The command comes from fn-milans's Basilisk V4 Pro work.
- **More mice from test reports.**
  - **Fully supported now:** the Basilisk V3 Pro on its cable and its dongle, the Viper V3
    Pro over its dongle, the DeathAdder V2 X HyperSpeed and the DeathAdder V2.
  - **Mouse Dock V2 Pro:** the mouse on it gets battery, DPI and lighting, as with the first
    Mouse Dock Pro. Thanks to cparedes.
  - **Pro Click V2 Vertical Edition over its dongle**, and the **Pro Click V2 on its cable**.
    Thanks to tekumara for the Vertical's cable tests. The Vertical's light takes effects but
    has no brightness, so a test of it no longer fails Identify.
  - **DeathAdder V3:** DPI works.
  - **Basilisk V3 Pro 35K over its dongle:** battery, DPI and polling work. **DeathAdder
    Elite:** DPI and polling work. Lighting waits on a test on both.
  - **Naga X** and **Mamba Tournament Edition:** DPI and polling work. Their lighting
    doesn't work yet.
  - **Viper Mini**, **Pro Click Mini over its dongle** and **DeathAdder V4 Pro on its
    cable:** fully supported. **DeathAdder V2 Pro on its cable:** lighting works now.
  - **DeathAdder V4 Pro over its dongle** and **Viper Mini Signature Edition on its cable:**
    fully supported. **Orochi 2013:** polling works now.
  - **Basilisk Ultimate on its cable**, the **Basilisk** and the **DeathAdder V2 Mini:**
    battery (where there is one), DPI and polling work. Their lighting waits on more tests.
- **Tested keyboards and mousepads.** The Ornata V3, Ornata V3 X, Goliathus Chroma,
  Goliathus Chroma Extended and Firefly V2 Pro lost their UNTESTED tag after passing the
  lighting test.
- **The device test finds buttons the Mac never hears.** Some buttons change DPI or the
  profile inside the mouse and send the Mac nothing. The button step now asks whether every
  button you pressed showed up, and watches the DPI and profile while you press them. A
  change with no press before it points at such a button, so a later version can remap it.
- **The device test looks for what can take your side buttons.** The button step and Review
  say when Razer Synapse or another Razer helper is running, or another app watches mouse
  buttons. The report names them too, and nothing else about your apps. A GitHub issue
  names only Razer's apps and counts the rest.
- **Record keyboard keys in the button step.** An opt-in checkbox also records ordinary key
  presses. It catches side buttons set to type a shortcut, like Ctrl+C. It hears your
  keyboard as well, so press only the mouse's buttons while it's on. It keeps each key and its
  modifiers, only while the step is open, and turning it off clears them. Keys alone don't
  pass the step, since they may come from the keyboard.
- **The Bluetooth test has a button step now.** Side buttons that go unheard over Bluetooth
  show up in its report.

### Fixed
- **Colours on mice that ignore the all-zones light.** Some mice say yes to a colour sent to
  every zone at once, then keep their old one. Device tests showed it on the Viper Ultimate,
  Basilisk Ultimate, Basilisk, DeathAdder V2 Mini and Basilisk V3 Pro 35K. Brightness still
  dimmed there. Effects now go to each lit zone too (logo, scroll wheel, side strips), as
  OpenRazer does. Other mice get the same single write as before. On the Viper Ultimate,
  whose lighting already shows, the logo now gets a second write. The others keep lighting
  hidden until a new device test shows colours land, and the test now sends its red to
  every zone too. The brightness slider dims those zones as well, so the side strips and
  underglow don't stay bright.
- **Older mice that went Offline a few seconds after plugging in.** A mouse MacRazer doesn't
  know yet, like the Lancehead Tournament Edition (#139), may want a different protocol id
  than the one the app guessed. It then never answered and showed as Offline. Now, when such
  a mouse stays silent, the app tries the other ids and the mouse's other interfaces, and
  keeps the one that answers. The Lancehead Tournament Edition also has its own entry now,
  and an owner's device test confirmed it: DPI and polling work. Lighting waits on a
  test that shows every zone.
- **The display sleeps again with MacRazer running.** macOS counts every battery read as
  user activity, so the poll kept the display awake. Now the poll stops after 30 seconds
  without keyboard or pointer input, and while the screen is asleep or locked. It starts
  again on the next input. Thanks to ccoddington for the measurements (#142).
- **Brightness on the Goliathus Chroma Extended.** It answers brightness on a different light
  than MacRazer used, so the slider did nothing.
- **250 Hz polling is read correctly.** A mouse left at 250 Hz showed no rate, and the device
  test couldn't put it back.
- **No brightness slider on the Pro Click V2 Vertical Edition.** Its light takes effects but
  has no brightness, so the slider only ever failed.
- **No cable test for the Mouse Docks.** The dock's cable is the mouse's own link, so the test
  stopped asking for it.

## [0.9.0] — 2026-11-08

### Added
- **Report an Issue.** A new item in the menu bar menu opens a short form: what went wrong,
  and optionally your name and an email for a reply. The app and mouse details go with it,
  and you see them before you send. Send emails it to the maintainer. Open GitHub issue is the
  public way, and leaves your name and email out (#123).
- **Crash reports.** If MacRazer quits unexpectedly, it offers to send the crash report next
  time it opens, and shows what's in it first. Nothing goes unless you press Send, and
  Settings › Helping out can turn the question off (#126).
- **Test the lighting on an untested keyboard or mousepad.** Its card in the popover now has a
  Test it button. The lights go dark, then red, then back to how they were, and you say what you
  saw. The result goes to us the same way a mouse test does, so the UNTESTED tag can come off.
- **Razer Basilisk Mobile, over its 2.4 GHz dongle.** Battery, DPI and its stages, polling rate
  and a static color with brightness all passed the device test. Its lighting has a color and off but no
  effects, so the popover offers just those two. The cable is recognised too, but nothing has been tested on
  it yet, so the app asks for a device test there. Thanks to @oss3 (#83).
- **Razer Pro Click V2 Vertical Edition, on its cable.** Battery and a static color work; DPI,
  polling, brightness and the other effects come from OpenRazer and haven't been confirmed on
  this mouse yet, so the app asks for a device test. Its HyperSpeed dongle isn't supported yet.
  Thanks to @k6n7frbrtc-hub (#35).
- **Six more mice from test reports.**
  - **Basilisk V2:** DPI, stages, polling and lighting all work.
  - **DeathAdder V3 Pro on its cable:** everything works. Its first dongle already did.
  - **Naga Hex V2:** DPI and polling work. Its lights use older commands MacRazer doesn't
    send yet, so they stay hidden. Thanks to foivos92.
  - **Basilisk Ultimate over its dongle** and **DeathAdder V2 Pro on its cable:** battery, DPI
    and polling work. Lighting didn't, so it stays hidden until a test shows it does.
  - **Basilisk V4 HyperSpeed over Bluetooth:** battery works. DPI and lighting haven't been
    tried there yet.

### Fixed
- **A "+" in a mouse's name or the version reached the server as a space.**

### Changed
- **Bigger buttons.** The polling rate, lighting effect, DPI stage and sleep timer choices are
  taller chips that are easier to hit (#124).
- **No more test prompts that can't be answered.** The Basilisk V4 HyperSpeed, Basilisk V4 Pro,
  Viper V4 Pro and Viper 8KHz refuse the polling command the test sends, so a test could only
  record the same refusal. Owners were still asked to run it, on each link. Now polling doesn't
  count as something a test could confirm there, so those mice stop asking. Their polling stays
  unverified until MacRazer learns the newer command.
- **HyperFlux V2 fully supported.** A second test report confirmed the lighting, the last
  thing it was missing, and showed charging on the mat working.
- **Closing the usage stats question isn't a no any more.** Before, closing the window (or the
  Updated window's card) without answering counted as no and it never asked again. Now
  nothing is sent, and it asks once more a week later, at the next quiet moment (or in the
  Updated window if an update comes first). Close it a second time and that's taken as no for
  good.
  Settings › Privacy can still turn sharing on whenever you like.
- **The anonymous count names every Razer mouse plugged in.** Before, only the mouse MacRazer
  was controlling went with it. Now a second mouse, or one whose dongle is plugged in while it
  sleeps, is counted too (up to four). One mouse on its cable with its dongle in still counts
  once. Usage stats, if you share them, name them the same way.
- **The anonymous count is sent again until the server says it has it.** A busy server used to
  answer the update check without recording the count, and the app took that as done.
- **Builds between releases say so.** A build made with `Scripts/build-app.sh` reports its
  version with `-dev` on the end, so the counts don't take it for someone on the release.
  Release builds come from `Scripts/release.sh` and are unchanged, and switching between the
  two doesn't open the Updated window.
- **The anonymous count waits for your answer.** While the question is about to show (up to an
  hour) or has just appeared (up to ten minutes), the day's count leaves out "not asked yet", so
  an app that answers a moment later isn't counted both ways.

## [0.8.0] — 2026-11-07

### Added
- **Edit DPI stages over the dongle or cable.** Click **Edit** on the DPI card, then
  click a stage to change it on the mouse itself, as you already could over Bluetooth.
  Right-clicking a stage still works too. The field takes numbers only, and each stage has to
  stay above the one before it and below the one after it. Before, the
  slider only set the current DPI, so a custom value showed up on the last chip and the stage
  you meant never changed. Clicking a stage chip now also makes it the mouse's active stage,
  so its DPI button carries on from there. It's offered on mice whose DPI is verified. Every
  change is read back, and the popover says so if the mouse didn't keep it.
- **Test prompts end sooner.** MacRazer now fetches the latest support list from
  reports.macrazer.com. When a test report confirms a feature after a release, you stop being
  asked to test it without waiting for the next update. The list can only drop a request,
  never add one, and it never changes how the app talks to your mouse. Nothing about you or your
  mice is sent with the request. Offline, the app uses its own list.
- **The test asks you to unplug extra devices.** With more than one Razer device that could
  be the mouse plugged in, like a charging dock next to its own dongle, the device test now
  names them, asks you to unplug all but the one you want to test, and says which one it will
  run on. Before, it quietly took whichever sat on the lower USB port, so a dock could get
  tested in place of the mouse. Keyboards and mousepads don't count.
- **The cable wins over the dongle.** With a mouse on its cable and its dongle still plugged
  in, MacRazer now uses the cable. It moves over once the cable answers, which can take a few
  seconds after you plug it in. Until then it stays on the dongle. Before, whichever sat on
  the lower USB port won.
- **The test asks which mouse is on a dock.** A dock or charging mat answers under its own
  name, whatever mouse is on it. On the Mouse Dock Pro, the HyperFlux V2 and other docks, the
  review now asks which mouse it is, and the report puts that first in the comment.
- **More mice from test reports.** The Pro Click on its cable and dongle, the Viper, the
  DeathAdder V3 Pro over either of its dongles, the Viper V3 Pro SE and the Naga V2
  HyperSpeed passed every check and are fully supported. The Viper 8KHz and the Basilisk V4
  Pro on its cable work for everything but the polling rate.
- **Orochi V2 on its dongle.** A test report passed battery, DPI, stages and polling, so it's
  fully supported. It runs on an AA or AAA cell, so it never asks for a cable test.
- **Basilisk V3 Pro 35K over Bluetooth.** MacRazer now knows it there and shows its battery
  and DPI stages. Nobody has changed DPI or lighting over Bluetooth on it yet, so the stages
  only show, and the mouse's DPI button still switches them. For everything else, use its
  cable. The test prompt asks for a cable test, since the Bluetooth test only reads.
- **Naga Pro on its cable.** A test report passed battery, DPI, stages, polling and lighting,
  so it's fully supported on both the cable and the dongle, and it stops asking for a cable
  test.
- **A tip button after the test.** Once your report is sent, the thank-you screen has a
  "Leave a tip" button next to Done. It opens MacRazer's Ko-fi page. Nothing changes if you
  don't use it.

### Changed
- **A roomier popover.** It's 380 pt wide now, or 760 pt in two columns. The lighting
  effect tabs, the DPI stage chips and the notes under them have more space, and so do the
  keyboard and mousepad cards. The colour wheel is bigger too.
- **Bigger buttons in the device test.** The buttons along the bottom of every test screen
  are taller and easier to hit.
- **The device test knows what your mouse doesn't have.** On a wired-only mouse the
  battery step now says it has no battery, and on a mouse without lights the lighting step
  says so. Click Next to go on. Nothing is sent to the mouse for those steps, and the report
  lists them as not on this mouse.
- **The mouse model count now catches every Mac.** It used to go with the update check, which
  runs at launch before the app has found the mouse, and then only every few hours. So about
  half the mice in use were never counted. Now the app sends the connected model as soon as it
  finds the mouse, once a day per model, and tries again every 15 minutes if that fails. It
  stays anonymous, with nothing that identifies your Mac, and it's always on now: the "Count
  my mouse model" switch in Settings › Privacy is gone.
- **The anonymous count now includes your usage stats answer.** Once a day it says whether
  you share usage stats, said no, or haven't been asked. When the answer changes it also says
  how: yes or no when asked, turned off (Delete My Data included), or turned back on. It goes
  with the mouse count, with nothing that identifies your Mac, so I can see how many people
  turn sharing off and how many come back.
- **Four more mice are fully verified.** Test reports confirmed what was still missing on the
  Basilisk X HyperSpeed, DeathAdder V2 Pro and DeathAdder V3 HyperSpeed (over the dongle) and
  the Viper Ultimate on its cable. MacRazer stops asking about what was confirmed. The
  DeathAdder V2 Pro still asks once for a test on its cable, which nobody has reported yet.
- **DeathAdder V3 HyperSpeed on its cable.** Two test reports passed battery, DPI, stages and
  polling, so it's fully supported on both the cable and the dongle, and it stops asking for
  a cable test.
- **HyperFlux V2.** The charging mat passes commands to the mouse on it, and a test report
  passed battery, DPI, stages and polling through it. Lighting answered but wasn't confirmed,
  so the test still asks about that.

## [0.7.0] — 2026-11-03

### Added
- **Sliders follow the scroll wheel.** Scroll over any slider in the popover (DPI, brightness,
  wave speed, sleep timer) to move it: up raises the value, whatever your natural-scrolling
  setting. Each wheel notch moves 1% of the slider (250 for DPI, 15 seconds for the sleep
  timer), and the change goes to the mouse or keyboard once you stop scrolling.
- **Wave speed.** Picking Wave shows a speed slider, from slow to fast, for the mouse, a
  keyboard and a mousepad alike. The speed is kept for the next time you pick Wave, saved in
  profiles, and carried over when an accessory follows the mouse.
- **Lighting for Razer keyboards and mousepads next to the mouse.** Each one plugged in gets
  its own card in the popover, grouped in an "Other Razer devices" panel. A card is one line with its colour
  and effect. Click it to open its colour, effect and brightness. Turn on "Follow mouse" in a
  card to keep that device the same as the mouse. While Razer Synapse runs, Synapse keeps each
  device's colours unless you turn on "Use MacRazer" in its card. The colour page names the
  device it's setting. Tested on the Cynosa Chroma keyboard and the Firefly V2 mousepad
  (static colour and brightness; its other effects are untested and the card says so). The
  Cynosa Chroma Pro, Cynosa Lite, Ornata V3 family, Firefly V2 Pro and Goliathus Chroma pads
  use the same commands but are untested. Lighting only: no keys, macros or per-key colour.
- **MacRazer asks for help when it meets a mouse it doesn't fully support.** A small window
  offers the short device test, which shows us what the mouse can do so a later release can
  support it. It asks once, reminds you once a week later, and stops for good after a report
  or "Don't ask for this mouse". A card in the popover offers the same test until then. Turn it
  off in Settings › General › Ask me to help test my mouse. A partly verified mouse is asked
  about just what's missing, and one verified on its dongle but not on its cable or Bluetooth
  (or the other way round) gets a note saying which connection still needs a test.
- **A device test for a mouse on Bluetooth.** The full test needs the dongle or a cable. A
  mouse on Bluetooth now gets a shorter test that only reads: which Bluetooth services it
  has, its battery, and which of Razer's commands it answers there. Start it with **Bluetooth
  test** in the test window. The full test also asks, read-only, which other features the
  mouse has (scroll wheel settings, onboard profiles, its button table, every lighting zone),
  so a new mouse can be added from one report.
- **The device test knows what's already verified.** On a fully supported mouse it says no
  test is needed. On a partly supported one it lists what works and offers to test only
  what's missing. Both name the mouse's other connections that still need a report.
  Skipping a step we still need data for asks first, in case you can run it after all. If
  the mouse doesn't have that feature, running the step records that too.
- **Sixteen more mice from your reports.** DeathAdder Essential, Naga Trinity, Naga V2 Pro
  and Naga V3 Pro on their cables, Pro Click V2 and Viper V3 HyperSpeed are fully
  supported. Basilisk V3 Pro 35K, Basilisk V4 HyperSpeed on its cable, Basilisk V4 Pro,
  DeathAdder V2 Pro, DeathAdder V3 HyperSpeed, Mouse Dock Pro, Naga Chroma, Taipan and
  Viper V4 Pro (cable and dongle) are partly supported. The DeathAdder Essential's light is green only,
  so its Lighting card shows just the brightness slider.
- **The Basilisk V3 is verified.** It was listed from a user saying it works. Now a full test
  confirms DPI, DPI stages, polling, lighting and brightness, and the brightness slider dims
  the scroll wheel along with the logo.
- **Configure Buttons names apps that take button clicks.** Mouse apps like Mac Mouse Fix,
  SteerMouse or BetterMouse can catch a side button's clicks before MacRazer sees them, and
  then the button never shows up for remapping. Until a side button gets through, the page
  now names any such app that's running, so you know which one to quit.
- **Breathing lighting.** The Lighting card has a new Breathing effect. The lights fade in
  and out in the colour you pick from the swatches or the colour wheel. It works over USB and
  the 2.4 GHz dongle. A Razer keyboard gets it too, but that is untested. Over Bluetooth only
  a static colour is available, as before. From the command line, `rgb breathing` also takes two colours, or none
  for random ones.

### Changed
- **A two-column popover.** With a keyboard or mousepad connected, the popover switches to two
  columns: battery and DPI on the left, the mouse's settings on the right, and the other
  devices under the left column. It is about half as tall, so it fits under the menu bar on a
  13-inch screen. With only the mouse it stays one column, unless you turn on Settings ›
  Appearance › Two-column popover.
- **Settings has a new layout.** A wider window with a sidebar for General, Privacy,
  Appearance and Updates, so it no longer runs off the bottom of a small screen. Each setting
  has an icon, and the version and update status sit at the bottom of the sidebar.
- **The glass effect is off by default.** The popover and windows start with a solid
  background, which is easier to read. Turn it back on in Settings › Appearance › Glass effect.
  If you never changed the switch, you'll see the solid look after updating.

### Fixed
- **No polling picker that can't work.** The Basilisk V4 models, the Mouse Dock Pro and the
  Viper V4 Pro refuse the usual polling rate command, so the picker always failed on them. It
  is hidden there until the newer command is added. Their profiles also apply again, instead
  of failing on the polling rate.
- **A Razer keyboard or mousepad is no longer taken for a mouse.** With no mouse plugged in,
  the app could open a Razer keyboard or a Firefly mousepad and show it as the mouse. It now
  skips keyboards, keypads, mousepads and other products that are never mice. The same now
  goes for a Razer keyboard on Bluetooth.
- **An unplugged keyboard or mousepad leaves the popover.** Its card could stay behind after
  you unplugged it, because the app looked again before macOS had finished removing it.
- **Bluetooth test reports are more accurate.** When Bluetooth was off or not allowed, a
  report said the mouse had no Razer service at all. It now says the test couldn't connect.
  The Bluetooth step shows the same battery level the report sends, and a mouse that drops
  off during the test says so straight away.
- **Less background work.** The app's timers now let macOS group their wakeups with other
  apps', which saves a little battery, and the device test window no longer scans for
  devices every time it redraws.
- **Plugging in your mouse now switches to it.** If the app had opened some other Razer device
  first, it kept that one until you relaunched or unplugged it. Now a mouse it knows takes over
  as soon as it is plugged in.
- **Device test reports name the device that was tested.** A report could list another
  plugged-in device's interface as the one in use.

## [0.6.1] — 2026-10-29

### Changed
- **The update check now says which mouse model is connected.** Nothing in it identifies
  your Mac, and it lets me see which mice people use without asking everyone to share stats. Turn it off in Settings › Privacy › Count my mouse model.
  The detailed usage stats still only go if you say yes.

## [0.6.0] — 2026-10-29

### Changed
- **The popover follows your Mac's light or dark mode.** It used to be dark all the time. On a
  light Mac it is now light glass, with a darker green for text so it stays readable. Settings,
  About and the other windows follow too, with the same glass or solid background. Selected chips now use dark text on the green
  instead of white, which was hard to read. If you liked it dark, pick Dark in Settings ›
  Appearance.

- **Green buttons have dark text.** Install Now, Send Report, Grant, Relaunch and the update
  buttons used white on the green, which was hard to read. They now use the same dark text as
  the selected chips. The main button in Settings, About and the device test was system blue;
  it is green now too.

- **The popover is shorter: settings below DPI collapse.** Polling rate, Lighting, Power
  Management, Buttons and Profiles are now compact cards of one row each, each showing
  its current value ("1000 Hz", "Static · 80%", the active profile). Click a row to open its
  controls in place; open as many as you like, and the popover remembers which. Battery and DPI
  stay open at the top, since they're what you check most. The battery and lighting tips now
  appear only inside their open section, not on the main page all the time.

- **The popover behaves more like a native Mac panel.** Esc on a sub-page (Colour, Buttons,
  Battery Usage, Profiles, What's New) now goes back one level instead of closing the whole
  popover, and every sub-page uses the same Back button, What's New included. ⌘R refreshes and
  ⌘, opens Settings, matching the right-click menu. Chips and rows highlight on hover, the
  colour swatches are real buttons with names, and the icon-only buttons have VoiceOver labels
  and tooltips. A DPI chip that can be edited says so in its tooltip, since the editor is only
  reachable by right-click. The sleep timer reads "5 min" instead of "5m 00s".
  With no mouse plugged in, the popover shows one card explaining how to connect and a
  "Look Again" button, instead of a column of greyed-out controls for a mouse that isn't there.

- **Updates are found within hours, not a day.** The app used to ask GitHub once a day. Now
 it asks every time it starts, and again whenever its last answer is more than three hours
 old. A Mac that slept longer than that asks as soon as it wakes. If the network isn't back
 yet, it asks again the moment a connection appears, instead of waiting for the next
 round. Opening the popover also asks, if a check is due.

- **Update checks and downloads are counted.** The update check now goes through my server
 first, which passes on GitHub's answer and counts how many copies are in use each day, by app
 version. Downloads from the website's buttons and the app's updater pass through it too on
 their way to GitHub, counted per day and country. Only the app version is sent. The server
 keeps a scrambled form of the IP address that changes every day (every month for the monthly
 count), so no Mac can be named or followed over time. If the server doesn't answer, the app
 asks GitHub directly, so this can never stop an update. Builds made from the source without
 the server's address ask GitHub only, as before.

- **The CLI probes run on shared code.** `battery`, `dpi`, `stages`, `poll`, `brightness` and
 `rgb` now go through `DeviceProbe`, which the coming in-app device test will use too, so what
 a contributor pastes from a terminal and what the app reports can't describe different
 commands. The output is unchanged: each command was run against a Cobra HyperSpeed before and
 after, including writing DPI, polling rate and brightness back to their current values, and
 printed the same lines. `DeviceProbeTests` cover what each probe sends, in what order, and how
 it reads the answers, using a fake mouse instead of hardware.

### Added
- **Runs on Intel Macs.** The app is now a universal build, native on both Apple Silicon and
 Intel. It still needs macOS 14 or later.

- **Optional usage stats, off until you say yes.** MacRazer asks once whether you'd like to
  share your mouse model, the app and macOS versions, and a scrambled ID so each Mac counts
  once. New installs get a small window after setup. If you're updating, it's a card in the
  Updated window. Say no, or just close it, and it never asks again. Nothing is sent before
  you agree. It tells me which mice people use, so I know what to support next.
  Settings › Privacy turns it off, shows the exact data that's sent, and has Delete My Data.
  That removes your Mac's ID from the server straight away. The anonymous counts stay.

- **Settings › Appearance.** Choose the theme for the popover and the app's windows: System
  (the default), Dark, Light or Razer Green, a dark look with a faint green tint. The popover
  also gets a thin green edge. Turn off "Glass effect"
  for a solid background instead of the see-through one. It's easier to read over busy windows.
  Changes apply straight away, even with the popover open.

- **The Cobra HyperSpeed works over Bluetooth.** Battery, DPI, brightness and lighting
 colour all work with the mouse in Bluetooth mode, so you no longer need the dongle or a
 cable. The battery history carries over too, because the mouse reports the same serial on
 both links. Polling rate, lighting effects other than a static colour, custom DPI values
 and profiles still need the dongle or a cable, so the popover hides them on Bluetooth. The
 app asks for Bluetooth access the first time it finds the mouse there. If the dongle stays
 plugged in while the mouse is on Bluetooth, the app uses Bluetooth. A cable still wins,
 since it can do more. The Bluetooth protocol was worked out by
 [@ungrav](https://github.com/ungrav) in #32.

- **The Basilisk V3 X HyperSpeed works over Bluetooth too.** Battery, DPI stages, brightness
 and a static lighting colour work in Bluetooth mode. You can also edit each DPI stage
 (right-click a DPI chip), set how long the mouse waits before it sleeps, and reassign its
 DPI button to a mouse button, a keyboard shortcut or a media key. Media keys and other
 actions only the app can perform need MacRazer running, and they use F20 as the signal,
 so F20 from a keyboard is taken over while one is set. Choose "DPI Cycle (default)" to
 give the button back. Contributed by [@ungrav](https://github.com/ungrav) in #32.

- **The last battery reading stays visible while the mouse is away.** When the mouse is
 asleep, switched off or out of range, the popover keeps showing its last percentage and
 estimate, with how long ago it was read, for example "~1d 15h left · 2 min ago". Each mouse
 keeps its own. Contributed by [@ungrav](https://github.com/ungrav) in #42.

- **The connect and disconnect sounds can be turned off.** Settings → General → Connection
 sounds. Contributed by [@ungrav](https://github.com/ungrav) in #43.

- **Test your mouse from the app.** Right-click the menu bar icon and choose "Help Support
 This Mouse…". A mouse that's already verified shows "Test This Mouse…" instead. The test
 takes a couple of minutes. It finds which transaction ids the mouse answers to, reads the
 battery and firmware, and changes DPI, polling rate and lighting for a moment. It also
 listens for the side buttons. Everything it changes goes back before the next step, and
 quitting waits for a step to finish. Every step can be skipped. At the end, **Send** emails
 the report to the maintainer, with an optional comment, a name to credit, and an address for a
 reply. You can also copy it or open a GitHub issue with it, which leave the address out. If
 your mouse is already fully supported, a sent report confirms it on your firmware. The
 report never includes the mouse's serial number. The test needs the dongle or a cable,
 even on a mouse that also works over Bluetooth. If Input Monitoring isn't granted yet, the
 test asks for it first. A mouse the app doesn't know yet also gets a "Help test it" link in
 the popover.

- **DPI stages have their own colours.** Each stage chip gets a hue (red, green, blue, cyan,
  yellow, then round again), so stages are easier to tell apart at a glance. The active stage is
  a solid fill, the others an outline. Thanks @ungrav.

- **Two new CLI commands for contributors.** `discover` shows which transaction ids a mouse
 answers to, and `devicetest` runs the whole test without the window and prints the report.

- **A window confirms an update worked.** After "Update & Restart", the first launch on the
 new version opens a window saying it updated successfully, with the release notes for
 everything you gained. Closing it clears the "Updated to …" card in the popover too, so the
 news isn't repeated. After an automatic install it comes to the front without taking your
 keyboard focus.

### Fixed
- **The add-profile plus button works anywhere in its circle.** Only the plus sign itself took
  the click. The rest of the circle did nothing.

## [0.5.0] — 2026-09-23

### Changed
- **A mouse that comes back is noticed as soon as you move it, and one that goes away in
 about five seconds instead of twenty.** Unplugging a dongle or cable was always instant,
 because macOS says so. A
 wireless mouse switched off or asleep is different: the dongle stays plugged in and answers
 on the mouse's behalf, and nothing tells the app when the mouse returns. It was found by the
 next battery check, which deliberately slows down while the mouse is away, so it could be up
 to half a minute.

 The app now listens for the mouse's own movements while it reads offline. That is the one
 thing macOS does report, and the first movement after waking sends the app straight to the
 mouse. Listening stops as soon as the mouse is back, because a mouse in use sends over a
 hundred reports a second and waking for each of them would cost more than the checks this
 saves. It needs Input Monitoring, which the app already asks for; without it, checks still
 find the mouse, just more slowly.

 Going the other way there is no signal at all: a mouse switched off leaves every one of its
 dongle's interfaces in place, so the only way to find out is to ask it. Two things were
 costing time. A failed read waited four seconds for the second read that confirms it, which
 is now half a second: one failure never means offline on its own, since the wireless link
 drops the odd read, but until the second agrees the app still shows the mouse as connected
 with its remaps live. And the app asked the mouse how it was doing every fifteen seconds, so
 switching one off could go unnoticed for that long. While you are using the pointer it now
 asks every four seconds, going back to fifteen once you leave the machine, which is checked
 with a single question to the window server rather than by watching what you do.

 The app also checks the mouse as soon as the Mac wakes, which is where a mouse most often
 disappears.

- **Less background work while the mouse is asleep, off or unplugged.** The app checked
 on an unreachable mouse every 4 seconds for as long as it stayed unreachable, which is
 overnight for a mouse left to sleep. That's about 21,600 wake-ups and USB round trips a day.
 Each one also reopened the device, asked the mouse for its serial number again and scanned
 every mouse on the system for a Bluetooth Razer. It now checks every 4 seconds for the first
 minute, then every 15, the same as for a mouse that's working. With nothing plugged in it
 checks every two minutes, since plugging something in is reported the moment it happens.
 A sleeping mouse keeps its connection open instead of being reopened on every check, and
 its serial number is remembered until something is plugged in or out.

 A woken mouse is noticed sooner, too. Its button remaps are paused while it reads offline,
 so pressing a remapped button now checks straight away, and the mapping is back for the next
 press. Opening the popover checks straight away as well.

 Battery history is written less often. The learned discharge rate was saved to the
 preferences file on every 15-second poll, and the history file, which grows to several
 hundred kilobytes over a long charge, was rewritten in full every 30 seconds. Both are now
 written together every five minutes, and on quit, when the Mac goes to sleep and when the
 mouse changes. The discharge fit is also computed once per poll instead of twice.

 New tests cover the back-off, including a mouse that keeps refusing the battery read and a
 replug after a long absence, the history and learned-rate writes, the order a history is
 handed over in when the mouse changes, and a remapped press asking for a check. Six of them
 were checked by breaking the code they cover and watching them fail.

- **"What's new" covers every release you skipped, not just the newest one.** The app asked
 GitHub for `releases/latest` and showed that one body whatever version you were on, so
 someone going from 0.3.0 straight to 0.4.1 was shown 0.4.1's notes alone. Those open by
 describing a bug in 0.4.0 that they never ran, and say nothing about the four mice and the
 features they had just gained. A release is not the unit anyone cares about; the span
 between two versions is. The update card now shows everything newer than what you are
 running, and after installing, everything from the version you were on up to the one you are
 on now, each under its own version heading. The download is now fetched from that exact
 release rather than whatever GitHub marks as latest, so the version the card announces is
 the version that installs.

 The rules are in `ReleaseSpan` with twelve tests: what you would gain, what you just gained,
 a downgrade, a first install with nothing recorded, and prereleases and drafts staying out of
 both. `releases/latest` applied those last two on GitHub's side, so asking for the list means
 applying them here.

 The request grows from about two kilobytes to sixty-five, once a day, and the cache is capped
 at six releases because it lives in the preferences file that is read at every launch. The
 single-body cache older versions wrote is still read, so the first launch after upgrading has
 something to show rather than waiting for a check.

### Fixed
- **MacRazer no longer burns 50-100% of a CPU core while it sits in the menu bar** (#25).
 Since 0.3.0 the app watched the menu bar's light or dark appearance so it could recolour the
 charging icon. Every time that fired, it set the status item's image again. Setting the image
 makes macOS redraw the menu bar icon, and that redraw reports an appearance change even when
 nothing changed. So the two kept triggering each other, forever, whether the mouse was
 charging or not. On the machine it was reproduced on, 0.4.1 sat around 50% and peaked over 70%.

 The charging icon now picks its colours each time it's drawn, from the menu bar it's being
 drawn on, so nothing has to watch the appearance at all. Both icons are drawn once and
 reused. The fixed build idles at 0%.

 `MenuBarIconTests` render the real icon under light, dark, vibrant and high-contrast menu
 bars and check its pixels, including one image switching between them. Resolving the colours
 once, the old way, fails both colour tests.

- **Buttons in the popover no longer wait a beat before responding.** Two causes, reported as
 one symptom. The popover was shown with `makeKey()` but without `NSApp.activate`, which every
 other window in the app already does: this app has no Dock icon, so clicking the menu bar item
 does not make it the active application, and a control in an inactive app's window does not
 respond to the first click the way it looks like it should. Activating takes keyboard focus
 from the app you were in, so closing the popover now hands it back, unless the close was on
 the way to one of MacRazer's windows or you closed it by clicking into another app.

 Separately, everything the app says to the mouse goes through one serial queue, in order.
 That is right for a device that answers one command at a time, but opening the popover alone
 issues six round-trips, each with a receiver wait, so dragging the DPI slider a moment later
 sat behind work nobody asked for. Taps now announce themselves before they reach the queue,
 and the settings read stands down between round-trips when one is waiting. Whatever it skips
 is read again two seconds later, which costs less than a slider that does nothing. The
 battery read is left alone deliberately: it is shorter, and abandoning it half way would feed
 a partial reading to the low-battery and charging logic.

## [0.4.1] — 2026-09-11

### Changed
- **`UpdateChecker` takes the defaults store it reads.** Every decision in it is a pure
 function with tests, and both bugs this feature shipped were in the wiring between those
 functions and the keys: an announcement held only in memory, then notes read from a cache
 written by a version that had no such key. Neither could be stated as a test while the store
 was `UserDefaults.standard`. Six tests now cover that wiring, including both bugs, and each
 was checked by reverting the fix to confirm the test fails without it.

### Fixed
- **"What's new" was empty for everyone upgrading to 0.4.0.** The notes are read from a cache
 the previous version fills, and 0.3.0 had no such cache: it predates the feature. So the
 release that introduced "What's new" showed its "Updated to 0.4.0" card with nothing to
 open, and the daily check throttle meant it stayed that way for up to a day, because the
 old version had checked minutes earlier. A version change with no notes for it now beats the
 throttle, which is the one case where the cache is known to be stale rather than merely old.
 It fills itself on that check, so this does not turn a version change into an unthrottled
 app, and the attempt is recorded so a release published with no body is not refetched at
 every launch.

- **Links in release notes are links again.** The parser reduced `[text](url)` to its text
 before storing it, so a body that linked anywhere reached the popover as bare words with no
 way to follow them. Items keep their markdown now and the page renders it, which also means
 bold inside a sentence shows as bold rather than being flattened.

## [0.4.0] — 2026-09-11

### Changed
- **CONTRIBUTING says how to verify a device, not just how to add one.** Two contributors this
 month worked out the right evidence to gather by being asked for it in review, one of them
 over four rounds. The section now says to paste the raw probe output rather than summarise
 it, points at OpenRazer for the protocol values instead of another entry (copying those was
 the most-corrected mistake in both PRs), explains that `hasBattery` means the mouse *reports*
 a level rather than has one, and flags the `brightness` sweep as the probe people skip and
 the one that matters most — a wrong LED id does not error, the slider just stops working,
 which is exactly how that bug reached a release.

- **The supported-mice tables say what was actually verified, and by whom.** README, the site
 and `DOCUMENTATION.md` listed nine devices while the registry carried twelve, and the three
 tiers ("Tested, works best" / "user-reported" / "not verified") gave the same label to the
 development mouse and to a model one contributor ran once. The tables now name the commands
 each mouse has been probed with and credit whoever ran them, so "verified" means someone
 posted the output rather than that a protocol table says it should work. Unverified rows say
 so plainly, with a note that an unverified mouse is not a broken one.

### Fixed
- **The site footer links wrap instead of running off the side of a phone.** `.footer-links`
 was a flex row with no `flex-wrap`, so on a 375px screen the last two links were simply cut
 off at the edge. Long-standing, and easy to miss on a desktop browser.

- **The footer no longer ends flush against its last element.** The space under it was a
 bottom margin on the last child, and the footer has no bottom padding or border of its own,
 so that margin collapsed straight out and the background stopped dead at the element. It is
 padding on the footer now, where it cannot collapse.
- **The changelog can no longer accumulate duplicate headings unnoticed.** Two branches each
 adding a `### Fixed` under `[Unreleased]` merge cleanly — git appends, nothing conflicts, and
 nobody spots it in a diff. It happened three times across one stack, and then again in the PR
 that folded those three: the fold ran, and the entry describing it was prepended above the
 section it had just merged. `Tests/Scripts/changelog-test.sh` now checks the structure on
 every PR, so the fix is a check rather than a habit.
- The changelog no longer carries duplicate `### Added` / `### Fixed` headings under a single
 release. Three stacked branches each grew their own section under `[Unreleased]`, and merging
 them through GitHub appended rather than folded — so `[0.3.0]` shipped with two `### Added`
 blocks, in the section the release notes link to. Both are folded, with every entry kept.
- The site's four description fields (meta, Open Graph, Twitter, structured data) still
 described a 0.2.x app. They now mention that it starts at login and installs its own updates
 — the two things 0.3.0 added that a reader deciding whether to download would care about.

- **The brightness LED id can no longer be forgotten.** `setBrightness`/`getBrightness` still
 defaulted `led:` to the Cobra family's `LOGO_LED` — which is precisely the bug the per-model
 registry field was added to fix, and it failed silently: the mouse answers FAILURE, nothing
 surfaces, the slider just does nothing. Every call site already passed the id explicitly, so
 the parameter is now required and the next one can't reproduce it without a compiler error.
- The `brightness` probe no longer retries a refusal. A FAILURE for a given model and LED is
 deterministic, so `sendWithRetry` was asking three times 150ms apart — on a model where three
 of four groups refuse, nine round trips and most of a second of backoff in a diagnostic whose
 whole job is to report which group answered.
- The probe's error message said "probe failed" for what can only be a failed *write*: the
 sweep handles its own refusals per LED, so the outer catch is reachable only by the optional
 SET.
- `ZERO_LED` is a named constant alongside the other three, rather than a bare `0x00` in the
 middle of a list of names.
- The Basilisk V3 X entry no longer claims its 18000 DPI ceiling was hardware-verified — that
 figure is the vendor spec, and the reporter exercised DPI at 6400. Everything else in the
 entry was measured on a device.

- **The brightness slider now works on mice whose only lit zone is the scroll wheel.** The LED
 group for brightness was hardcoded to `LOGO_LED`, which the Basilisk V3 X HyperSpeed answers
 with FAILURE (`0x03`), so dragging the slider silently did nothing on it. Effects and
 brightness live on different LED groups, and which group answers varies per model, so the id
 is now a per-model registry field defaulting to the Cobra family's `LOGO_LED` — an unknown
 mouse behaves exactly as before.
- **The `brightness` CLI probe no longer stops at the first LED group that refuses.** It exists
 to discover which group a new model answers on, but a `LOGO_LED` refusal threw before the
 sweep started — precisely the case it was written for. It now reports LOGO, SCROLL, ZERO and
 BACKLIGHT individually, so a new model's brightness LED can be found in one run.

### Added
- **Razer Orochi 2013 and Razer Viper Ultimate support**, contributed by @raphaelchenouard
 (#6). The Viper Ultimate answers on transaction id `0xff` and reports battery, lighting and
 DPI up to 20000 over its dongle. The Orochi 2013 has no battery and no lighting, so it gets
 DPI and polling rate only. Neither is hardware-verified here, so both are listed as
 user-reported.
- **A "For developers" section in the About window**, saying MacRazer was built with
 Hiveship, with a button to go there. In About rather than the popover: the popover is what
 you open daily to read a battery percentage, and nothing permanent there stays subtle past
 the third time you see it.

- **The app and the site read like a person wrote them.** The copy had picked up the house
 style of an AI: em dashes everywhere, clauses stacked three deep, semicolons joining
 sentences that wanted to be two. Swept through every string a user sees, in the popover,
 Settings, permissions, profiles, remapping, the low-battery notification and the update
 errors, and through the prose on all four site pages. Same facts throughout, including the
 trademark and licence wording, which are left exactly as they were: "used here only to
 describe compatibility" is the conventional descriptive-use formulation and the reason this
 app may show Razer's marks at all. `release-notes.sh --check` now
 refuses a draft containing an em dash, so release bodies stay that way without anyone having
 to remember. Contributor-facing text is left alone: code comments, CLI diagnostics and the
 page titles search engines have already indexed.

- **A "Built with Hiveship" card in the site footer**, with the Hiveship mark, on all four
 pages, plus a line in the README alongside the one in the About window. The mark is a 901
 byte SVG copied into `docs/assets/` rather than hotlinked, so the site stays self-contained
 and doesn't reach out to another origin on every page load.

- **The About preview renders real buttons.** `render-about` went through `ImageRenderer`,
 which draws every native control as a placeholder — and that window is mostly buttons and
 links, so the preview could not show the one thing it exists to check. It uses the hosted
 path now, sized from the view's own `fittingSize`.
- **The "What's new" summary survives a line wrap.** Every source line above the first
 heading became its own paragraph, so a summary hard-wrapped across two lines — the house
 style in every markdown file here, and what the drafted template itself does — showed a
 blank line through the middle of a sentence.

- **Releases come with a drafted body, and it credits contributors.** The release body is not
 cosmetic any more — the app fetches it and builds the "What's new" page from it — so a
 release published without one makes that page quietly not appear, and a release that forgets
 a contributor forgets them in the place users actually read. `release.sh` now drafts
 `dist/RELEASE_NOTES-<version>.md` from the changelog section it just promoted, with a Thanks
 section built from the merge commits: handle, PR title and number, the maintainer's own
 merges left out. Squash-merged PRs leave no merge commit to read, so those authors are
 reported on stderr to be added by hand rather than silently dropped. `--check` refuses a
 draft still carrying its `TODO:` placeholder, since that would become the release's first
 paragraph. The entries come out verbatim: the script drafts the mechanical parts and leaves
 the writing alone.
- **A release notes page on the site**, linked from the nav and the footer of every page.
 Every version and what was in it, built from the same GitHub release bodies the app shows,
 with the install instructions dropped by the same rule the app uses — someone reading this
 has plainly managed it. It fetches at page load rather than being generated, so a release
 appears on the site without the site being touched; if the API is unreachable it says so and
 points at GitHub instead of sitting on "Loading…". The markdown is turned into DOM nodes
 rather than HTML strings, so nothing in a release body can become markup on the page.

- **The release notes outlive the update.** They were reachable from one place, the update
 card, which disappears the moment you are on the new version — so the notes went with it,
 and with "Install updates automatically" on you never saw the card in the first place. That
 setting could take you from 0.3.0 to 0.3.2 without a word about any of it. The first launch
 on a new version now shows a dismissible **"Updated to 0.3.1"** card in the popover with the
 same "What's new" row, and the About window keeps a **"What's new in 0.3.1"** link under the
 version for afterwards. Neither fetches anything: the check that found the release already
 cached its body, and after the install that release is the one running. The notes are shown
 only when the cache is demonstrably about the version running, and a first install is not
 an update — "Updated to 0.3.1" on a first launch would simply be false. The upgrade *to*
 this release is the awkward case: the version before it never recorded one, so it looks
 exactly like a first install. Evidence that MacRazer has run here before — the update
 check's date, or the login-item default — tells them apart, so the release that introduces
 the card is not the one release that never shows it. It is written down rather than only
 held in memory: the card waits for the popover to be opened, which for a menu bar app can be
 days, and a reboot in between must not swallow it.

- **The update card says what's in the update.** It offered "Update & Restart" and nothing
 about why you would want to — you were being asked to replace your app on no information,
 which is the thing the macOS convention of showing release notes in the update dialog exists
 to prevent. The card now carries one row, `What's new in 0.3.1 ›`, opening a page with the
 release notes parsed out of the GitHub release body the updater already fetches. One row,
 because the popover with an update showing is 748pt tall and a menu bar popover has roughly
 600-700pt to work with — inline notes would have pushed it past 900. The page repeats
 Update & Restart at the bottom, so the decision can be made where the information is.
- **Razer Basilisk V3 X HyperSpeed support** (PID `0x00B9`), verified on hardware over the
 2.4 GHz dongle: battery, DPI, the onboard DPI stage table, polling rate, lighting effects
 and brightness all read and write. Detection and naming already worked for any Razer mouse;
 what's new is that this model's controls are confirmed rather than assumed. It takes the
 Cobra family's `0x1f` transaction id for every command class, including the DPI-stages pair
 the Basilisk V3 needs an override for. Being AA-cell powered it never reports charging, and
 it stays on the generic linear estimate rather than the Cobra's learned discharge curve,
 whose Li-ion behavior doesn't apply.
- **Razer Basilisk X HyperSpeed** (PID `0x0083`), ported from the OpenRazer tables — no
 lighting at all, a 16000 DPI ceiling, and `0xFF` transaction ids rather than the Cobra
 family's `0x1f`. Nobody has run it against hardware yet, so it stays marked unverified: the
 app will attempt its controls without claiming they work.

## [0.3.0] — 2026-09-07

### Added
- **`Scripts/release.sh`** — cutting a release now bumps every place the version is recorded
 and closes off the changelog in one step, instead of four hand edits that have to agree.
 They have to agree because the in-app updater compares the GitHub tag against the running
 bundle's own version: a release tagged `v0.3.0` whose bundle still said `0.2.1` would leave
 every user with an update badge they could never clear — the app installs it, still reports
 the old version, and finds the same release "newer" on the next check. (`UpdateInstaller`'s
 newer-than check stops that looping, so it fails safe, but the badge would stay.) The script
 refuses if the version isn't newer — using the same comparison the app makes — or if the
 tree is dirty, master is out of sync, or `[Unreleased]` is empty, and it verifies the built
 app reports the version being tagged before it says it's done. It stops short of committing,
 tagging and publishing, printing those commands instead, and if it stops part-way it says how
 to undo the edits it had already made. `Tests/Scripts/release-test.sh` covers the version
 comparison and both changelog operations, and CI runs it — `bash -n` and shellcheck prove a
 script parses, not that two of its patterns agree with each other.

- **An About window**, first in the menu bar's right-click menu, where macOS puts About. Version and build, the
 developer, and the three things this app actually owes the person reading it: that it is
 **not affiliated with Razer Inc.** and uses their marks only to describe compatibility; that
 the device protocol was **ported from OpenRazer** — whose reverse-engineering this is built
 on, and which is why the project is GPL — crediting PR #2583 by dyharlan and z3ntu for Cobra
 HyperSpeed; and the licence and no-warranty terms, with a link to the source. Those facts
 lived only in `NOTICE.md`, where a user never sees them. Plus a **Report an Issue** link and
 a **tip** link. No email address: reports go to GitHub Issues, where they can be tracked and
 where there is nothing for scrapers to harvest out of a public binary.
- **A real Settings window** (menu bar right-click › Settings…, or the gear in the popover
 footer). The popover is for the *mouse* — DPI, polling, lighting, battery. App-level
 settings are set once and rarely revisited, and they need room to explain themselves; a
 sixth card on the bottom of an already-long popover was the wrong shape for both, so they
 moved out. "Show battery % in menu bar" moved with them.
- **"Install updates automatically" — off by default.** On, MacRazer downloads, replaces
 itself and relaunches on its own when a new version appears. Off (the default), you get the
 dot on the menu bar icon and the update card, as before: installing and relaunching behind
 someone's back is a much bigger thing to do to them than a badge, and this app isn't
 Apple-notarised, so opting in should be deliberate. An automatic install never starts while
 the popover is open — the install ends in a relaunch, and pulling the window out from under
 someone mid-click is worse than waiting for it to close, which is the next thing that
 triggers it. Each version is attempted once per launch, so a payload that can't be installed
 doesn't re-download itself every time the popover closes, and any failure falls through to
 the ordinary update card rather than quietly stranding you on an old version.
- **"Start MacRazer at login" (on by default), in the new Settings window.** A menu bar
- **Tests for the in-place installer itself**, against real signed bundles inside real disk
 images — the one code path that deletes the user's installed application had no automated
 coverage at all, only unit tests of the pure predicate feeding it. Every refusal (older
 payload, same version, wrong app, tampered bundle, unmountable image, image with no app)
 asserts the installed bundle is still there and still the old version.
- **"Start MacRazer at login" (on by default) in the popover's settings card.** A menu bar
 battery meter that silently stops existing after every reboot, until you remember to go and
 open it, isn't a battery meter. Backed by `SMAppService.mainApp`, so MacRazer also appears
 in System Settings › General › Login Items and can be switched off from there — the toggle
 reads the system's registration rather than a preference of its own, and re-reads it
 whenever the app comes back to the foreground, so the two can't disagree. The default is
 applied exactly once, on the first launch of a build that has it; after that the user's
 choice is the record and no later launch undoes it. The switch is disabled, with an
 explanation, when the app is running from the mounted DMG, from a translocated copy, or
 under `swift run` — a login item recorded at any of those paths points at nothing after a
 reboot.
- **"Update & Restart": the update card now installs the update instead of handing you a
 DMG to drag.** Downloads with a real progress bar (a multi-megabyte download behind a bare
 spinner is indistinguishable from a hang), then mounts the image, checks that what's inside
 really is a newer MacRazer with an intact code signature, swaps the bundle atomically and
 relaunches into the new version. The swap is in place — same path, same signing identity —
 which is what keeps the Input Monitoring grant and the login item pointing at the app
 instead of silently costing you both. Nothing is deleted until a verified replacement is
 staged, so a refused or failed install leaves the working app exactly where it was.
 Wherever an in-place install isn't possible (running from the image itself, a translocated
 copy, or a folder you can't write to) the card falls back to the old download-the-DMG
 behaviour, and offers that as a second chance if an install fails.
- **A `login-item [on|off]` CLI diagnostic.** The login-item registration is the one piece of
 app state that lives in the system rather than in MacRazer's own defaults, so it can't be
 checked by reading a file; this reports it, and `on`/`off` drive the same code the popover
 switch does — which also makes it the repair path when the menu bar item isn't reachable.
- **The version in the popover footer is now a link to the project page.** A menu bar app has
 nowhere to put an "About", and that line is already where people look to answer "what am I
 running" — so it doubles as the way there instead of costing the popover another row. It
 stays quiet at rest and picks up the accent colour and an underline on hover.
- **The charging bolt in the menu bar icon now fills the mouse body.** It was drawn to the
 scale of the button-split line it replaces — which is a detail, not a signal, and at ~21pt
 in a menu bar seen out of the corner of the eye it read as a smudge rather than a bolt. It
 now spans from just under the scroll wheel to just inside the base, with clearance at both
 ends so it never merges into the silhouette. The body shape is untouched, so the icon still
 reads as the same mouse. The Razer triskelion is no longer drawn in the charging variant —
 the bolt occupies the space it sat in, and two marks on top of each other read as neither
 (the menu bar never drew it anyway; this keeps every other caller sane).
- **And the bolt is yellow.** That costs the charging mark its template-image status: macOS
 recolors template images to match the menu bar and throws any colour in them away — the same
 reason the update dot is a subview rather than part of the icon. So the charging icon is now
 drawn for a specific menu bar instead: white body with a bright yellow bolt on a dark one,
 black body with a deeper amber on a light one, because system yellow vanishes against white.
 It's repainted when the menu bar switches between light and dark, which the template image
 used to get for free. The idle mark is untouched and still a template. `MacRazer icon …
 charging light` previews the light-mode pairing.
- **"Check for Updates…" in the menu bar right-click menu.** The background check runs once a
 day; this asks for one now, and is the only way back to the update card after dismissing a
 version.
- **CI checks the packaging scripts.** They are as much a part of shipping as the Swift is,
 and nothing verified they even parsed — a stray quote would have surfaced only when someone
 next tried to cut a release. The workflow's header comment, which still described a
 sub-second pure-layer run, now says what the job actually does.

### Fixed
- An automatic update install can no longer relaunch the app out from under a window you have
 open. The guard named the popover and the Settings window; the About, Configure Buttons and
 Setup windows were invisible to it, so opening one from the menu bar — which closes the
 popover, and so arms the check — could have the app replace itself and restart while you were
 reading it. Every window controller now answers the same `AppWindowPresenter.isVisible`, and
 the guard asks all of them: enumerating windows at the call site is what left each new one
 exposed.
- Preview renders (`render-ui`, `render-settings`, `render-about`, …) now force dark, as every
 surface they stand in for does. `.secondary` and `.tertiary` were resolving for light mode
 and drawing near-black on the dark backdrop, so every preview looked like it had a contrast
 bug it didn't have.
- **Clicking the gear in the popover footer could install an update and restart the app**
 instead of opening Settings. The check is deferred a runloop turn and then asks whether the
 settings window actually came up — two earlier attempts used a flag set around the close,
 which only held if AppKit delivered that callback at a moment it never promised to. Opening the window closes the popover programmatically, which
 fired the same "popover closed, safe to install now" trigger as the user putting it away —
 so with automatic installs on and an update pending, asking for Settings could take the
 whole app out from under you. A programmatic close on the way to a window is no longer read
 as permission.
- **Turning "install updates automatically" on now acts on an update that is already known.**
 Neither trigger fired in that case — the version hadn't changed, so the deduplicated
 subscription stayed quiet, and the popover had never been open to close — so the setting did
 nothing for up to a day, at exactly the moment the user was watching it.
- **A dropped connection no longer costs you automatic updates until the next relaunch.**
 Every version got one attempt per launch regardless of why it failed; for an app that starts
 at login and runs for weeks, one bad moment meant no automatic update for weeks. Failures
 that will fail again (wrong payload, broken signature, unwritable target) still spend the
 attempt; transient ones are retried at the next opportunity.
- The Updates section can now install what it tells you about, instead of pointing at the
 popover — and stops claiming you have to, when automatic installs will do it for you. It
 also shows install progress, and "Check Now" is disabled while an install runs rather than
 doing nothing when pressed.
- "Last checked" is a stored published value written when a check succeeds, rather than a
 computed read of `UserDefaults` that refreshed only because some other property happened to
 change nearby.
- **A verbose `hdiutil` or `ditto` failure could hang an update install forever.** The
 subprocess helper drained the child's stdout to EOF and only then its stderr; a child that
 fills the stderr pipe in the meantime blocks, and the parent never stops waiting on stdout.
 Both pipes are now drained concurrently. The symptom would have been "Installing…" on screen
 with no timeout and no way out but quitting.
- **The `login-item` diagnostic no longer turns the login item on.** Registering happened in
 `LaunchAtLogin.init`, so merely constructing the model — which the read-only report does —
 changed the user's system and then reported the state it had just created. Applying the
 default is now an explicit call the app delegate makes at launch.
- **Apps installed on a second volume get the login item and self-updates again.** Every path
 under `/Volumes/` was rejected to catch a mounted disk image, which also caught external
 drives and secondary volumes — those users were told to move MacRazer to an Applications
 folder it was already in. A disk image is now recognised by being read-only, which is the
 property that actually distinguishes it from a disk.
- **A version check landing mid-install can no longer erase the progress bar.** The popover's
 update card is mounted on `latestVersion`, so a background check resolving to "nothing
 newer" during a download or bundle swap made the whole card vanish while the install carried
 on invisibly. Checks are now skipped while one is in flight.
- **A failed manual "Check for Updates…" no longer spends the user's dismissal.** The
 dismissed version was cleared before the request; if that then failed, the dismissal was gone
 and the previously-waved-away version came back having learned nothing. It's cleared only
 once a check succeeds.
- **The installed copy is verified, not just the one on the disk image.** The signature was
 checked on the mounted payload and a `ditto` copy of it was what actually got installed —
 the artifact placed on disk was never itself verified, in the last moment before a working
 app is unlinked.
- **Copy and swap failures now say what went wrong.** Both carried the underlying `ditto`
 stderr or `FileManager` error and both threw it away; that detail now goes to stderr, as
 elsewhere in the app. These are the hardest install failures to reproduce and were the only
 ones reporting nothing.
- **The download delegate's shared state is under a lock** rather than under an argument about
 ordering — it is written by the caller and read on the URL session's delegate queue, and
 nothing in the code established visibility between the two.
- Downloaded DMGs no longer accumulate in the temp directory: the manual-download path can't
 delete a file the user still has to open, so each one leaked a few megabytes forever. Ones
 older than an hour are swept at the start of the next download — the age limit matters, since
 the download handed to Finder a minute ago may not have been opened yet, or may be mounted,
 and deleting a mounted image's backing file is worse than the leak.
- `LaunchAtLogin.isSupported` is `@Published`, so changing it actually refreshes the switch.
- The enlarged charging bolt no longer overlaps the Cobra Pro's DPI clutch button (unreachable
 today — only the generic body ever draws charging — but the triskelion was already guarded
 for exactly this reason).
- Removed `UpdateInstallError.notInstalled`, which carried a user-facing message it could
 never show.
- **`Scripts/build-app.sh` no longer appears to hang at the codesigning step.** macOS gates
 the signing key behind two things, not one: `security import -T /usr/bin/codesign` (which
 `setup-signing.sh` already did) puts codesign on the key's ACL, but since macOS 10.12 the
 key's *partition list* also has to name it — and nothing was setting that. So every build
 stopped on a GUI "codesign wants to use your keychain" prompt, which in a scripted or CI
 build with nobody watching is indistinguishable from a hang. `setup-signing.sh` now sets the
 partition list via `./Scripts/setup-signing.sh --repair`, and `build-app.sh` names the pause
 — but only once signing has actually been stalled for five seconds, rather than printing the
 advice on every build including the ones where it no longer applies.

 The repair is behind a flag because it prompts for your keychain password and rewrites the
 key's access list: a bare `setup-signing.sh` checks and creates, and says nothing else. It
 also refuses to run non-interactively rather than blocking on a password dialog nobody can
 click — which would have reproduced the very hang it exists to fix.
- **`setup-signing.sh` no longer mangles a keychain path containing a space.** It stripped
 every space to remove the indentation `security default-keychain` prints, which also broke
 any home directory derived from a full name. That variable had never been used before this
 change, so nothing had exercised it.

## [0.2.1] — 2026-08-24

### Added
- **The menu bar icon shows a lightning bolt while the mouse is charging**, in place of the
 mouse's button-split line — the same at-a-glance cue macOS gives for its own battery, so
 you don't have to open the popover to tell. The body silhouette is unchanged, so only the
 detail inside it swaps.
- **A system notification fires once the mouse's battery drops below 15%** (the same
 threshold the battery card already colors red), so you don't have to open the popover to
 notice. One alert per discharge: it re-arms when the mouse is charging or the charge
 climbs back to 20%+, so neither the 15s poll cadence nor a one-off garbage reading can
 repeat it. Swapping to a second mouse re-arms it for that unit, and charging back up
 withdraws the banner instead of leaving it in Notification Center. The armed state lives
 in memory, so a relaunch while the mouse is still low can alert once more. If notifications
 are switched off for MacRazer the alert stays pending rather than being silently spent, so
 turning them on mid-discharge still gets you the warning.
- **The usage chart now shows ~2 charges: the previous charge stays visible (dimmed) behind
 the current one.** Recharging no longer blanks the chart back to "Gathering data…" — the
 finished cycle's raw curve is kept (and persisted per device) and drawn as a dimmed gray
 line behind the live one, with a gap where the charge happened. While docked, the chart
 keeps showing the previous charge with a "Charging — tracking paused" note instead of
 disappearing entirely. Hover works across both curves. Noise blips (a brief unplug/re-dock,
 same thresholds as the "Past charges" log) don't replace the kept curve.

### Fixed
- **The CLI diagnostics (`battery`, `dpi`, `poll`, `stages`, `rgb`, `brightness`) now explain
 a missing Input Monitoring grant instead of printing a bare `IOHIDDeviceOpen failed:
 0xe00002e2`.** The GUI already had this guidance (`PopoverView`/`PermissionsModel`); no CLI
 path checked for it. The hint distinguishes the two cases that actually differ: under
 `swift run` the grant belongs to the *terminal*, not the SwiftPM binary. The `battery`
 command also no longer blames the wireless dongle for what is a permissions failure.
- **`VersionCompare` no longer reports a downgrade as an update.** Unparseable version
 components were dropped rather than read as 0, which shifted the remaining ones left — so
 `"v0.1.0"` parsed as `[1, 0]` and compared newer than `"0.2.0"`. `UpdateChecker` strips a
 bare leading `v`, so this needed a differently-shaped tag to bite, but the comparison was
 wrong regardless.
- **A Mac sleep no longer resets the battery-usage chart.** After hours of rest a Li-ion
 cell legitimately reads a few percent *higher* on wake (voltage recovery, no charger
 involved), and any uptick of 2+ points was treated as "the mouse got recharged" — wiping
 the whole discharge cycle, so the chart restarted at the sleep/wake boundary. Upticks now
 confirm on two consecutive readings before resetting (a one-off garbage read around the
 sleep transition is discarded instead of acted on), and after an offline gap an uptick has
 to reach 10 points before it counts as a recharge — below that it's read as recovery and
 the cycle continues. Trade-off: a genuine but tiny top-up (<10 points) during a gap is no
 longer detected as a cycle boundary; it shows as an uptick within the ongoing cycle.

## [0.2.0] — 2026-07-02

### Added
- **Learned discharge curve for the Razer Cobra HyperSpeed.** Rather than one flat %/hour rate,
 the app now learns how long the battery actually dwells at each percent (0-100) from real
 discharge history, specifically for the Cobra HyperSpeed (wired + wireless) — its Li-ion cell
 has a long flat voltage plateau through most of the discharge and steep drops near full/empty,
 which a single linear rate can't represent. The learned curve is shared across every Cobra
 HyperSpeed unit the app sees (not per physical mouse) so it improves faster, and falls back to
 the existing linear-rate estimate for any percent it doesn't have data for yet — with zero
 data the estimate is identical to before. Every other mouse model is unaffected and keeps
 using the generic estimate, since their cell/firmware behavior is unverified.
- **Usage graph now covers the whole charge, not just the last ~2 hours.** The retained sample
 window was raised from 500 to 25,000 (~104 hours), and the discharge curve on the usage page
 is now colored green/orange/red at the same thresholds as the main battery bar, instead of a
 flat color.

### Changed (profiles)
- **Profiles now capture and restore the onboard DPI stage table** — the presets the
 mouse's own DPI button cycles through, which a profile previously didn't touch (it saved
 only the single current DPI). Applying a profile writes the stages (marking the one
 matching the profile's DPI as active), then the exact DPI. Profiles saved by older
 versions keep working and simply don't touch the stage table. A `stages` CLI diagnostic
 reads/writes the table (`swift run MacRazer stages 400,800,1600 0`); the write was
 verified on Cobra HyperSpeed hardware.
- **A serial number that resolves late no longer strands that session's data.** If the
 serial probe fails on the session's first connect, per-device data (battery history,
 charge cycles, learned rate, profiles, button mappings, custom DPI) lands under a PID
 fallback key; when the serial then resolves in the same session, that data is now migrated
 to the serial key instead of being orphaned forever. Profiles are *merged* (a profile
 saved before the serial resolved survives even when the serial key already has its own);
 the other stores fill holes only and never overwrite existing serial-keyed data.
 Cross-session orphans are deliberately left alone — with two same-model mice they could
 belong to the other unit.
- **The Profiles card moved below Configure Buttons** — the page now reads top-down as "here
 are the controls, here's how to save and recall them as presets".
- **Applying a profile is all-or-nothing and says so when it fails.** Button remaps and the
 active checkmark now land only when the mouse took the whole config; a failed apply changes
 nothing and shows "Couldn't apply — the mouse isn't responding" (previously it silently
 half-applied: remaps were overwritten first, some values landed, and the *previous*
 profile's checkmark survived over the hybrid).
- **The active checkmark now clears when the mouse's own controls change the config** (e.g.
 the on-mouse DPI-cycle button) or when the config drifted while the app was closed — it
 only stays lit while the live settings actually match the profile.
- **Lighting state (effect + colour) is now app-tracked ground truth**, published only on
 successful device writes — the picker can't claim lighting the mouse never took, and "+"
 can't snapshot it into a profile.
- **Profiles page works honestly offline:** rename and delete now work (they're app-side),
 applying is disabled with a note, and the popover no longer reopens onto a stale sub-page.
- **The chips row wraps** instead of overflowing the popover with several profiles; whole
 rows (not a 20pt circle) apply on the manage page; Esc cancels a rename; default names
 skip already-used numbers; "+" is disabled until the mouse's settings have actually been
 read (a too-early snapshot saved 0 DPI, which later applied as 100); profiles saved for
 lighting-less mice no longer claim a lighting mode in their summary.

### Fixed
- **Wired-only mice no longer show a "2.4 GHz" connection chip** (reported on a Basilisk V3).
 The chip was guessed from a `charging ⇒ wired` heuristic, and a wired mouse never reports
 charging. The connection kind now comes from the device registry (a PID identifies the
 link — wireless models enumerate under a different PID when cabled); unknown models show a
 neutral "USB" chip, which is true for both a cable and a dongle.
- **The button-remap shortcut menu no longer collapses while you're choosing** (reported on
 a Basilisk V3, but affected every mouse). Two causes: the battery poll and the popover's
 2s settings refresh re-assigned unchanged `@Published` values, and every no-op publish
 re-rendered the observing views — dismissing any open SwiftUI menu; published state now
 only fires on actual changes and the app-level subscriptions deduplicate. And on battery
 mice, *real* changes (a new battery sample every ~15s while discharging) had the same
 effect — the remap page is now isolated from the controller's re-renders entirely, since
 it only depends on the remapper.
- **Razer Basilisk V3 added to the device registry** (wired-only, no battery UI, 11-zone
 lighting, 26K DPI, per-command transaction ids matching OpenRazer — it splits the
 DPI-stages commands from everything else). Previously it fell back to unknown-device
 defaults, which also meant a bogus battery section and a permanent 4-second fast-poll loop.
- **A Razer keyboard (or second Razer device) can no longer capture the app.** Device
 matching is vendor-wide, and the app used to bind whichever single interface scored
 highest — with a Razer keyboard attached it could open the keyboard and send mouse
 commands to it. Devices are now ranked first (registry-known mice, then devices exposing
 a Mouse interface), which of two identical mice wins is stable across reconnects, and
 unplugging a *different* Razer product no longer bypasses the offline debounce (which
 could flap the mouse to "offline" with a disconnect sound on a coincidental wireless
 timeout).
- **Device responses are now validated before being trusted.** A reply that doesn't echo the
 command it answers (a stale buffer from the previous command, or an all-zeros "not ready"
 report), a short transfer, or an explicit failure/not-supported status was previously
 parsed as real data — a flaky wireless read could publish another command's bytes as the
 DPI or brightness, and even persist them into a profile. Such replies are now re-read or
 surfaced as errors, matching the OpenRazer reference behavior.
- **Settings reads are independent of each other.** One transient failure (or a model that
 genuinely lacks brightness, like the Atheris) no longer throws away DPI/polling values that
 were already read — on-mouse DPI-button changes reflect reliably now.
- **Setting DPI/polling/brightness/lighting only updates the UI when the device write
 actually succeeded**, instead of optimistically showing a value the mouse never accepted;
 on a failed write the sliders snap back to the real values. Applying a profile now sends
 the whole config directly and marks the profile active only when the device took all of
 it — applying to a sleeping mouse no longer highlights a profile that never landed.
- **Offline detection and quit are snappier:** the retry ladder no longer sleeps after its
 final attempt, "not supported" replies aren't pointlessly retried, and the refresh
 spinner's cosmetic delay no longer blocks the device-command queue.
- **Button mappings no longer leak from one mouse to another.** Connecting a mouse with no
 saved mappings kept the previous mouse's table live — remapping the new mouse with the old
 one's bindings, and saving the old table under the new device's key on the next edit.
 Remapping now also pauses whenever the mouse is offline (powered off, asleep, dongle
 unplugged) — previously the mappings kept firing for matching buttons on other pointing
 devices, since macOS can't tell which mouse sent a click. The remap page shows a note while
 paused and states the any-device limitation; stale mappings persisted under the old
 no-device key by earlier builds are cleaned up.
- **Pressing Escape in the shortcut recorder now cancels it** instead of binding the mouse
 button to ⎋ (modifier combos with Escape still record).
- **Buttons remapped to a mouse click now synthesize a real click count**, so apps reading
 `clickCount` (e.g. middle-click-closes-tab) recognize them.
- **A failed update check no longer silences update notices for a day** — only successful
 checks count against the daily throttle, so an offline launch retries at the next
 opportunity. A found update is also remembered across relaunches instead of vanishing until
 the next day's check.
- **"Quit & Relaunch" no longer just quits when the relaunch fails** — it only terminates
 once the replacement instance actually launched, and says so if it couldn't (e.g. when
 running straight from the mounted DMG).
- **Navigating to a sub-page no longer lets the popover resize after the transition** — the
 measured main-page height is kept while the main page is unmounted.
- **A custom DPI saved before the device key resolves is no longer written to a shared
 "default" slot** that every mouse would read.
- **Renaming a profile to an empty/whitespace name is now rejected**, matching profile
 creation.
- **Chart tooltips now respect the system's 12/24-hour locale setting** and include the day,
 since a discharge cycle can span several days.
- **The learned discharge curve now measures real dwell time per percent.** It was averaging
 per poll tick instead of per completed traversal, so after one full discharge every percent
 "learned" a dwell of ~15 seconds and the estimate collapsed toward `percent × 15s` (e.g.
 "~20m left" at 80% on a ~30h battery). Buckets now accumulate an open dwell and commit it
 only when the discharge actually drops out of that percent; partial dwells (charge started
 mid-percent, offline gaps) are discarded instead of polluting the mean. Previously learned
 curve data was corrupt under the old math and is discarded on upgrade — the curve re-learns
 from the next discharge cycle.
- **Idle/offline gaps no longer distort the discharge-rate estimate.** The session rate fit
 spanned raw wall-clock time, so a weekend with the mouse switched off could turn a 1%/hour
 mouse into "~19d left" on Monday — and blend that bogus rate into the persisted learned
 rate. Gaps longer than 5 minutes are now spliced out of the fit entirely (neither the gap's
 time nor the percent self-drained during it counts), making the estimate mean "time
 remaining at active use", consistent with the dwell-based curve model.
- **Battery/cycle/curve files are now written atomically, with a format version.** A crash or
 power loss mid-write could truncate the JSON, and the next launch would silently start from
 empty and overwrite what was left — permanently losing that device's history. Existing
 history files are migrated in place.
- **The usage chart no longer renders every raw sample.** A full multi-day cycle is up to
 25,000 samples, re-rendered on every 15s poll while the usage page was open (plus a full
 scan per mouse-move for the hover readout) — enough to stall the popover. The published
 snapshot is now decimated to ~600 min/max-preserving points; persistence still keeps every
 sample.
- **A clean quit no longer drops the last ~30 seconds of history.** The throttled savers are
 flushed on app termination.
- **Docking the mouse no longer leaks one charging sample into the discharge history.** The
 first (unconfirmed) charging report is skipped instead of being logged as a discharge
 sample, and the history file is no longer rewritten every poll tick during a charge session.
- **A multi-hour disconnect or sleep gap no longer gets learned as real per-percent dwell
 time.** The discharge-curve model could mistake "mouse was offline for hours" for "battery
 sat at this percent for hours," skewing its estimate after as few as two such gaps; intervals
 longer than 5 minutes are now excluded from what it learns from.

### Changed
- Persisting battery/discharge-curve history to disk is now throttled (~every 30s, plus
 immediately on a charge-cycle boundary) instead of on every poll tick, now that the larger
 sample window would otherwise mean rewriting a much bigger file every 4-15 seconds.
- **The device registry is the single source of per-model data.** The protocol transaction
 id (previously hardcoded to the Cobra family's 0x1f for every mouse) and the menu-bar
 silhouette now live in `RazerDevices` and are picked per connected model — adding a mouse
 is one row instead of edits across the transport, commands, and drawing code. The plain
 Razer Cobra now follows OpenRazer's per-command split (0xFF for DPI/polling/serial, 0x1f
 for lighting); hardware-verified models keep their verified ids everywhere.

### Internal
- **The battery poll's decision logic is a tested pure state machine.** The offline
 debounce, post-reconnect garbage rejection, and charging two-poll confirmation moved out
 of `MouseController` into `BatteryPollStateMachine` — a value type with no I/O — with
 tests replaying poll sequences (reconnect garbage, debounce, charge blips, device swaps).
 Behavior is unchanged; it's now verifiable without hardware.
- **Unit tests + CI.** The pure layers — protocol codec (CRC/serialization), command
 builders/parsers, the discharge-curve and rate-fit math, charge-cycle detection, and the
 versioned persistence — now have a test suite (`swift test`, no hardware needed), including
 regression tests for the estimate bugs fixed in this release. GitHub Actions runs
 build+tests on pushes to master and on every PR. The data stores take an injectable
 directory/defaults so tests never touch real user data.

## [0.1.5] — 2026-06-29

### Added
- **Update check.** The app checks GitHub once a day for a newer release and shows a card in
 the popover (plus a badge dot on the menu bar icon) when one is available, with a one-click
 "Download" that fetches the new DMG and opens it in Finder.
- **Hover tooltips on the battery-usage charts.** Hovering the discharge curve or a past-charge
 bar shows its value/time next to the section title.

### Changed
- "Time since last full charge" is now **"Time since last charge"**, and shows the percentage
 the cycle started from (e.g. "1d 4h (from 73%)") — the cycle boundary isn't necessarily a
 full 100% charge, so the old label was misleading for partial top-ups.

### Fixed
- **A one-off garbage charging-status read right after sleep/wake (or a reconnect) no longer
 wipes the whole discharge history.** A not-charging→charging transition now has to be
 confirmed on two consecutive polls before it's trusted, since acting on a single bad read
 destructively reset the "time since last charge" timer to ~0.

## [0.1.4] — 2026-06-27

### Added
- **Battery usage graph.** A chart-icon button beside the battery percentage opens a new page
 showing the current discharge curve (live, since the last charge), the current discharge
 rate, time since the last full charge, and a bar chart of the last 10 charge cycles with
 their average length. Past cycles are persisted per device alongside the existing battery
 history.

### Changed
- Time estimates (the battery card's "~Xh Ym left" and the new usage stats) now break down
 into days once they pass 24 hours, e.g. "~1d 4h", instead of showing raw hour counts.

### Fixed
- **Implausible battery jump guard now stays active permanently**, not just for the first read
 after a reconnect — previously, once the device was marked "ready," a single corrupted
 reading (any time) was trusted outright as the new baseline with no sanity check.
- **A flaky serial-number read on reconnect no longer fragments a device's battery history.**
 If the serial probe fails transiently, the previous session's device key is now reused
 instead of falling back to a PID-only key, which used to split one mouse's history across
 two on-disk files.
- **Button-remap event tap is now torn down when Accessibility is revoked** while the app is
 running, instead of leaving a stale `CGEventTap`/run-loop source registered indefinitely.
- **Corrupted HID responses are now logged.** Incoming reports' CRC is checked against the
 wire format's own integrity byte and a mismatch is logged to stderr (diagnostic only — the
 reading still surfaces, since silently rejecting on every mismatch isn't safe without more
 data on how reliably real hardware sets the CRC).
- **Battery level bar no longer flashes red before the first reading.** "No data yet" (nil)
 was being treated the same as 0% battery; it now renders neutral until a real value arrives.
- **`HIDMonitor`'s IOKit callback context is now properly retained** and released via a new
 `invalidate()` (called on app termination), removing a theoretical use-after-free if a
 notification were already queued on the main queue at the moment the monitor is deallocated.

### Docs
- README notes the one known case where two devices share settings: identical mice of the
 same model that don't expose a hardware serial number have no other stable identifier.

## [0.1.3] — 2026-06-24

### Added
- **Bluetooth-mode detection.** When a Razer mouse is connected over Bluetooth (where Razer's
 control protocol isn't available), the popover now explains it and prompts switching to the
 2.4 GHz dongle or USB-C, instead of just showing a bare "offline".
- **Connection-type indicator.** A small chip beside "Connected" in the popover header shows
 whether control is running over the **2.4 GHz** dongle or a **wired** USB-C cable.

### Docs
- README and the first-run setup screen note that the mouse must be connected over 2.4 GHz or
 USB-C, not Bluetooth.

## [0.1.2] — 2026-06-24

### Added
- **First-run setup & permissions screen.** A dedicated window (shown automatically whenever the
 required **Input Monitoring** permission is missing — and reopenable any time from the menu
 bar's "Setup & Permissions…") explains the two macOS permissions MacRazer needs — Input
 Monitoring (for talking to the mouse) and **Accessibility** (optional, only for button
 remapping) — with live status and native grant prompts. Handles the macOS "grant needs a
 relaunch" gotcha with a **Quit & Relaunch** action and an explanatory tip, and shows the
 detected mouse as positive confirmation once permissions are right.

### Changed
- Permission handling is consolidated into a single `PermissionsModel`; the menu's old
 "Input Monitoring Settings…" item is replaced by the always-available "Setup & Permissions…".

### Fixed
- `Scripts/setup-signing.sh` now works on OpenSSL 3.x (passes `-legacy` and a real PKCS#12
 password), so the stable code-signing identity can be created without a "MAC verification
 failed" error.

## [0.1.1] — 2026-06-24

### Changed
- **Button-remapping event tap is now scoped to the extra mouse buttons only.** It no longer
 observes primary left/right clicks — those were tapped purely for a one-off button-detection
 diagnostic (used to confirm the scroll-wheel click remaps correctly), now removed.
- Popover footer shows the app's **real bundle version** instead of a hardcoded string, so it
 stays accurate across releases.

### Docs
- README: added app screenshots.

## [0.1.0] — 2026-06-24

Native macOS menu bar app to control a Razer Cobra HyperSpeed (and, by design, any Razer
mouse), a feature Razer's Synapse doesn't provide on macOS. Built by porting OpenRazer's
Cobra Pro HID protocol to Swift + IOKit.

### Core device control
- **Battery level** read over the 2.4 GHz wireless dongle (and wired), proven working
 despite the OpenRazer PR's doubts (the fix was the 31 ms request/response wait + targeting
 the correct control interface).
- **Charging status** read and shown.
- **DPI** read/write, arbitrary values **100-26000** (not just the 5 marketing presets);
 written to onboard memory so it persists without the app.
- **Polling rate** read/write, 125 / 500 / 1000 Hz (the device's basic poll command set).
- **RGB lighting**, Static (any colour), Spectrum, Wave, Off (extended-matrix effects on
 the all-LEDs group).
- **LED brightness** 0-100%, discovered on hardware that brightness lives on the **LOGO LED
 (0x04)**, not the all-LEDs group like colours/effects.
- Settings write to the mouse's **onboard memory** (Synapse-equivalent persistence).

### Connection & status
- **Live battery polling** with an adaptive cadence (15 s connected / 4 s offline), so the
 menu bar updates automatically without clicking.
- **Instant USB plug/unplug detection** via IOKit service notifications, with polling as the
 fallback for the wireless-sleep case.
- **2-failure debounce** so transient wireless timeouts don't flap the UI to "offline".
- **Reconnect robustness**, ignores the transient garbage reading (0%/100%) the device
 emits right after reconnect until a real value is confirmed.
- **Connect/disconnect sounds** (Pop / Submarine).
- **Time-until-empty estimate**, local discharge-rate model with a **persisted learned rate**
 that survives restarts and recharges (immediate estimate instead of re-deriving for hours).

### Device detection (general)
- Detects **any** connected Razer mouse and shows its real model name (from the USB product
 string). Shows "No mouse connected" when none.
- Device registry flags models with a verified control protocol ("limited support" otherwise)
 and whether they have a battery, **battery-less wired mice hide all battery UI** and use a
 DPI read as the alive-check.

### Button remapping (software)
- Remap the side **Back/Forward** buttons via a `CGEvent` tap (the only OS-visible extra
 buttons; onboard remap isn't possible, OpenRazer lacks it and Razer's EULA forbids RE).
- Bindable actions: **keyboard shortcuts** (curated presets + a **custom recorder** for any
 combo), **mouse** (middle/double click), and **media keys** (play/pause, next, previous,
 volume, mute). Mappings persist.
- Available inline in the popover (swipe page) and in a standalone window.

### UI
- **Menu bar**: custom outlined mouse icon (adapts to light/dark, **dims when disconnected**)
 + battery % (toggleable; hidden for battery-less mice).
- **Right-click app menu**: status, Open Controls, Refresh, Configure Buttons, Input
 Monitoring Settings, Quit (mouse-dependent items disable when offline).
- **Control-Center-style popover** on a forced-dark background: per-section frosted cards,
 Razer-green accent, custom proportional battery gauge, persisted custom-DPI chip.
- **Inline page navigation** with push/pop slide: main ↔ colour wheel ↔ button config, at a
 fixed size, with scroll for overflow.
- **Inline hue/saturation colour wheel** + brightness, applied live (replaced the system
 colour panel).
- Live-config sections **grey out and disable when the mouse is disconnected** (battery stays
 readable).
- Popover **pre-warmed** at launch and opens instantly.

### Packaging & permissions
- SwiftPM executable: menu bar app with no args, **CLI diagnostics** with subcommands
 (`battery`/`dpi`/`poll`/`rgb`/`brightness`/`info`/render).
- `Scripts/build-app.sh` builds a `.app` bundle; `Scripts/setup-signing.sh` creates a stable
 self-signed identity so the **Input Monitoring / Accessibility grants persist across
 rebuilds**.
- Embedded official Razer logo (vector) in the header; everything clearly marked
 **unofficial / not affiliated with Razer**.

### Known limitations
- Only the two side buttons are remappable; other controls are handled onboard and invisible
 to macOS.
- Control protocol is verified only for the Cobra family; other Razer mice show name +
 battery but controls are unverified.
- Lighting's 4 marketing zones are driven as one group (not independently addressable in the
 protocol).
- Not notarized, distribution to others triggers a one-time Gatekeeper prompt.

### Not yet done / future
- GPL license + OpenRazer/Simple-Icons attribution file (the protocol is OpenRazer-derived;
 should ship GPL).
- Full Razer device-name table in the registry.
- Per-device command dialects for non-Cobra models.
- Optional app icon asset; connect-sound is a one-line constant to taste.
