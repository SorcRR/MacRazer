# Razer mouse control for macOS

A native menu bar app to control Razer mice on macOS. Razer does ship a Synapse for Mac now,
but its [supported-device list](https://mysupport.razer.com/app/answers/detail/a_id/14809/~/razer-synapse-for-mac-supported-and-compatible-devices)
is short and doesn't include the Cobra HyperSpeed or Atheris — this fills that gap. It talks
to the mouse directly over USB HID (no kernel extension, no driver install), using a protocol
ported from [OpenRazer](https://github.com/openrazer/openrazer).

Website, with the download and setup help: [macrazer.com](https://macrazer.com/?utm_source=github&utm_campaign=readme)

Works best with the **Razer Cobra HyperSpeed** and the **Razer Atheris**, the two devices this
has actually been tested on. It detects any Razer mouse by name and should work with other
Razer mice that use the same HID protocol family, but those are untested, so treat support as
"likely to work, not verified" until someone confirms it on real hardware.

> Unofficial. Not affiliated with, authorized by, or endorsed by Razer Inc. See [NOTICE.md](NOTICE.md).

<p>
  <img width="380" alt="MacRazer popover: battery, DPI stages, polling rate, lighting, buttons and profiles" src=".github/screenshots/popover.png" />
  <img width="372" alt="Battery Usage: discharge curve, rate, time left and past charges" src=".github/screenshots/battery-usage.png" />
</p>


## Features

- **Battery** percentage in the menu bar, charging status, and a learned time-until-empty
  estimate. History and the estimate are kept per physical device (by serial number).
- **Battery usage graph**: a chart button beside the battery percentage opens the current
  discharge curve, the discharge rate, time since the last full charge, and a trend chart of
  past charge cycles with their average length.
- **DPI** with a slider (capped at each model's real maximum), the mouse's own preset stages
  read from the device, and a recallable custom value (per device).
- **Polling rate**: 125 / 500 / 1000 Hz.
- **RGB lighting**: static colour via an inline hue/saturation wheel, plus breathing,
  spectrum, wave (with a speed slider), off, and a brightness slider.
- **Sliders follow the scroll wheel**: scroll over any slider in the popover to move it.
- **Low battery alert**: a notification when the battery drops below 15%, once per charge.
- **Profiles**: save DPI, polling rate, lighting and button remaps under a name, and switch
  between them from the popover. Saved per device.
- **Themes**: System, Dark, Light or Razer Green, with an optional glass effect, in
  Settings › Appearance. A two-column popover is there too. It's always used while a keyboard
  or mousepad is connected.
- **Connection sounds** when the mouse connects or disconnects (can be turned off).
- **Button remapping** for the side Back/Forward buttons (software, via a CGEvent tap):
  keyboard shortcuts (presets or a custom recorder), mouse clicks, media keys, Launchpad, or a
  **gesture**: hold the button and move the mouse to run a different action for each
  direction, with Mission Control and the Spaces following the pointer like a trackpad swipe
  (see [Gesture mode](#gesture-mode)). Saved per device. If another mouse app (Mac
  Mouse Fix, SteerMouse, BetterMouse) takes the side buttons' clicks first, the page names it
  so you know which one to quit.
- **DPI button remap** over Bluetooth on the Basilisk V3 X HyperSpeed, the Basilisk X
  HyperSpeed (experimental) and the Cobra HyperSpeed, and on the Cobra's USB cable. On the Cobra it takes any action, a gesture
  included, through the mouse's driver mode (see [The DPI button](#the-dpi-button)).
- **Reverse scrolling on Razer mice**, under Settings › General. Reverses wheel and tilt
  scrolling on Razer mice while trackpads and other mice keep their directions. Off by
  default and saved once for the app. Requires Accessibility and MacRazer running; it does
  not change macOS's Natural scrolling setting.
- **Any Razer mouse is detected and named.** Controls a model lacks are hidden automatically
  (no lighting on the Atheris, no battery UI on wired-only mice). A Razer keyboard or other
  product that is never a mouse is not taken for one.
- **Keyboard and mousepad lighting.** Each Razer keyboard or mousepad next to the mouse gets
  its own card in the popover, with its own colour, effect and brightness. Each can also
  follow the mouse's lighting. The DeathStalker V2 Pro TKL's card shows its battery too, and so does the full-size
  DeathStalker V2 Pro's on its cable. Tested on the Cynosa Chroma, Cynosa Lite, DeathStalker V2 Pro (on its cable), DeathStalker V2 Pro TKL,
  Joro, Ornata V3 and Ornata V3 X keyboards and the Firefly V2, Firefly V2 Pro, Goliathus
  Chroma and Goliathus Chroma Extended mousepads. The Cynosa Chroma Pro, the DeathStalker V2 Pro on its dongle, the Huntsman Mini, the Ornata V3's other versions and the
  Goliathus Chroma 3XL use the same commands but are untested. An untested one's card has a
  Test it button. Docks get a card too: the Mouse Dock Chroma and Thunderbolt 5 Dock Chroma
  are tested, the Thunderbolt 4 Dock Chroma is not.
- **Asks for help with a new mouse.** When a mouse MacRazer doesn't fully support connects, a
  small window offers the device test (see below). It can be turned off in Settings.
- Settings are written to the mouse's **onboard memory** where supported, so they persist when
  the app is not running.
- **Starts at login** (on by default, switchable in the popover and in System Settings ›
  General › Login Items), so the menu bar item is there after a reboot.
- **Updates install themselves**: when a new release is out, "Update & Restart" downloads it,
  checks it, replaces the installed app and relaunches — no dragging a DMG. It falls back to
  the plain DMG download when MacRazer is somewhere it can't replace itself (still on the disk
  image, or in a folder you can't write to). The card also links to **what's in the release**,
  so the choice isn't blind.

Settings persist across app restarts and reconnects, and the menu bar updates on its own when
the mouse connects, disconnects, or sleeps.

## Screens

**Keyboard and mousepad lighting.** With a Razer keyboard or mousepad connected, the popover
goes to two columns. Each device gets a card, and a keyboard can follow the mouse's lighting.

<img width="760" alt="Two-column popover: the mouse's controls, and under Other Razer devices a Cynosa Chroma following the mouse, a Firefly V2 and an Ornata V3 on Wave" src=".github/screenshots/popover-accessories.png" />

**Button remapping.** Point each extra button at a shortcut, a click or a media key.

<img width="440" alt="Configure Buttons: Back mapped to Copy and Forward to Paste" src=".github/screenshots/buttons.png" />

**DPI stages.** Click Edit on the DPI card, then a stage, to change its DPI on the mouse itself.

<img width="380" alt="The DPI card in Edit mode: five stage chips with dashed outlines and a hint to click one" src=".github/screenshots/dpi-stages.png" />

**Themes.** Light, Dark or Razer Green, in Settings › Appearance. System follows macOS.

<p>
  <img width="250" alt="The popover in the Light theme" src=".github/screenshots/theme-light.png" />
  <img width="250" alt="The popover in the Dark theme" src=".github/screenshots/popover.png" />
  <img width="250" alt="The popover in the Razer Green theme" src=".github/screenshots/theme-green.png" />
</p>

**Settings.** Reverse scrolling on Razer mice, login, menu bar and sounds.

<img width="780" alt="Settings › General: Start at login, Reverse scrolling on Razer mice, battery percentage in the menu bar, connection sounds, and the device test prompt" src=".github/screenshots/settings-general.png" />

**The device test.** Each step changes one thing, reads it back, then puts yours back.

<img width="440" alt="Device test, DPI step: sets a value 50 away, reads it back, puts the original back, and lists the stages" src=".github/screenshots/device-test.png" />

## Supported mice

"Verified" below means someone ran the CLI probes or the in-app test against the mouse and
posted the output, not that the protocol tables say it should work. Where nobody has, the row
says so.

| Mouse | Verified on hardware | By |
|---|---|---|
| Razer Cobra HyperSpeed (wired + wireless) | Everything, continuously — the development mouse | maintainer |
| Razer Atheris | Battery, DPI, polling | maintainer |
| Razer Basilisk V3 X HyperSpeed | Battery, DPI, DPI stages, polling, lighting, brightness | [@joelday](https://github.com/joelday) |
| Razer Basilisk Mobile (Wireless) | Battery, DPI, DPI stages, polling, static color, brightness | [@oss3](https://github.com/oss3) |
| Razer Viper Ultimate (Wireless) | Battery, DPI, polling, brightness | [@raphaelchenouard](https://github.com/raphaelchenouard) |
| Razer Naga Pro (Wireless) | Battery, DPI, DPI stages, polling, lighting, brightness | [@sidneylopes](https://github.com/sidneylopes) |
| Razer Naga Pro (Wired) | Battery, DPI, DPI stages, polling, lighting, brightness | anonymous report |
| Razer Naga V3 Pro (Wireless) | Battery, DPI, DPI stages, polling, lighting, brightness | [@chris-agnew](https://github.com/chris-agnew) |
| Razer Naga V3 Pro (Wired) | Battery, DPI, DPI stages, polling, lighting, brightness | [@chris-agnew](https://github.com/chris-agnew) |
| Razer Naga Trinity | DPI, DPI stages, polling; lighting and brightness offered but untested on every onboard profile | anonymous reports |
| Razer Naga Left Handed Edition | DPI, DPI stages, polling, lighting, brightness | anonymous report |
| Razer Naga Classic Edition | DPI, DPI stages, polling, lighting, brightness | spellbook |
| Razer Naga Epic (Wired) | Battery, polling; DPI offered but untested, lighting not working yet | anonymous report |
| Razer Lancehead Tournament Edition | DPI, polling, lighting (side strips too), brightness | fortinmike and an anonymous report |
| Razer Viper V3 HyperSpeed | Battery, DPI, DPI stages, polling | anonymous report |
| Razer Basilisk V3 | DPI, DPI stages, polling, lighting, brightness | SuperSpacer54376 |
| Razer Basilisk V3 35K | DPI, DPI stages, polling, lighting, brightness | anonymous report |
| Razer Basilisk V3 Pro (wired + wireless) | Battery, DPI, DPI stages, polling, lighting, brightness | anonymous reports |
| Razer Viper V3 Pro (Wireless) | Battery, DPI, DPI stages, polling (it has no lighting) | anonymous report |
| Razer DeathAdder V2 | DPI, DPI stages, polling, lighting, brightness (wired only) | anonymous reports |
| Razer DeathAdder V2 X HyperSpeed | Battery, DPI, DPI stages, polling (it has no lighting) | anonymous report |
| Razer Basilisk V2 | DPI, DPI stages, polling, lighting, brightness | anonymous report |
| Razer DeathAdder Essential | DPI, DPI stages, polling, brightness (its one light is green only) | anonymous report |
| Razer DeathAdder Elite | DPI, polling, lighting, brightness | anonymous reports |
| Razer DeathAdder V3 | DPI, DPI stages, polling (1000 Hz and 500 Hz tested; it has no battery or lighting) | anonymous reports |
| Razer Naga V2 Pro (Wired) | Battery, DPI, DPI stages, polling, lighting, brightness | anonymous report |
| Razer Naga V2 Pro (Wireless) | Battery, DPI, DPI stages, polling, lighting, brightness | anonymous report |
| Razer Pro Click V2 (wired + wireless) | Battery, DPI, DPI stages, polling, a static color; effects offered but untested (it has no brightness) | anonymous reports |
| Razer Pro Click (wired + wireless) | Battery, DPI, DPI stages, polling (it has no lighting) | anonymous reports |
| Razer Viper | DPI, DPI stages, polling, lighting, brightness (wired only) | anonymous report |
| Razer Viper Mini | DPI, polling, lighting, brightness (wired only) | anonymous report |
| Razer Pro Click Mini (wireless) | Battery, DPI, DPI stages, polling (it has no lighting) | anonymous report |
| Razer DeathAdder V4 Pro (wired + wireless) | Battery, DPI, DPI stages, polling (it has no lighting) | anonymous reports |
| Razer Viper Mini Signature Edition (Wired) | Battery, DPI, polling (it has no lighting) | anonymous report |
| Razer Orochi 2013 | DPI, polling | [@raphaelchenouard](https://github.com/raphaelchenouard) and an anonymous report |
| Razer DeathAdder V3 Pro (wired + wireless, both generations) | Battery, DPI, DPI stages, polling (it has no lighting) | anonymous reports |
| Razer Viper V3 Pro SE (Wireless) | Battery, DPI, DPI stages, polling (it has no lighting) | anonymous report |
| Razer Naga V2 HyperSpeed | Battery, DPI, DPI stages, polling (it has no lighting) | anonymous reports |
| Razer Basilisk X HyperSpeed | Battery, DPI, DPI stages, polling (it has no lighting) | MagnetTileMan |
| Razer Orochi V2 (Wireless) | Battery, DPI, DPI stages, polling (it has no lighting) | anonymous report |
| Razer DeathAdder V3 HyperSpeed (wired + wireless) | Battery, DPI, DPI stages, polling (it has no lighting) | fxaxg and anonymous reports |
| Razer DeathAdder V2 Pro (Wireless) | Battery, DPI, polling, lighting | anonymous reports |
| Razer DeathAdder V2 Pro (Wired) | Battery, DPI, DPI stages, polling, lighting, brightness | anonymous reports |
| Razer Viper Ultimate (Wired) | Battery, DPI, polling, lighting | anonymous report |
| Razer Taipan | DPI, polling; lighting not working yet | anonymous report |
| Razer Basilisk V4 HyperSpeed (wired + wireless) | Battery, DPI, DPI stages, polling; lighting and brightness over the dongle, not confirmed by a report yet | k4ton and anonymous reports |
| Razer Viper V4 Pro (wired + wireless) | Battery, DPI, DPI stages, polling up to 8000 Hz (over the dongle, three tests set the rate from 1000 Hz; one owner's mouse kept 8000 Hz) | Robotxm, Kartas and an anonymous report |
| Razer Viper 8KHz | DPI, DPI stages, polling up to 8000 Hz, lighting, brightness (wired only) | anonymous reports |
| Razer Basilisk V4 Pro (wired + wireless) | Battery, DPI, DPI stages, polling up to 8000 Hz, lighting, brightness | by_hlz, Maude and anonymous reports |
| Razer Mouse Dock Pro (with a Naga V3 Pro or Basilisk V4 HyperSpeed) | Battery, DPI, polling up to 8000 Hz; lighting and brightness with a Naga V3 Pro (the dock lights only what the mouse has) | maesta2, Kartas and an anonymous report |
| Razer Mouse Dock V2 Pro (with a Basilisk V4 Pro) | Battery, DPI, DPI stages, polling up to 8000 Hz, lighting, brightness | cparedes and an anonymous report |
| Razer HyperFlux V2 (with the mouse on it) | Battery, DPI, DPI stages, polling; lighting not confirmed yet | anonymous report |
| Razer Naga Chroma | DPI, polling; lighting not working yet | anonymous report |
| Razer Naga Hex V2 | DPI, polling; lighting not working yet | foivos92 |
| Razer Naga 2014 | DPI, polling; lighting not working yet | anonymous reports |
| Razer DeathAdder 2000 | DPI, polling; lighting not working yet | anonymous reports |
| Razer DeathAdder Chroma | DPI, polling; lighting not working yet | anonymous report |
| Razer Diamondback Chroma | DPI, polling; lighting not working yet | anonymous report |
| Razer Abyssus Essential | DPI, polling; lighting not confirmed yet | anonymous report |
| Razer Mamba Tournament Edition | DPI, polling; lighting not working yet | anonymous report |
| Razer Mamba 2015 (wired + wireless) | Battery, DPI, polling; lighting not working yet | RobonatZeus and an anonymous report |
| Razer Naga X | DPI, DPI stages, polling, lighting, brightness | anonymous reports |
| Razer Basilisk Ultimate (wired + wireless) | Battery, DPI, DPI stages, polling; lighting and brightness on the cable (over the dongle it waits on a clear result) | Supeeeeeeer, mevazquez000-elmo and anonymous reports |
| Razer Basilisk | DPI, DPI stages, polling, lighting, brightness | anonymous reports |
| Razer DeathAdder V2 Mini | DPI, DPI stages, polling, lighting, brightness | anonymous reports |
| Razer Basilisk V3 Pro 35K (Wireless) | Battery, DPI, DPI stages, polling, lighting, brightness | anonymous reports |
| Razer Basilisk V3 Pro 35K (Wired) | Battery, DPI, DPI stages, polling, lighting, brightness | anonymous reports |
| Razer Basilisk V3 Pro 35K Phantom Green Edition (Wired) | Battery, DPI, DPI stages, polling, lighting, brightness | anonymous reports |
| Razer Basilisk V3 Pro 35K Phantom Green Edition (Wireless) | Battery, DPI, DPI stages, polling; lighting not confirmed yet | anonymous report |
| Razer Mamba Elite | DPI, DPI stages, polling, lighting, brightness | mikey-vivedia and anonymous reports |
| Razer Mamba Wireless (wired + wireless) | Battery, DPI, DPI stages, polling, lighting, brightness | anonymous reports |
| Razer Basilisk Essential | DPI, polling, lighting, brightness; its DPI button keeps its own stages | anonymous reports |
| Razer Basilisk V3 Pro 35K (Bluetooth) | Battery; DPI and lighting not tried yet | anonymous reports |
| Razer Basilisk V4 HyperSpeed (Bluetooth) | Battery, DPI; lighting not confirmed yet | anonymous reports |
| Razer Basilisk V3 Pro (Bluetooth) | Battery, DPI; lighting not confirmed yet | anonymous report |
| Razer Basilisk V4 Pro (Bluetooth) | Battery, DPI; lighting not confirmed yet | anonymous reports |
| Razer Basilisk Mobile (Bluetooth) | Battery, DPI; lighting not confirmed yet | anonymous reports |
| Razer Basilisk X HyperSpeed (Bluetooth) | Battery, DPI (it has no lighting) | anonymous reports |
| Razer Cobra Pro (Bluetooth) | Battery, DPI; lighting colour reaches only the logo so far | Eduard and an anonymous report |
| Razer Naga Pro (Bluetooth) | Battery, DPI; lighting not confirmed yet | Eduard |
| Razer Naga V3 Pro (Bluetooth) | Battery, DPI; lighting colour reaches only the logo so far | Kartas and anonymous reports |
| Razer Naga V2 HyperSpeed (Bluetooth) | Battery, DPI (it has no lighting) | anonymous reports |
| Razer Orochi V2 (Bluetooth) | Battery, DPI (it has no lighting) | anonymous reports |
| Razer Pro Click (Bluetooth) | Battery; DPI not tried yet (it has no lighting) | anonymous report |
| Razer Pro Click Mini (Bluetooth) | Battery, DPI (it has no lighting) | anonymous report |
| Razer Pro Click V2 (Bluetooth) | Battery, DPI; lighting not confirmed yet | anonymous report |
| Razer Pro Click V2 Vertical Edition (Bluetooth) | Battery, DPI; lighting not confirmed yet | anonymous reports |
| Razer DeathAdder V2 Pro (Bluetooth) | Battery, DPI, lighting, brightness | anonymous report |
| Razer Naga V2 Pro (Bluetooth) | DPI; battery and lighting not confirmed yet | anonymous report |
| Razer DeathAdder V2 X HyperSpeed (Bluetooth) | Battery, DPI (it has no lighting) | anonymous reports |
| Razer Pro Click V2 Vertical Edition (wired + wireless) | Battery, DPI, DPI stages, polling, a static color, effects (it has no brightness) | [@k6n7frbrtc-hub](https://github.com/k6n7frbrtc-hub), tekumara and anonymous reports |
| Razer DeathAdder Essential (2018) | DPI, polling, brightness (its one light is green only) | anonymous report |
| Razer DeathAdder Essential (White Edition) | DPI, polling, brightness (its one light is white only) | anonymous report |
| Razer Cobra | DPI, DPI stages, polling, lighting and brightness (wired only, no battery) | anonymous reports |
| Razer Cobra Pro (wired + wireless) | Battery, DPI, DPI stages, polling, lighting, brightness | Eduard and anonymous reports |
| Any other Razer mouse | Nothing; detected and named, controls attempted | — |

An unverified mouse is not a broken one. Detection and naming work for any Razer mouse, and
the controls are attempted with values taken from OpenRazer's tables — they usually work. The
column is about who has actually seen it happen.

**Have a mouse that isn't verified?** The quickest way to help is in the app. Right-click the
menu bar icon and choose **Help Support This Mouse…**. It runs the same probes as the
commands below, puts every setting back, and builds the report for you. **Send** emails it to
the maintainer, or you can copy it or open a GitHub issue with it. If part of your mouse is
already verified, the test lists what works and offers to check only what's missing. It also
says which of the mouse's other connections (cable, dongle, Bluetooth) still need a report. On
a verified mouse the item reads **Test This Mouse…**. The window says no test is needed, but you
can still run one to confirm it works on your firmware. The full
test needs the dongle or a cable. A mouse on Bluetooth gets a shorter test. It reads first,
then offers to check DPI and lighting. Then it can record what the DPI button sends.

You don't have to find the menu item. When an unverified mouse connects by cable or dongle,
MacRazer asks once, when no other window is open. A partly verified mouse is asked about just
what's missing. A mouse verified on one connection but not another (say, the dongle but not
the cable or Bluetooth) gets a note telling you which and how to switch. If you say Not Now, it reminds you once a
week later and then stops. A card at the top of the popover offers the same test until you send
a report or hide it. "Don't ask for this mouse" stops both for that model. If the mouse is
plugged in before Input Monitoring is allowed, the window starts with that permission. To turn
all of this off, use Settings › General › **Ask me to help test my mouse**.

### What a device report contains

You can read the whole report on the last screen before it goes anywhere.

- The mouse's name, product ID and firmware version, and whether it's on a cable or the dongle.
- Its USB interfaces: product IDs, usage pages and report sizes.
- What each step found: which transaction ids the mouse answered to, the battery level, the
  DPI and polling rate it read and wrote back, and the lighting brightness. Every command the
  test sent is listed, with the first 8 bytes of each answer.
- Whether the mouse answers about 30 more read-only commands: newer polling rates, the sleep
  timer, scroll wheel settings, profiles stored in the mouse, saved button functions and each
  lighting zone. These only read, so nothing on the mouse changes. They show which features
  are worth adding for it.
- If the mouse keeps a button function table, every entry in it. With the buttons you press,
  that is most of what's needed to remap them.
- If no transaction id answers, whether the mouse's other interfaces do.
- From the Bluetooth test: the Bluetooth services the mouse has, its standard battery level,
  and which of Razer's Bluetooth commands it answers, button table included.
- Which extra buttons you pressed during the button step, and how many you pressed that
  didn't show up, if you say. On a cable or dongle, also a timeline of the step: when each
  press came, counted from the step opening, and any change of the mouse's DPI or profile
  slot meanwhile. That shows buttons that change DPI inside the mouse. Never the time of day.
- The app and macOS versions.
- Only if you fill them in: a comment, a name to credit, and an email address for a reply.

Never in it: the mouse's serial number, or anything else about your Mac.

Where it goes depends on the button. **Copy** puts it on your clipboard. **Open GitHub issue**
makes it public, so it leaves out your email address. **Send** emails it to the maintainer
through a small Cloudflare Worker, which keeps nothing but a count of reports per day. Its code
is in a private repository, and builds from this repository don't have Send: they offer Copy
and the GitHub issue instead.

Adding a model is a small change to a registry plus on-hardware verification. See
[CONTRIBUTING.md](CONTRIBUTING.md).

### Gesture mode

In Configure Buttons, any extra button can be set to **Gesture…**. Hold the button and move
the mouse up, down, left or right, and that direction's action runs. Press and release without
moving and the **Click** action runs.

- **Defaults** when you choose Gesture…: up Mission Control, down Launchpad, left the next
  Space, right the previous Space. Left and right move the Spaces the way a trackpad does, as
  if you grabbed the desktop and moved it; swap the two Space slots if you prefer it the other
  way. Click is what the button did before (Back still goes back, the wheel click still
  middle-clicks). Choosing Gesture… again reopens the editor with your choices kept.
- **Each of the five slots** takes any ordinary action: a shortcut preset, Launchpad, a
  recorded shortcut, a mouse click, a media key, or None. A gesture can't be nested inside a
  gesture.
- **Other actions fire once per hold**, as soon as the movement along the stronger axis reaches
  50 points, not at release. This is what Launchpad, a custom shortcut, a media key or a mouse
  click in a slot does. Going right and then back again counts as no movement, so it is still
  a click.
- **Mission Control, Space Left and Space Right follow the pointer.** In a gesture, these
  presets don't type a shortcut. MacRazer sends the same kind of swipe events a trackpad does,
  so the Spaces transition or Mission Control moves with the pointer while you hold the
  button, and finishes or snaps back when you release. With the default slots the desktop
  moves with your hand, as on a trackpad. A flick finishes it even if it hasn't gone far;
  moving back to where you started cancels it.
  - Nothing happens until the pointer has moved 12 points. Then the stronger axis is locked for
    the rest of the hold, as on a trackpad. A hold that starts towards another action can still
    turn into a swipe until that action fires at 50 points.
  - Which way is forward follows your slots: moving towards the slot that holds Space Left goes
    to the Space on the left, whichever slot that is. You can move back past the start into the
    opposite slot's swipe only when that slot holds the same swipe the other way (Space Right
    opposite Space Left, App Exposé opposite Mission Control). Otherwise the swipe stops at its
    start: you can take it back, but not turn it into something else. With the defaults, a
    swipe up taken back down stops at the start rather than opening Launchpad.
  - **App Exposé** follows the pointer too.
  - **Each one needs its trackpad gesture.** The Dock ignores the swipe while its gesture is
    off in System Settings › Trackpad › More Gestures: Mission Control, Swipe between
    full-screen applications for the Spaces, and App Exposé, which is off out of the box. While
    one is off, its preset in a slot is its keyboard shortcut (⌃↑, ⌃←, ⌃→ or ⌃↓), fired once
    at 50 points. MacRazer looks at these settings each time you press the button.
  - How far you have to move scales with the screen under the pointer: about one screen width
    for a Space, and the screen's height for Mission Control. These numbers are untuned
    starting points.
  - **On macOS 27 and later** the event fields above are ignored. macOS reads the swipe from an
    IOHIDEvent attached to the event instead, so MacRazer sends it that way there, through
    private IOKit and SkyLight calls it looks up at run time. macOS 27 reads that swipe's sign
    by the Natural scrolling setting, which MacRazer reads as each swipe begins, so the
    direction still follows your slots. If one of those calls is missing, the presets go back
    to sending their keyboard shortcuts (⌃↑, ⌃↓, ⌃←, ⌃→). They then fire once at 50 points
    like any other action, and have to be on in System Settings › Keyboard › Keyboard
    Shortcuts › Mission Control. App Exposé ⌃↓ is also a new preset in every button's Shortcut
    menu.
  - The event formats are undocumented macOS behaviour. They were learned from
    [Mac Mouse Fix](https://github.com/noah-nuebling/mac-mouse-fix), the macOS 27 sign from
    [OpenLogi](https://github.com/AprilNEA/OpenLogi) (see [NOTICE.md](NOTICE.md)), and written
    independently here; no code from either is used.
  - **Tried on real hardware** on macOS 26.3: the Spaces animation follows the pointer for
    horizontal swipes, and a vertical swipe was driven. App Exposé as a swipe did nothing
    there, with its trackpad gesture off, which is why it falls back to the shortcut. On macOS
    27.2.1, with a Cobra HyperSpeed over Bluetooth, the Spaces and Mission Control swipes
    follow the pointer too, and did nothing with their trackpad gestures off. Falling back to
    the shortcuts then is covered by unit tests but not yet tried on the mouse. Not yet tried
    on macOS 27: App Exposé as a swipe with its trackpad gesture on, and Natural scrolling
    turned off.
  - **Turning it off.** The gesture editor has a checkbox, "Mission Control and Spaces follow
    the pointer", on by default and shown only where macOS can do these swipes. Off, in a
    gesture Mission Control, App Exposé and the two Space presets fire once as their keyboard
    shortcuts when the pointer has moved 50 points, like any other action, for mouse buttons
    and for the DPI button's long press alike. It is one setting for the app, not per mouse and
    not part of a profile. Changing it during a hold ends the hold and cancels an open swipe.
- **Launchpad** has no keyboard shortcut, so MacRazer opens the app itself. On macOS 26 that is
  **Apps**, which replaced Launchpad, and the menus call it that. It's in every button's
  Shortcut menu, next to the system presets, not only in a gesture.
- **The pointer is not frozen** while you hold the button; it moves as usual. The button's own
  press, drag events and release are swallowed, so the app under the pointer doesn't see them.
- **Only the extra buttons** (the ones macOS reports as "other" mouse buttons) can be gestures,
  not the left and right buttons. The Click action fires when the button comes back up, so a
  gesture button can't be held to drag. The Cobra HyperSpeed's DPI button can be a gesture too,
  over Bluetooth or on its USB cable (see [The DPI button](#the-dpi-button)).
- Like every remap, it works while MacRazer is running and the mouse is connected, and needs
  Accessibility. MacRazer only watches pointer drags while at least one button is a gesture.

### Naga side buttons

Experimental, for the **Naga V2 HyperSpeed** on its dongle and over Bluetooth, and the
**Naga V3 Pro** over Bluetooth. Their twelve side buttons type 1 to 0, minus and equals.
Configure Buttons lists them as Side 1 to Side 12, and each can get any action but Gesture. A
button left on None types its number as before.

macOS can't tell which device typed a key, so MacRazer also listens to the mouse itself and
compares the hardware timestamps of the two. A key that came from the side button within a few
milliseconds is swallowed and runs the action. Every other key goes through untouched, your
keyboard's included. It needs Accessibility and Input Monitoring.

- **It can miss now and then.** If macOS hands over the key before MacRazer hears it from the
  mouse, the number is typed and the action doesn't run. MacRazer never holds keys back to wait.
- **Keys held on the keyboard aren't added.** Hold Shift and press a side button set to "a", and
  you get "a". Mouse button mappings work the same way.
- **Side buttons set to other keys in the mouse** (on Windows, say) aren't seen. The device test
  shows what each button really sends.
- Password fields hide keys from every app, so a side button types its number there.
- Games, virtual machines and remote desktop tools that read the keyboard directly still see the
  numbers.
- On the Naga V2 HyperSpeed's dongle it hasn't been tried yet, and a keyboard paired to the same
  receiver may have its number keys taken for side buttons.

### The DPI button

Over Bluetooth, the DPI button of the **Basilisk V3 X HyperSpeed**, the **Basilisk X
HyperSpeed** and the **Cobra HyperSpeed** can be set to another action, and so can the Cobra's on its USB cable, through
driver mode alone (see *On the USB cable* below). It's a section of Configure Buttons that
appears only for those mice on those links. Over Bluetooth, a function the mouse can do itself
(DPI Cycle, a mouse button, a keyboard shortcut it can type) is written to the button's entry
(`0x60`) in the mouse's function table, and keeps working without MacRazer. The mice differ
in what else they take and how MacRazer carries it out:

- **Basilisk V3 X:** Double Click and the media keys, as before. The mouse types **F20** and
  MacRazer turns it into the action, which needs Accessibility and Input Monitoring. On
  the dongle nothing turns F20 back into the action, so choose **DPI Cycle (default)** before
  you switch.
- **Basilisk X HyperSpeed:** the same as the Basilisk V3 X. This is experimental: a test report
  shows its button is set up the same way, but nobody has tried it on a real mouse yet.
- **Cobra HyperSpeed:** also Launchpad, keys the mouse can't type, and **Gesture…**, through
  the mouse's **driver mode**, described next. Its entry keeps DPI Cycle, so with MacRazer
  closed the button cycles DPI as it came.

The **Basilisk V3 Pro** has the same section over Bluetooth for its **big side button** (entry
`0x0F`), not its DPI button. From the factory it's a DPI clutch: the mouse drops to a lower DPI
while it's held and sends the Mac nothing. It takes what the Basilisk V3 X's DPI button takes, in
the same way, and **DPI Clutch (default)** puts back the factory function the mouse itself names.
Double Click and the media keys work over Bluetooth only: on the dongle or the cable the button
would just type F20, so put the clutch back before you switch.
This is experimental: one owner has tried it, and could set the button to other actions.

#### Why the Cobra needs driver mode

The Cobra HyperSpeed's DPI button is a tap/hold button: a short press cycles DPI, and a long
press invokes a function only Synapse knows. So in normal mode whatever is in entry `0x60` only
fires when a **short press is released**, and a hold can't be seen. The long press has its own
entry, `0x80`, off from the factory.

The mouse also supports Razer's **device mode** over Bluetooth (read `01 82 00 00`, set
`01 02 00 00` with `03 00` for driver mode and `00 00` for normal). In driver mode the firmware
stops acting on the DPI button and reports it as "private keys" in HID input report 4:

- **Key `0xD2`** goes down when the firmware recognises a long press, about a second after the
  press, and stays down until the button is released. The delay is the firmware's, and MacRazer
  can't shorten it.
- **Key `0x52`** arrives as a pulse of about 55 ms when a short press is released.

#### What you get on the Cobra over Bluetooth

- **Gesture: hold the button until the gesture starts (about a second), then swipe.** It is a
  true hold that lasts until you release. Mission Control and the Spaces follow the pointer as
  in [Gesture mode](#gesture-mode), and other actions fire once. A new DPI gesture has the same
  swipes as any other: up Mission Control, down Launchpad, left the next Space, right the
  previous Space.
- **A short press** runs the gesture's **Click** slot, where **DPI Cycle** and **None** are
  separate choices. With DPI Cycle, what a new gesture starts with, MacRazer cycles the DPI
  stage itself, because in driver mode the firmware no longer does: it reads the stage table,
  moves to the next stage (the first after the last) and writes it back. So making the button
  a gesture doesn't take DPI cycling away from it. With None a short press does nothing, and a
  gesture you set that way keeps it. A swipe direction can hold DPI Cycle too.
- **A long press released without a swipe** runs the gesture's **Hold** slot, once, when you
  let go. It offers the same choices as Click and starts as None. If a swipe started, Hold
  doesn't run, and neither does it when something else ends the hold first (a disconnect,
  driver mode lost, a pause, another button). Only this button has Hold: any other button's
  press without a swipe is its Click.
- **Other actions** on the DPI button (a media key, Double Click, Launchpad, a key the mouse
  can't type) fire on the short press, and on a long press as soon as the mouse recognises it,
  about a second in, while you still hold the button: once, and not again when you let go.

How driver mode is handled:

- **When it is on.** Only while the Cobra is connected over Bluetooth or its USB cable (not
  the dongle), the DPI button has an action MacRazer carries out, and Accessibility and Input
  Monitoring are both granted (without them the button keeps cycling DPI in the firmware rather
  than doing nothing). The section shows where it stands, and why when it couldn't be set.
- **Accessibility applies at once; Input Monitoring needs a reopen.** MacRazer looks at the
  permissions again when the popover or the Buttons page opens, and every 3 seconds while one
  of the two is all that is missing. Input Monitoring turned on while MacRazer runs takes effect
  only once it is reopened (seen on macOS 26.3), so the section says so and has a **Reopen
  MacRazer** button, which quits the way Quit does (driver mode is given back first) and opens
  the app again. The first time MacRazer finds Input Monitoring is what the DPI button is
  missing, it asks macOS for it, so that macOS lists MacRazer there with a switch. On a Mac
  with macOS 27.2.1 and an ad-hoc signed build, after a `tccutil reset`, MacRazer still did
  not appear in the list and had to be added with the + button; the cause is not established.
- **It doesn't last, and MacRazer keeps it up.** The mouse falls back to normal mode when it
  sleeps, reconnects or is switched off and on. MacRazer sets it again on each new connection
  and after each wake (reading first), reads it about every 30 seconds to put it back if it
  fell out, and retries a failed change at most three times per connection.
- **It is checked again as the mouse wakes.** Just after waking, the Cobra accepts driver mode
  and reads it back, then resets itself to normal mode a few hundred milliseconds later as it
  finishes starting up. Before this was known, gestures stopped working and the button cycled
  DPI in the firmware until the next check, up to 30 seconds later. So after setting driver
  mode on a new connection or after a wake, MacRazer reads it again 1 second and 3 seconds
  later and puts it back if it went (and then checks 1 and 3 seconds after that, up to three
  rounds). While driver mode is on, the mouse's own notifications that it is starting up or
  going to sleep, or that its firmware changed the DPI, also make MacRazer read the mode at
  once, at most once a second. A DPI change MacRazer made itself in the last 2 seconds (its DPI
  cycle, a DPI picked in the app) doesn't count. These are single reads, not a timer, and stop
  when the mouse disconnects or the action is cleared.
- **It is given back.** Normal mode is written back when the DPI button's action is cleared
  (DPI Cycle) and when MacRazer quits (waiting at most 3 seconds), while the mouse is
  connected. When the mouse disconnects, driver mode goes with it, so nothing is written to it
  when it comes back. If MacRazer crashes or is killed, the DPI button **does nothing** until
  the mouse sleeps, reconnects or is switched off and on, or until MacRazer runs again, reads
  the mode once and writes normal mode back.
- **On the USB cable.** Plugged in by cable, the Cobra's DPI button works through the same
  driver mode, with the same actions, gestures and Hold slot as over Bluetooth: a new gesture's
  Click is DPI Cycle, another action also fires on a long press, and unplugging the cable
  during a swipe snaps it back. The mode is set with a different command (read `00 84`, set
  `00 04` with `03 00` or `00 00`, in the cable's 90-byte report), and the keys it reports are
  the same (`0x52` short press, `0xD2` long press). The difference is that nothing is written
  to the button's entry over USB: **DPI Cycle (default)** is the firmware's own, and every
  other choice, a mouse button or a keyboard shortcut included, is carried out by MacRazer and
  needs it running with Accessibility and Input Monitoring. Tried on a real Cobra on its cable
  (macOS 27.2.1): a short press, a long press and hold and swipe work, and driver mode stayed
  on across the app's 30-second checks. **Not verified:** sleep and wake on the cable, and
  whether the "DPI Cycle (default)" label is right on the cable if you had written another
  function to the button over Bluetooth (the entry can't be read over USB).
- **On the dongle.** The DPI button is untested there, so MacRazer never turns driver mode on
  over the dongle. Unplugging the cable is fine: on a real Cobra the mouse went back to normal
  mode by itself as it moved to the dongle, and the button cycled DPI at once, with MacRazer
  running and after it quit. MacRazer still reads the mode when the dongle first answers, and
  when it quits, and writes normal mode back if it ever finds driver mode there (after a crash,
  say).

Both mice:

- **Safety.** Before every write of the entry MacRazer reads it, and if it can't confirm that
  the entry is the DPI button, or doesn't recognise what is saved there, it writes nothing.
  After a write it reads the entry back and says so if it differs. The write goes to the
  mouse's onboard profile 1, so MacRazer only writes while the mouse is on that profile and asks
  you to switch to it otherwise. The device mode is the only other thing written, and only to
  the Cobra.
- **Not supported:** the 2.4 GHz dongle. On the Cobra it's untested, so the firmware keeps the
  DPI button there (see *On the dongle* above). On the Basilisk V3 X the firmware handles the
  DPI button onboard.
- **What has been tried on a real Cobra:** the entry write, with the read before and the read
  back. A trace on a Cobra over Bluetooth captured the device mode write accepted and read back,
  the link staying stable, the two keys behaving as described and normal mode restored on quit.
  The finished feature was then used on that mouse: hold and swipe on the DPI button, the short
  press doing Click, the software DPI cycle stepping one stage per press, and the periodic
  check finding the mouse still in driver mode over a session of about an hour. A trace of the
  mouse sleeping and waking then showed driver mode lost for up to 30 seconds after a wake.
  Re-arming after sleep was fixed from that trace (see *It is checked again as the mouse
  wakes* above), and the fix itself has not been tried on the mouse yet. Not yet tried: the
  Hold slot.
- **Gesture trace.** If the DPI button or a gesture misbehaves, run
  `defaults write com.macrazer.menubar gestureDebugLog -bool true` and relaunch. MacRazer then
  writes a trace to `~/Library/Logs/MacRazer/gesture.log`: gesture holds and pointer movement,
  how dock swipes are sent on this Mac, F20 timing, the mouse's raw HID reports (never keyboard
  keys other than F13 to F20), Razer's Bluetooth characteristics, read-only probes once per
  connection, each read and write of the device mode and why (with the re-checks as the mouse
  settles and the notifications that call for one), and the private keys. The trace itself only reads from the mouse; its HID part
  needs Input Monitoring. Turn it off with `defaults delete com.macrazer.menubar gestureDebugLog`.
- The device-mode key and the private-key report format were learned from other open-source
  projects (credited in [NOTICE.md](NOTICE.md)); no code from them is used.

### Buttons MacRazer cannot see

Remapping works by watching macOS mouse events, so it can only reach buttons the mouse
actually reports to the Mac. Some buttons are handled *inside* the mouse and never send
anything — no app can detect those, MacRazer included.

The clearest example is the **Basilisk's multi-function trigger** (the third side button),
which ships assigned to **Razer Hypershift**. Hypershift is a modifier: held down, it
switches every other button to a second onboard layer. The firmware resolves that layer
itself, so pressing the trigger alone puts no report on the wire at all — verified by
watching every HID interface the mouse exposes while it was pressed.

To make it remappable, reassign it from Hypershift to a normal key or mouse button in
Razer Synapse (Windows only — Razer dropped macOS support). The assignment is stored in the
mouse's onboard memory, so it persists on the Mac afterwards and MacRazer will then see the
button like any other. MacRazer deliberately does not reprogram onboard assignments itself;
that would mean reverse-engineering Synapse, which Razer's EULA forbids.

### Known limitation: two identical mice without a hardware serial

Per-device settings (custom DPI, button remaps, battery history) are keyed by the mouse's own
serial number when it reports one, otherwise by its USB product ID. If you own **two mice of
the exact same model and that model doesn't expose a serial**, both fall back to the same
PID-based key and will share one settings/history file: there's no other stable identifier to
tell them apart. This doesn't affect mixed setups (different models, or models that do report
a serial).

## Requirements

macOS 13 Ventura or later, on Apple Silicon or Intel.

**Connect over the 2.4 GHz dongle or a USB-C cable.** That's where Razer exposes its full
control protocol. The **Cobra HyperSpeed and Basilisk V3 X HyperSpeed also work over
Bluetooth**: battery, DPI stages, brightness, a static lighting colour and the DPI button
remap. Polling rate, other
lighting effects, custom DPI values and profiles still need the dongle or a cable. The
DeathAdder V2 Pro has battery, DPI stages, brightness and a static colour over Bluetooth. The
Basilisk Mobile, Basilisk V3 Pro, Basilisk V4 HyperSpeed, Basilisk V4 Pro, Basilisk X
HyperSpeed, Cobra Pro, Naga Pro, Naga V2 HyperSpeed, Naga V3 Pro, Orochi V2, Pro Click Mini
and Pro Click V2 have battery and DPI stages over Bluetooth so far. The Basilisk V3 Pro 35K and
Pro Click have only the battery. The Naga V2 Pro has DPI stages, and its battery isn't confirmed yet. MacRazer
asks for Bluetooth access the first time it finds the mouse there.

Other models are a plain pointer over Bluetooth, so MacRazer can't read or change anything.
If your mouse has a mode switch, set it to 2.4 GHz. MacRazer tells you when it sees your
mouse on Bluetooth.

## Install

The quickest way is one line in Terminal:

```sh
curl -fsSL https://macrazer.com/install.sh | bash
```

It downloads the latest release from GitHub, checks it against GitHub's SHA-256 checksum,
puts MacRazer into Applications and opens it. A file curl downloads isn't marked as coming
from the internet, so macOS doesn't stop the first launch with "MacRazer Not Opened" and
there's no trip to Privacy & Security. It's the same build as the DMG, not re-signed or
changed. Run it again later and it updates the copy you have. On a standard (non-admin)
account it installs to `~/Applications` instead. [Read the script](https://macrazer.com/install.sh)
first if you like: it's short, plain bash.

### Or install it by hand

Download [`MacRazer.dmg`](https://reports.macrazer.com/v1/download?via=site&page=readme)
(release notes on the [latest release](../../releases/latest) page), open it, and drag
**MacRazer** into Applications.

This build is unsigned (no paid Apple Developer ID), so the first time you open it macOS
blocks it. You'll see "MacRazer Not Opened" with only a **Done** button, or on older macOS
"cannot be opened because it is from an unidentified developer" or "is damaged and can't be
opened". It's the standard warning for any app without a paid Apple Developer ID, not a real
problem. To open it anyway, do **one** of:

- Click **Done**, then go to System Settings > Privacy & Security, scroll to the bottom and
  click **Open Anyway** next to the MacRazer message. Confirm with your password or Touch ID.
- Or, from Terminal: `xattr -cr /Applications/MacRazer.app`, then open it normally.
- On macOS 14 and earlier you can also right-click (or Control-click) **MacRazer.app** in
  Finder, choose **Open**, then **Open** again. macOS 15 removed this shortcut.

You only need to do this once. Getting rid of this step for good needs a paid Apple Developer
ID ($99 a year). If you'd like to help with that, tips go to
[ko-fi.com/sorcrr](https://ko-fi.com/sorcrr).

### First launch

Either way, from then on it launches like any other app. It will ask for **Input Monitoring**
permission (and **Accessibility** for button remapping or scroll reversal); see [Permissions](#permissions)
below.

## Build and run

To build from source: Xcode 16 / Swift 6.1.

```sh
# Run the menu bar app directly (easiest while developing; uses your Terminal's permissions):
swift run MacRazer

# Or build a standalone .app:
./Scripts/setup-signing.sh      # one-time: a stable self-signed identity (see Permissions)
./Scripts/build-app.sh          # produces "MacRazer.app", versioned "<version>-dev"
open "MacRazer.app"
```

The screenshots in this README and on the website come from preview data, no mouse needed:
`./Scripts/render-screenshots.sh` writes them all to `dist/screenshots/`.

## Permissions

- **Input Monitoring** is required to send and receive HID reports to the mouse. The app
  requests it on launch; grant it in System Settings > Privacy & Security > Input Monitoring.
  It is also what lets MacRazer see the DPI button's private keys on the Cobra (see
  [The DPI button](#the-dpi-button)), and how it tells a Naga's side buttons from
  your keyboard (see [Naga side buttons](#naga-side-buttons)), over Bluetooth too. Granted
  while MacRazer runs, it takes effect once MacRazer is reopened.
- **Accessibility** is required for button remapping and scroll reversal (the event tap). The remap screen
  has a button to open the right settings pane.

macOS binds a permission grant to the app's code signature. An ad-hoc build gets a new
signature on every rebuild, which resets the grant, so either run `Scripts/setup-signing.sh`
once (it creates a stable self-signed identity that `build-app.sh` then uses) or develop with
`swift run MacRazer`, which inherits your Terminal's grants.

If a build seems to stop dead at the codesigning step, it hasn't crashed: macOS is showing a
keychain prompt for the signing key (the build script says so once it has been waiting a few
seconds). Click **Always Allow** (not Allow), then run `Scripts/setup-signing.sh --repair`
once to grant codesign standing access so nothing prompts again.

## Command-line diagnostics

The same binary runs read-only probes when given a subcommand (handy for verifying a new
mouse). Run these from a terminal:

```sh
swift run MacRazer info                 # list the mouse's HID interfaces
swift run MacRazer battery              # read battery %
swift run MacRazer dpi [x] [y]          # read or set DPI
swift run MacRazer poll [125|500|1000]  # read or set polling rate
swift run MacRazer idle [seconds]       # read or set the idle time before sleep (60-900)
swift run MacRazer lowbattery [percent] # read or set the low battery threshold (5-25)
swift run MacRazer rgb static ff0000    # static colour (or: spectrum | wave [speed] | off)
swift run MacRazer rgb breathing ff0000 # breathing (two colours for dual, none for random)
swift run MacRazer brightness [0-100]   # read or set LED brightness
swift run MacRazer discover             # which transaction ids the mouse answers to
swift run MacRazer devicetest           # the in-app device test, printed as JSON
MacRazer.app/Contents/MacOS/MacRazer bluetoothtest  # the read-only Bluetooth test (quit the app first)
```

## How it works

The mouse speaks Razer's HID protocol. We did not reverse-engineer it: the command bytes were
ported from OpenRazer's Linux driver and reimplemented in Swift over Apple's IOKit HID
Manager. No kernel extension is needed because Razer mice respond to standard USB HID feature
reports that any userspace process can send.

Full details, including the protocol, the per-device hardware quirks, and a file-by-file map,
are in [Documentation/DOCUMENTATION.md](Documentation/DOCUMENTATION.md). The complete feature history is in
[CHANGELOG.md](CHANGELOG.md).

## Built with

MacRazer was built with [Hiveship](https://hiveship.app/), an issue tracker for planning work,
tracking bugs, and handing issues to coding agents as well as the people on your team.

## Contributing

Pull requests are welcome, especially **device profiles** so this works on more Razer mice.
See [CONTRIBUTING.md](CONTRIBUTING.md).

## License

GPL-2.0-or-later, see [LICENSE](LICENSE). The project is GPL because its HID protocol is
derived from OpenRazer. Full attribution and the trademark notice are in [NOTICE.md](NOTICE.md).

## Support

This is a free, unpaid community project. If it is useful to you, you can leave a tip:
[ko-fi.com/sorcrr](https://ko-fi.com/sorcrr). The first goal is an Apple Developer ID ($99 a
year), so MacRazer can be signed and opens without the security warning.
