// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import Foundation
import os

/// Which body shape `MenuBarIcon.mouseModel` draws, grouped by physical chassis rather than
/// by SKU — wired/wireless variants of the same mouse share a shape. Lives in the registry
/// (not the drawing code) so adding a mouse is a one-row change.
enum RazerMouseSilhouette {
    case cobra
    case cobraPro
    case atheris
}

/// How this PID reaches the Mac. A PID identifies the *link*, not just the mouse — wireless
/// models enumerate under a different PID when plugged in by cable — so the registry knows
/// which one each row is. Drives the "Wired"/"2.4 GHz" chip in the header; guessing it from
/// side effects (the old `charging ⇒ wired` heuristic) mislabeled every wired-only mouse as
/// "2.4 GHz", since a wired mouse never reports charging.
enum RazerConnection {
    case wired
    case wirelessDongle
    /// Razer's vendor GATT service (`BLEProtocol`). These PIDs come from the Bluetooth
    /// vendor id 0x068E, not USB's 0x1532, except on the Naga Pro, which keeps that one.
    case bluetooth

    /// The link's chip wording, in the popover and the support prompt.
    var label: String {
        switch self {
        case .wired: return "Wired"
        case .wirelessDongle: return "2.4 GHz"
        case .bluetooth: return "Bluetooth"
        }
    }

    /// The chip for a model the registry doesn't know: true for both a cable and a dongle.
    static let unknownLabel = "USB"
}

/// The controls the device test checks one by one, in the order it runs them. Identify always
/// runs, and the button step is information only, so neither is here.
enum RazerFeature: String, CaseIterable {
    case battery, dpi, polling, lighting

    /// The step's name, as the test and the report spell it.
    var label: String {
        switch self {
        case .battery: return "Battery"
        case .dpi: return "DPI"
        case .polling: return "Polling rate"
        case .lighting: return "Lighting"
        }
    }
}

/// Minimal registry of Razer mice. The connected device reports its own name via the USB
/// product string, so detection works for ANY Razer mouse; this table adds per-model
/// capabilities (verified protocol, battery, lighting, max DPI), protocol quirks
/// (transaction id), and presentation (silhouette) so adding a model is one row here —
/// not edits scattered across the transport, commands, and drawing code.
///
/// To extend support to more models, port their specifics from OpenRazer
/// (daemon `mouse.py` METHODS/DPI_MAX, driver `razermouse_driver.c`) and add them here.
struct RazerDeviceInfo {
    let pid: Int
    let name: String
    /// What this link still needs a report for, in test order. Empty means fully supported.
    /// A feature listed here can still be offered in the UI (`hasLighting` decides that); this
    /// only says nobody has shown it working on hardware yet, so the device test asks for it.
    /// This is what the build shipped with. The online support list can narrow it, so ask
    /// `RazerDevices.unverified(pid:)` for what still needs a report.
    let unverified: [RazerFeature]
    var fullySupported: Bool { unverified.isEmpty }
    let hasBattery: Bool
    let hasLighting: Bool
    let maxDPI: Int
    /// The `transaction_id.id` byte OpenRazer stamps on this model's standard/misc commands
    /// (serial, DPI, polling, battery — `razermouse_driver.c`, per-PID switch in each
    /// command function). Wrong id → the firmware may ignore or NAK the command.
    let transactionId: UInt8
    /// The id for extended-matrix commands (class 0x0F: lighting effects + brightness).
    /// OpenRazer splits some models per command class — the plain Cobra uses 0xFF for misc
    /// but 0x1f for every extended-matrix command — so one id per model can't represent it.
    let matrixTransactionId: UInt8
    /// Per-command exceptions the class split can't express, keyed by
    /// `commandClass << 8 | commandId`. The Basilisk V3 uses 0x1f everywhere except the
    /// DPI-stages pair (0x04/0x06 and 0x04/0x86), which it shares with the plain Cobra's
    /// 0xFF group.
    var transactionOverrides: [UInt16: UInt8] = [:]
    /// Its id worked on one unit, but sources disagree on it, so a silent mouse still gets
    /// `HIDDevice.findAnsweringLink`'s search even though the row is verified.
    var idMayDiffer = false
    /// Which LED group answers the extended-matrix *brightness* commands (class 0x0F,
    /// 0x04/0x84). Not the same id the effect commands take: the Cobra family drives
    /// effects as one group via ZERO_LED but only answers brightness on LOGO_LED, and the
    /// Basilisk V3 X HyperSpeed — whose only lit zone is the scroll wheel — answers on
    /// SCROLL_LED and returns FAILURE (0x03) for LOGO, ZERO and BACKLIGHT alike
    /// (hardware-verified via the `brightness` probe).
    /// The default is LOGO_LED, verified by the `brightness` probe on the Cobra family and on
    /// the Viper Ultimate (#6). It is an assumption on every other lit model here. A wrong id
    /// does not error, the slider just stops working, so a model gaining lighting support
    /// should be swept with `swift run MacRazer brightness` rather than inheriting this.
    var brightnessLed: UInt8 = Razer.logoLed
    /// The LED a brightness read asks, when it isn't `brightnessLed`. The Basilisk V4 HyperSpeed
    /// takes brightness writes and effects on ZERO_LED but only answers a read on 0x0A
    /// (openrazer/openrazer#2959, from USB captures of Synapse 4). Nil reads `brightnessLed`.
    var brightnessReadLed: UInt8? = nil
    /// Further lit zones that take their own brightness, written after `brightnessLed` so
    /// the slider moves the whole mouse. Reads and the write check use `brightnessLed` alone, except on
    /// models in `separateLights`, where every light is read.
    /// The Nagas light the logo, scroll wheel and side panel, and all three answer.
    var extraBrightnessLeds: [UInt8] = []
    let connection: RazerConnection
    let silhouette: RazerMouseSilhouette
    /// Model key for the learned per-percent discharge curve (see `DischargeCurveModel`), or nil
    /// if this model isn't covered — its cell/firmware behavior is unverified and likely
    /// different, so it stays on the generic linear-rate estimate. Shared across every PID/
    /// serial of a covered model (one shared key) so data accumulates faster than a per-unit or
    /// per-PID table would.
    let dischargeCurveModelKey: String?
    /// The DPI button can be rebound over Bluetooth: entry 0x60 of the mouse's function table
    /// (`BLEProtocol.Key.dpiButtonGet`). Firmware functions are written there. Any other action
    /// makes the button type F20 for `ButtonRemapper` to turn into it, or, on a mouse with
    /// `dpiButtonPrivateKeys`, leaves DPI Cycle there and goes through driver mode instead.
    var supportsDpiButtonBinding = false
    /// Which button that is: another entry of the same table on the Basilisk V3 Pro.
    var onboardButton: OnboardButton = .dpiCycle
    /// The DPI button reports itself as private keys in driver mode, so MacRazer handles it
    /// there instead of through F20 (`ButtonRemapper`, `MouseController.setDpiDriverModeWanted`).
    ///
    /// Seen on a Cobra HyperSpeed over Bluetooth with `GestureDebugLog`. In normal mode the
    /// DPI button is a tap and hold button in the firmware: entry 0x60 fires as a 50 ms pulse
    /// when a short press is released, and a long hold fires entry 0x80, which is off from the
    /// factory (`00 01 00`). So whatever 0x60 holds, F20 included, no hold of the button can
    /// be seen. In driver mode (`BLEProtocol.DeviceMode`, written and read back on that mouse,
    /// its link staying up, and normal mode restored after) the firmware stops acting on the
    /// button and reports it in HID input report 4 instead: `short` (Synapse's "DPI cycle"
    /// key) when a short press is released, then nothing held 55 ms later; `long` (its "AI
    /// launcher" key) once the firmware recognises a long press, about a second after it
    /// began, and nothing held exactly when the button comes up. That is a true hold with a
    /// true release. The firmware no longer cycles DPI itself in driver mode, so MacRazer
    /// does that on a short press (`MouseController.cycleDpiStage`).
    ///
    /// What the hardware does wins over what the protocol suggests: another project saw its
    /// Bluetooth link fail when writing driver mode on a Basilisk V3 X HyperSpeed, so this is
    /// set only for a mouse seen doing all of the above.
    ///
    /// On a cable or dongle the same mode is command 00/04 (`RazerCommands.setDeviceMode`), and
    /// the keys come in report 4 of the mouse's keyboard interface (`PrivateKeyInterface`). The
    /// Cobra HyperSpeed's cable (0x00DA) took driver mode, read it back and went back to normal
    /// mode, and a trace of real presses showed its button sends the same keys there as over
    /// Bluetooth. Such a row has no `supportsDpiButtonBinding`: nothing is written to the
    /// button's entry, so only actions MacRazer carries out are offered beside DPI Cycle. Its
    /// dongle (0x00DB) isn't set: nothing has been tried on it.
    var dpiButtonPrivateKeys: DpiButtonPrivateKeys? = nil
    /// The Basilisk V3 X's Multi-function (HyperShift) trigger, an onboard modifier that sends
    /// macOS nothing while it's set to Hypershift, on its dongle or over Bluetooth. The Buttons
    /// page says so.
    var hasMultiFunctionTrigger = false
    var supportsSleepTimeout = false
    /// The mouse takes OpenRazer's `device_idle_time` (class 0x07, ids 0x03 / 0x83) over USB:
    /// the seconds before it goes into powersave, 60 to 900. The same setting as
    /// `supportsSleepTimeout`, which is the Bluetooth command for it. Only where
    /// razermouse_driver.c's `razer_attr_{read,write}_device_idle_time` list the PID, and the
    /// ids there are the ones this row sends (`transactionId`, no override). Checked on the
    /// Viper Ultimate dongle (0x007B, 2026-12-07: 60, 75, 120 and 900 s each read back, and at
    /// 60 s the mouse went dark after about a minute); its cable (0x007A) is untested.
    var supportsIdleTime = false
    /// The mouse takes OpenRazer's `charge_low_threshold` (class 0x07, ids 0x01 / 0x81) over
    /// USB: the charge at which it flags a low battery, 5% to 25% (`RazerCommands`). Only
    /// where `razer_attr_{read,write}_charge_low_threshold` list the PID, with the id this row
    /// sends. Checked on the Viper Ultimate dongle (0x007B, 2026-12-07: 15, 20 and 25% each
    /// read back); its cable (0x007A) is untested, as is what the mouse does at the threshold.
    var supportsLowBatteryThreshold = false
    /// Read the side buttons' entries in the mouse's function table over Bluetooth and offer to
    /// put them back when something (Razer Synapse) saved other functions there
    /// (`SideButtonReset`). Off for any mouse whose side-button remaps MacRazer writes to that
    /// table itself (#55). The DPI button's entry (0x60, `supportsDpiButtonBinding`) is not a
    /// side button's, so a mouse can have both: neither reads or writes the other's entries.
    var detectsOnboardSideButtonRemaps = false
    /// The same reset over USB (read class 0x02/0x8C, write class 0x02/0x0C). Only models whose
    /// table answered both and whose write was confirmed by read-back. The read and write go to
    /// the profile slot 05/84 names (slot 1 when it names none), and to no other slot.
    var resetsOnboardSideButtonsOverUSB = false
    var supportsStageEditing = false
    /// Read brightness back after setting it, and treat a mismatch as a failed write.
    var verifiesBrightnessWrite = false
    /// False for a light that takes effects but has no brightness: every LED group refuses
    /// it (the Pro Click V2 Vertical Edition). The popover hides the slider, the poll skips
    /// the read, a profile doesn't count the write, and the device test's Identify doesn't
    /// expect a brightness answer.
    var hasBrightness = true
    /// False for a wireless mouse that never connects by cable (the AA-cell ones), so the
    /// device test and the support prompt don't ask for a cable test it can't have.
    var hasCableLink = true
    /// False for a mouse that runs on an AA cell: it refuses the charging read every time
    /// (0x05), so the poll skips it. Not the same as `hasCableLink`: the HyperFlux V2 mat has
    /// no cable mode but charges the mouse on it.
    var canCharge = true
    /// True for a mouse whose classic polling command answers "not supported" (0x05). These
    /// take OpenRazer's polling_rate2 pair instead (`RazerCommands.getPollingRate2`). USB only:
    /// Bluetooth has no polling command at all.
    var usesPollingRate2 = false
    /// The polling command, when it is neither the classic one nor polling_rate2
    /// (`pollingCommand(pid:)`). Nil follows `usesPollingRate2`.
    var pollingCommand: PollingCommand? = nil
    /// True for a mouse on the classic command that also answers the polling_rate2 read. The
    /// device test then tries a rate above 1000 Hz with it too
    /// (`DeviceTestSteps.pollingWithFasterCheck`), to find out whether the row can move to
    /// `usesPollingRate2`. Nothing outside the test sends it.
    var testsPollingRate2 = false
    /// The highest rate the picker offers. 1000 Hz unless the vendor spec or a report shows
    /// more; only a polling_rate2 mouse can go past it. A top that's too high only costs
    /// failed writes: each change is read back, so a rate the mouse can't take shows as a
    /// failure rather than landing as something else. Each row says where its top comes from.
    var maxPollingRate = 1000
    /// True for a mouse that keeps one DPI axis and reads Y back as 0 (the Basilisk
    /// Essential). The device test then confirms a DPI write on X alone. Only from a report.
    var singleAxisDPI = false
    /// True for an older mouse that takes its DPI as one byte per axis
    /// (`RazerCommands.setDPIOneByte`) and refuses the usual DPI command. It has no stage table
    /// the app can read, so nothing asks for one or offers to edit it. OpenRazer lists which
    /// mice these are. USB only.
    var usesOneByteDPI = false
    /// True when the stage table the mouse answers with isn't the one its DPI button steps
    /// through (the Basilisk Essential). The chips still show the table, but the popover
    /// doesn't offer to edit it, since an edit wouldn't change what the button does.
    var buttonIgnoresStageTable = false
    /// True on a link whose reports show it refusing a polling write, or acknowledging one and
    /// keeping its old rate. The popover hides the picker there and a profile doesn't write the
    /// rate. The device test still tries it, so a report can lift this.
    var ignoresPollingWrites = false
    /// True for a mouse whose light has one colour of its own (the DeathAdder Essential's is
    /// green): only brightness changes it, so the popover hides colours and effects.
    var fixedColor = false
    /// The lighting effects the firmware has, like an accessory's (`RazerAccessoryInfo.effects`).
    /// Every one by default; fewer only from OpenRazer or a report (the Basilisk Mobile has a
    /// static colour and off). The picker offers these, and any other effect (from a profile,
    /// or a mouse before) lands as the static colour.
    var effects: [LightingEffect] = LightingEffect.allCases
    /// What the mouse itself doesn't have: no battery on a wired-only mouse, no lights on an
    /// unlit one. The device test still shows that step, says so, and moves on without
    /// touching the mouse. Only from a report or the vendor spec, never from `hasBattery` or
    /// `hasLighting`, which also cover a mouse whose battery or lights the app can't drive yet.
    var notOnMouse: Set<RazerFeature> = []
    /// The model this row belongs with, when its name alone can't say: two generations that
    /// report the same name (the DeathAdder V3 Pro's) would otherwise pair one's cable with
    /// the other's dongle. Nil means the name without its link in brackets. Only for pairing
    /// rows; usage stats and the UI still use `name`.
    var model: String? = nil
    /// True for a mouse whose side keypad plates type keyboard keys (1, 2, 3 and on), not
    /// mouse buttons. One Naga Trinity report read ids 80-86 of its button table (on slot 1,
    /// not the slot in use) as keyboard keys 1-7, likely the 7 button ring. The event tap
    /// can't tell those keys from the real keyboard, so the Buttons page never hears them and
    /// says so instead. Remapping them needs a write to the mouse's own button table over
    /// USB, which no report has confirmed. Its device test also reads those entries on the
    /// slot in use (`DeviceTestSteps.readSideKeypad`), to find out where a write would go.
    var sideKeysTypeNumbers = false
}

enum RazerDevices {
    static let vendorID = 0x1532

    static let known: [RazerDeviceInfo] = [
        // 0x1f throughout: hardware-verified on the HyperSpeed (both PIDs), and what
        // OpenRazer uses for the whole Cobra Pro family.
        // The light underneath (0x0A) keeps its own brightness. With only LOGO written it stayed
        // lit at 0% on the cable, dongle and Bluetooth (email with a photo, 2026-12-12, credit
        // Eduard). Colours reach it through ZERO_LED. Writing 0x0A is hardware-verified: read
        // back on the dongle, and seen going dark over Bluetooth.
        .init(pid: 0x00DB, name: "Razer Cobra HyperSpeed", unverified: [], hasBattery: true, hasLighting: true, maxDPI: 26000, transactionId: 0x1f, matrixTransactionId: 0x1f, extraBrightnessLeds: [Razer.underglowLed], connection: .wirelessDongle, silhouette: .cobraPro, dischargeCurveModelKey: "cobra-hyperspeed"),
        // The DPI button by cable: driver mode only (`dpiButtonPrivateKeys`). Command 00/04 took
        // `03 00`, read back as driver mode and held over seconds, and `00 00` went back the
        // same way (firmware v1.0, control interface, 0x1f). The keys are the ones seen over
        // Bluetooth: a trace of real presses on the cable showed 0x52 and 0xD2. No entry 0x60 is
        // written over USB, so `supportsDpiButtonBinding` stays off: the firmware keeps its DPI
        // Cycle and every other action is MacRazer's.
        .init(pid: 0x00DA, name: "Razer Cobra HyperSpeed (Wired)", unverified: [], hasBattery: true, hasLighting: true, maxDPI: 26000, transactionId: 0x1f, matrixTransactionId: 0x1f, extraBrightnessLeds: [Razer.underglowLed], connection: .wired, silhouette: .cobraPro, dischargeCurveModelKey: "cobra-hyperspeed", dpiButtonPrivateKeys: .cobraHyperSpeed),
        // A device test (0.15.0, 2026-12-24, credit Eduard) saw a new colour over Bluetooth reach
        // the logo only. The newer command sets both lights, seen on the maintainer's
        // (`BLEProtocol.staticColourWrite`).
        // Over Bluetooth (vendor 0x068E). Hardware-verified with this app: battery, serial,
        // DPI stages and brightness on LOGO_LED, the same LED as over USB. Transaction ids
        // don't apply: BLE frames carry their own request id.
        // The DPI button binding: the function table answers here (entries 0x04 and 0x05,
        // `SideButtonReset`), and entry 0x60 took the F20 binding on a Cobra, whose DPI button
        // then typed F20. Every write reads 0x60 first and goes ahead only when it reads as
        // the DPI button (`BLEProtocol.parseDpiButtonBinding`, `BluetoothDevice.writeDpiCycleBinding`).
        // Its firmware only ever fires 0x60 when a short press is released, so actions MacRazer
        // carries out (a gesture held and swiped among them) use driver mode and the private
        // keys it reports instead of F20 (`dpiButtonPrivateKeys`).
        .init(pid: 0x00DC, name: "Razer Cobra HyperSpeed (Bluetooth)", unverified: [], hasBattery: true, hasLighting: true, maxDPI: 26000, transactionId: 0x1f, matrixTransactionId: 0x1f, extraBrightnessLeds: [Razer.underglowLed], connection: .bluetooth, silhouette: .cobraPro, dischargeCurveModelKey: "cobra-hyperspeed", supportsDpiButtonBinding: true, dpiButtonPrivateKeys: .cobraHyperSpeed, detectsOnboardSideButtonRemaps: true),
        // Basilisk V3 X HyperSpeed over Bluetooth. The shared BLE layer covers battery, DPI,
        // stages and static lighting; the DPI Cycle assignment is handled by BluetoothDevice.
        // Its only lit zone is the scroll wheel, so brightness must target SCROLL_LED.
        // Its DPI button keeps the F20 bridge (no `dpiButtonPrivateKeys`): nobody has checked
        // on this mouse whether driver mode is safe to write over its link, and another project
        // saw its Bluetooth link fail when the device mode was written.
        .init(pid: 0x00BA, name: "Razer Basilisk V3 X HyperSpeed (Bluetooth)", unverified: [], hasBattery: true, hasLighting: true, maxDPI: 18000, transactionId: 0x1f, matrixTransactionId: 0x1f, brightnessLed: Razer.scrollLed, connection: .bluetooth, silhouette: .cobra, dischargeCurveModelKey: nil, supportsDpiButtonBinding: true, hasMultiFunctionTrigger: true, supportsSleepTimeout: true, supportsStageEditing: true, verifiesBrightnessWrite: true),
        // Basilisk V3 Pro 35K over Bluetooth (two in-app reports on 0.7.0, no credit given). The
        // Bluetooth test is read-only: battery answered (99%), and so did the DPI stages read
        // (five stages from 400), sleep timeout, low battery level, button table and lighting
        // zones 0x00, 0x01, 0x04 and 0x0A over the shared BLE layer. Nobody has set DPI or
        // lighting over Bluetooth yet, so both stay unverified, lighting stays hidden as on the
        // cable, and stage editing stays off. Bluetooth has no polling command.
        .init(pid: 0x00CE, name: "Razer Basilisk V3 Pro 35K (Bluetooth)", unverified: [.dpi, .lighting], hasBattery: true, hasLighting: false, maxDPI: 35000, transactionId: 0x1f, matrixTransactionId: 0x1f, connection: .bluetooth, silhouette: .cobra, dischargeCurveModelKey: nil),
        // Basilisk V4 HyperSpeed over Bluetooth (in-app report on 0.8.0, no credit given). It
        // advertises as "BSK V4 HS". The read-only test passed battery (47%), and the DPI stages,
        // sleep timeout, low battery level and button table answered over the shared BLE layer.
        // Brightness answered on 0x0A only, and the zone effect on 0x00 and 0x0A. As with the
        // V3 Pro 35K, nobody has set DPI or lighting over Bluetooth yet, so both stay unverified
        // and lighting stays hidden, as it is on the cable. 26000 is the vendor spec.
        // Two more reports of one mouse (0.13.0, 2026-12-13, one sent in by email) passed DPI: the
        // next stage was selected, read back and put back. Lighting was skipped, because that
        // build's check didn't try 0x0A, the only brightness this mouse answers.
        // A third (0.13.0, 2026-12-18, no credit given) passed DPI again, 800 to 1600 and back.
        // Lighting was skipped for the same reason.
        // A 0.15.0 report (2026-12-24, no credit given, Razer software running) dimmed the light on
        // 0x0A and the owner saw it. The red was skipped, as the mouse ran an effect, so lighting
        // stays hidden until the colour is seen. DPI was skipped: this time the trailing stage bytes
        // repeat each stage's DPI (`BLEProtocol.DPIStageTable`).
        // Another (0.15.0, 2026-12-26, no credit given) saw the dim on 0x0A again. The red was
        // skipped for a running effect, and DPI because the mouse held one stage.
        // One more (0.15.0, 2026-12-28, no credit given, Razer software running) passed DPI, 800 to
        // 1800 and back, with the trailing bytes zero, and saw the dim. The red was skipped again.
        // Another (0.16.1, 2026-12-31, no credit given, no Razer software) passed DPI, 2000 to 2100
        // and back, and saw the dim. The red was skipped for a running effect once more.
        .init(pid: 0x00EC, name: "Razer Basilisk V4 HyperSpeed (Bluetooth)", unverified: [.lighting], hasBattery: true, hasLighting: false, maxDPI: 26000, transactionId: 0x1f, matrixTransactionId: 0x1f, connection: .bluetooth, silhouette: .cobra, dischargeCurveModelKey: nil),
        // Cobra Pro over Bluetooth (Eduard's report on 0.12.1, 2026-12-06). It advertises as
        // "Cobra Pro" and has Razer's Bluetooth service, as the Cobra HyperSpeed does. The
        // read-only test passed battery (35%), and the DPI stages (one stage, 2000), sleep
        // timeout, low battery level, profile slots, button table, brightness on 0x01, 0x04 and
        // 0x0A, and a static colour on zones 0x00, 0x01, 0x04 and 0x0A all answered. Nobody has
        // set DPI or lighting over Bluetooth yet, so both stay unverified and lighting stays
        // hidden until a Bluetooth test with its checks confirms them. Its two DPI buttons
        // weren't heard: the button table lists them as entries 11 and 12 with a DPI function,
        // so the mouse handles them itself. No DPI button binding until someone checks that
        // the HyperSpeed's keys work here. 30000 as on its dongle.
        // A second Bluetooth report from Eduard (0.13.0, 2026-12-12) ran the lighting check: every
        // light dimmed and came back, but only the logo turned red. The scroll wheel and the
        // light underneath stayed dark. That build sent the older colour command, which did the
        // same on the Cobra HyperSpeed. The test now sends the newer one
        // (`BLEProtocol.staticColourWrite`), and lighting stays hidden until a report shows it
        // reaching every zone. DPI was
        // skipped: the mouse held one stage.
        // Both side buttons read as set to nothing in that report (entries 4 and 5: current all
        // zeros, factory Back and Forward), and the owner wrote that they were dead on every
        // link after Synapse had been on the Mac. The entries read in the Cobra HyperSpeed's
        // layout, so the Buttons page offers the same reset (`SideButtonReset`). The reset's
        // write is untried on this mouse; it's read back after, and only runs when asked.
        // A third Bluetooth report (0.15.0, 2026-12-27, no credit given, Razer software running)
        // held five stages and passed DPI: 800 to 1600, read back and put back, with the trailing
        // bytes zero. So MacRazer sets its DPI here now. All three lights dimmed, and the red was
        // skipped as the mouse ran an effect, so lighting still waits. Both side buttons read as
        // Back and Forward there.
        .init(pid: 0x00B1, name: "Razer Cobra Pro (Bluetooth)", unverified: [.lighting], hasBattery: true, hasLighting: false, maxDPI: 30000, transactionId: 0x1f, matrixTransactionId: 0x1f, connection: .bluetooth, silhouette: .cobraPro, dischargeCurveModelKey: nil, detectsOnboardSideButtonRemaps: true),
        // Naga V3 Pro over Bluetooth (in-app report on 0.12.1, 2026-12-10, no credit given). It
        // advertises as "Naga V3 Pro" and has Razer's Bluetooth service. The read-only test
        // passed battery (72%, the same as the Bluetooth battery service), and the DPI stages,
        // sleep timeout, low battery level, profile slots, button table, brightness on 0x01,
        // 0x04 and 0x05, and the zone effect on 0x00, 0x01, 0x04 and 0x05 all answered. That
        // build had no Bluetooth DPI or lighting checks, so both stay unverified and lighting
        // stays hidden until a Bluetooth test with its checks confirms them. 30000 as on its
        // dongle.
        // A second report (0.13.0, 2026-12-12, credit Kartas) saw the dim and the red. It doesn't
        // say whether every zone turned red, and on the Cobra Pro only the logo did, so lighting
        // stays hidden until that's known. DPI was skipped: the mouse held one stage.
        // A third (0.13.0, 2026-12-12, no credit given) held five stages, and DPI was skipped
        // again: the two bytes after each stage, zero on every other mouse here, read 0x90 0x01
        // on its first, the same as its 400 DPI. MacRazer sends such bytes back as they came, and
        // leaves the table alone when the mouse didn't send them all (`BLEProtocol.DPIStageTable`).
        // The red was skipped too, as it ran an effect.
        // Kartas again, after a factory reset, and two more reports (0.13.0, 2026-12-13, no credit
        // given) passed DPI: another stage was selected, read back and put back. Kartas saw the
        // red on the logo only, as on the Cobra Pro, so lighting stays hidden. One of the others,
        // on profile slot 4, saw the red but no dim: brightness is written to slot 1.
        // Three on 0.15.0 (2026-12-24 and 12-25, no credit given) all saw the dim. Two passed DPI, and
        // the third skipped it over trailing bytes that repeat each stage's DPI. One began on a
        // static colour and its owner saw the red, but the report doesn't say on which lights, so
        // lighting stays hidden. The other two ran an effect, so the red was skipped.
        // Two more on 0.15.0 (2026-12-26 and 12-27, no credit given) passed DPI and saw the dim, and
        // the red was skipped again. In the later one all twelve side buttons were heard, and each
        // press matched what macOS saw, with the usages of 1 to 0, - and =. The other heard none in
        // 7 seconds.
        // Another (0.15.0, 2026-12-27, no credit given) heard and matched all twelve again. The dim
        // showed, the red was skipped for a running effect, and DPI was skipped over trailing bytes
        // that repeat each stage's DPI.
        // Three more (0.15.0, 2026-12-28, no credit given) saw the dim, with the red skipped for a
        // running effect. Two heard and matched all twelve side buttons, so they're in the table
        // (`SideKeys.models`), and skipped DPI over the same trailing bytes. The third held one
        // stage, and heard no side button in 9 seconds, with another remapping app running.
        .init(pid: 0x00E9, name: "Razer Naga V3 Pro (Bluetooth)", unverified: [.lighting], hasBattery: true, hasLighting: false, maxDPI: 30000, transactionId: 0x1f, matrixTransactionId: 0x1f, connection: .bluetooth, silhouette: .cobra, dischargeCurveModelKey: nil),
        // Naga Pro over Bluetooth (in-app report on 0.13.0, 2026-12-12, credit Eduard). It
        // advertises as "Naga Pro" and has Razer's Bluetooth service, but under the USB vendor
        // id 0x1532, not 0x068E (`isBluetoothModel`). Battery passed (100%, the same as the
        // Bluetooth battery service), and so did DPI: the other stage was selected, read back
        // and put back. The dim showed. The red was skipped, because zone 0x0A answered with no
        // bytes; the check now passes over such a zone. Lighting stays hidden until the red is
        // seen on every zone. 20000 as on its dongle.
        .init(pid: 0x0092, name: "Razer Naga Pro (Bluetooth)", unverified: [.lighting], hasBattery: true, hasLighting: false, maxDPI: 20000, transactionId: 0x1f, matrixTransactionId: 0x1f, connection: .bluetooth, silhouette: .cobra, dischargeCurveModelKey: nil),
        // Basilisk V4 Pro over Bluetooth (in-app report on 0.13.0, 2026-12-13, no credit given).
        // It advertises as "BSK V4 PRO" and has Razer's Bluetooth service. Battery passed (60%),
        // and brightness on 0x01, 0x04 and 0x0A answered and dimmed. The red was skipped, as the
        // mouse ran an effect, so lighting stays hidden until the colour is seen on every zone.
        // DPI was skipped: its stages carry trailing bytes (`BLEProtocol.DPIStageTable`), so
        // the app didn't write it. 35000 as on its dongle.
        // A second report (0.13.0, 2026-12-16, no credit given) passed DPI: the next stage was
        // selected, read back and put back, with all the trailing bytes zero. The app now sends
        // those bytes back as they came, so DPI is on. The lights were off (every zone read 0),
        // so lighting was skipped again.
        // A third (0.13.0, 2026-12-17, no credit given, Razer software running) dimmed LOGO and
        // SCROLL, but the red was skipped again. DPI was skipped this time: the trailing stage
        // bytes read `144, 1`, not zero, a table no write has been seen to pass on.
        // A fourth (0.15.0, 2026-12-25, no credit given) passed battery (67%) and skipped the rest.
        .init(pid: 0x00E4, name: "Razer Basilisk V4 Pro (Bluetooth)", unverified: [.lighting], hasBattery: true, hasLighting: false, maxDPI: 35000, transactionId: 0x1f, matrixTransactionId: 0x1f, connection: .bluetooth, silhouette: .cobra, dischargeCurveModelKey: nil),
        // Basilisk V3 Pro over Bluetooth (in-app report on 0.13.0, 2026-12-16, no credit given).
        // It advertises as "BSK V3 PRO". Battery (100%) and DPI passed: the next stage was
        // selected, read back and put back. Brightness answered on 0x01, 0x04 and 0x0A, and the
        // owner saw it dim. The red was skipped, as the mouse ran an effect, so lighting stays
        // hidden until the colour is seen on every zone. 30000 as on its dongle.
        // Another (0.15.0, 2026-12-29, no credit given) passed battery (69%) and dimmed. DPI was
        // skipped: its trailing stage bytes repeat each stage's DPI. The owner's big side button
        // went unheard. It is entry 0x0F of the function table, from the factory
        // `06 01 05 01 90 ..`: a DPI clutch, 400 DPI while held, which the mouse does itself.
        // Three earlier reports name the same factory block. One owner had it on Middle Click and
        // one had it off, and a side button bound to a shortcut typed it over Bluetooth, so the
        // entry can be rebound (`OnboardButton.dpiClutch`). The same owner
        // tried a test build and could set the button to other actions (2026-12-29).
        .init(pid: 0x00AC, name: "Razer Basilisk V3 Pro (Bluetooth)", unverified: [.lighting], hasBattery: true, hasLighting: false, maxDPI: 30000, transactionId: 0x1f, matrixTransactionId: 0x1f, connection: .bluetooth, silhouette: .cobra, dischargeCurveModelKey: nil, supportsDpiButtonBinding: true, onboardButton: .dpiClutch),
        // Naga V2 HyperSpeed over Bluetooth (in-app report on 0.13.0, 2026-12-15, no credit
        // given). It advertises as "Naga V2 HS". Battery passed (34%). DPI was skipped: its stages
        // carry trailing bytes (`BLEProtocol.DPIStageTable`), so it stays unverified and the app
        // doesn't write it. Every lighting read was refused, as over the dongle: no lights. It
        // runs on an AA cell. 30000 as on its dongle.
        // Two on 0.15.0 (2026-12-24 and 12-25, no credit given) heard all twelve side buttons and
        // matched each one. One skipped DPI over trailing bytes that repeat each stage's DPI. The
        // other passed it, with those bytes zero: another stage was selected, read back and put back.
        // So DPI is on. A table whose reply leaves a trailing byte off still isn't written
        // (`DPIStageTable.missesTrailingByte`).
        .init(pid: 0x00B5, name: "Razer Naga V2 HyperSpeed (Bluetooth)", unverified: [], hasBattery: true, hasLighting: false, maxDPI: 30000, transactionId: 0x1f, matrixTransactionId: 0x1f, connection: .bluetooth, silhouette: .cobra, dischargeCurveModelKey: nil, hasCableLink: false, canCharge: false, notOnMouse: [.lighting]),
        // Orochi V2 over Bluetooth (in-app report on 0.13.0, 2026-12-12, no credit given). Like the
        // Naga Pro it keeps the USB vendor id 0x1532. Battery passed (100%). Every lighting read
        // is refused (0x05), as over its dongle. DPI was skipped for the same trailing bytes as
        // the V4 Pro's. 18000 as on its dongle.
        // Two later reports passed DPI (0.13.0 on 2026-12-17, and 0.14.0 on 2026-12-19): the
        // next stage was selected, read back and put back, with the trailing bytes zero. On a
        // mouse whose reply leaves a trailing byte off, as the first report's did, the stages
        // still aren't written (`DPIStageTable.missesTrailingByte`).
        .init(pid: 0x0095, name: "Razer Orochi V2 (Bluetooth)", unverified: [], hasBattery: true, hasLighting: false, maxDPI: 18000, transactionId: 0x1f, matrixTransactionId: 0x1f, connection: .bluetooth, silhouette: .cobra, dischargeCurveModelKey: nil, hasCableLink: false, canCharge: false, notOnMouse: [.lighting]),
        // Orochi V2 over Bluetooth as 0x00E1, on Razer's Bluetooth vendor id 0x068E (three
        // in-app reports on 0.14.0, 2026-12-19, no credit given). It's the Bluetooth id next to
        // its newer dongle, 0x00E0, as 0x0095 is next to 0x0094. It advertises as "Orochi V2"
        // and has Razer's Bluetooth service. Battery passed (100%). Every lighting read is
        // refused, as over its dongle: no lights. DPI was skipped: its stages carry trailing
        // bytes and the reply leaves the last one off, so it stays unverified and the app
        // doesn't write it. 18000 as on its dongle.
        .init(pid: 0x00E1, name: "Razer Orochi V2 (Bluetooth)", unverified: [.dpi], hasBattery: true, hasLighting: false, maxDPI: 18000, transactionId: 0x1f, matrixTransactionId: 0x1f, connection: .bluetooth, silhouette: .cobra, dischargeCurveModelKey: nil, hasCableLink: false, canCharge: false, notOnMouse: [.lighting]),
        // Basilisk X HyperSpeed over Bluetooth (in-app report on 0.13.0, 2026-12-13, no credit
        // given). The USB vendor id again. Battery passed (58%), every lighting read is refused
        // (0x05), and DPI was skipped for the same trailing bytes (five stages, 800 to 16000).
        // A second report (0.15.0, 2026-12-25, no credit given) passed DPI, with those bytes zero:
        // another stage was selected, read back and put back. Battery passed again (78%).
        // A third (0.14.0, 2026-12-29, no credit given) passed battery (22%) and DPI again. Entry
        // 0x60 of its function table is DPI Cycle, now and from the factory, with flag 0, which is
        // what the DPI button's write asks for (`BLEProtocol.parseDpiButtonBinding`). In driver mode
        // the button sent the private key 0x52 for as long as it was held. That mode isn't used
        // here: the button goes through F20, as on the Basilisk V3 X. MacRazer's own write of the
        // entry is untested on this mouse.
        .init(pid: 0x0082, name: "Razer Basilisk X HyperSpeed (Bluetooth)", unverified: [], hasBattery: true, hasLighting: false, maxDPI: 16000, transactionId: 0x1f, matrixTransactionId: 0x1f, connection: .bluetooth, silhouette: .cobra, dischargeCurveModelKey: nil, supportsDpiButtonBinding: true, hasCableLink: false, canCharge: false, notOnMouse: [.lighting]),
        // Pro Click over Bluetooth (in-app report on 0.14.0, 2026-12-23, no credit given). It
        // advertises as "ProClick", keeps the USB vendor id 0x1532 and has Razer's Bluetooth
        // service. Battery passed (100%). Every lighting read is refused, as over its dongle and
        // cable: no lights. DPI was skipped: its stages (five, 800 to 10000) carry trailing bytes
        // and the reply leaves the last one off, so it stays unverified and the app doesn't write
        // it. 16000 as on its dongle.
        .init(pid: 0x0076, name: "Razer Pro Click (Bluetooth)", unverified: [.dpi], hasBattery: true, hasLighting: false, maxDPI: 16000, transactionId: 0x1f, matrixTransactionId: 0x1f, connection: .bluetooth, silhouette: .cobra, dischargeCurveModelKey: nil, notOnMouse: [.lighting]),
        // Pro Click V2 Vertical Edition over Bluetooth (in-app report on 0.13.0, 2026-12-17, no
        // credit given). It advertises as "PCV2 Ver" (#35) and has Razer's Bluetooth service.
        // Battery passed (88%), and so did DPI: the next stage was selected, read back and put
        // back, with the trailing bytes zero. Zones 0x00 and 0x0A answer the effect read, but
        // brightness fails on 0x00 and reads 0 on 0x0A, so nothing was dimmed or turned red.
        // A second report (0.15.0, 2026-12-27, no credit given) passed battery and DPI again, 3200 to
        // 6400 and back, and answered the lights the same way.
        // Lighting stays hidden until a Bluetooth test sees the colour. 30000 as on its dongle.
        // #35's Vertical had no Razer service on Bluetooth, only the standard ones. A mouse like
        // that is shown as one to use over its dongle or cable (`BluetoothServiceMemory`).
        .init(pid: 0x00C9, name: "Razer Pro Click V2 Vertical Edition (Bluetooth)", unverified: [.lighting], hasBattery: true, hasLighting: false, maxDPI: 30000, transactionId: 0x1f, matrixTransactionId: 0x1f, connection: .bluetooth, silhouette: .cobra, dischargeCurveModelKey: nil),
        // DeathAdder V2 X HyperSpeed over Bluetooth (in-app report on 0.13.0, 2026-12-17, no
        // credit given). It advertises as "DA V2 X" and has Razer's Bluetooth service. Battery
        // passed (67%), and DPI was skipped. Every lighting read is refused, as over its dongle:
        // no lights. It runs on an AA cell. 14000 as on its dongle.
        // Two later reports (0.14.0, 2026-12-20 and 2026-12-22) passed DPI: another stage was
        // selected, read back and put back, with the trailing bytes zero.
        .init(pid: 0x009D, name: "Razer DeathAdder V2 X HyperSpeed (Bluetooth)", unverified: [], hasBattery: true, hasLighting: false, maxDPI: 14000, transactionId: 0x1f, matrixTransactionId: 0x1f, connection: .bluetooth, silhouette: .cobra, dischargeCurveModelKey: nil, hasCableLink: false, canCharge: false, notOnMouse: [.lighting]),
        // DeathAdder V2 Pro over Bluetooth (in-app report on 0.14.0, 2026-12-24, no credit given).
        // It advertises as "DA V2 Pro", keeps the USB vendor id 0x1532 and has Razer's Bluetooth
        // service. Everything passed: battery (36%, the same as the Bluetooth battery service),
        // DPI (another stage selected, read back and put back) and lighting. Only LOGO answers
        // brightness, as on its dongle and cable: it dimmed, turned red and came back. 20000 as
        // on its dongle.
        .init(pid: 0x008E, name: "Razer DeathAdder V2 Pro (Bluetooth)", unverified: [], hasBattery: true, hasLighting: true, maxDPI: 20000, transactionId: 0x1f, matrixTransactionId: 0x1f, connection: .bluetooth, silhouette: .cobra, dischargeCurveModelKey: nil),
        // Naga V2 Pro over Bluetooth (in-app report on 0.14.0, 2026-12-24, no credit given). It
        // advertises as "Naga V2 Pro" and has Razer's Bluetooth service. DPI passed: the other
        // of its two stages was selected, read back and put back. The battery step read 10%
        // (raw 25) while the Bluetooth battery service said 100%. Razer's own app was running,
        // and several other reads in the report hold what look like reply headers (ids 26 to
        // 30), so the 25 is likely one too and battery stays unverified. Lighting was skipped:
        // the brightness reads made no sense either. 30000 as on its dongle.
        .init(pid: 0x00A9, name: "Razer Naga V2 Pro (Bluetooth)", unverified: [.battery, .lighting], hasBattery: true, hasLighting: false, maxDPI: 30000, transactionId: 0x1f, matrixTransactionId: 0x1f, connection: .bluetooth, silhouette: .cobra, dischargeCurveModelKey: nil),
        // Basilisk Mobile over Bluetooth (in-app report on 0.14.0, 2026-12-22, no credit given).
        // It advertises as "BSK MOBILE" and has Razer's Bluetooth service. Battery passed (9%,
        // the same as the Bluetooth battery service). DPI and lighting were skipped.
        // A second report (0.15.0, 2026-12-28, no credit given) passed DPI: another of its five
        // stages was selected, read back and put back, with the trailing bytes zero. Battery
        // passed again (100%). Zones 0x00 and 0x04 answer the effect read, but brightness reads 0
        // on 0x04 and fails on 0x00, so lighting was skipped and stays hidden. 18000 and the
        // effects as on its dongle (0x00D4).
        .init(pid: 0x00D5, name: "Razer Basilisk Mobile (Bluetooth)", unverified: [.lighting], hasBattery: true, hasLighting: false, maxDPI: 18000, transactionId: 0x1f, matrixTransactionId: 0x1f, connection: .bluetooth, silhouette: .cobra, dischargeCurveModelKey: nil, effects: [.staticColor, .off]),
        // Pro Click Mini over Bluetooth (in-app report on 0.15.0, 2026-12-29, no credit given). It
        // advertises as "ProClickM", keeps the USB vendor id 0x1532 and has Razer's Bluetooth
        // service. Battery passed (58%, the same as the Bluetooth battery service), and so did DPI:
        // another of its five stages was selected, read back and put back, with the trailing bytes
        // zero. Every lighting read is refused, as over its dongle: no lights. 12000 and the AA
        // cells as on its dongle.
        .init(pid: 0x009B, name: "Razer Pro Click Mini (Bluetooth)", unverified: [], hasBattery: true, hasLighting: false, maxDPI: 12000, transactionId: 0x1f, matrixTransactionId: 0x1f, connection: .bluetooth, silhouette: .cobra, dischargeCurveModelKey: nil, hasCableLink: false, canCharge: false, notOnMouse: [.lighting]),
        // Pro Click V2 over Bluetooth (in-app report on 0.15.0, 2026-12-28, no credit given). It
        // advertises as "PCV2" and has Razer's Bluetooth service. Battery passed (73%), and so did
        // DPI: another of its five stages was selected, read back and put back, with the trailing
        // bytes zero. Zones 0x00 and 0x0A answer the effect read, but brightness fails on 0x00 and
        // reads 0 on 0x0A, so nothing was dimmed or turned red, as on the Vertical Edition.
        // Lighting stays hidden until a Bluetooth test sees the colour. 30000 as on its dongle.
        .init(pid: 0x00D2, name: "Razer Pro Click V2 (Bluetooth)", unverified: [.lighting], hasBattery: true, hasLighting: false, maxDPI: 30000, transactionId: 0x1f, matrixTransactionId: 0x1f, connection: .bluetooth, silhouette: .cobra, dischargeCurveModelKey: nil),
        // Plain Cobra per razermouse_driver.c: 0xFF for standard/misc (serial :1509,
        // polling :2011/:2193, DPI :2600/:2781) but 0x1f for every extended-matrix
        // command (brightness :4202/:4312, spectrum :4622, static :5085, none :5301).
        // Two in-app reports on 0.11.0 (firmware v1.0, cable, 2026-12-01 and 2026-12-02, no
        // credit given) passed DPI, polling and lighting with these ids: LOGO dimmed and turned
        // red, and everything came back. The zone read answers on ZERO_LED and LOGO.
        .init(pid: 0x00A3, name: "Razer Cobra", unverified: [], hasBattery: false, hasLighting: true, maxDPI: 8500, transactionId: 0xff, matrixTransactionId: 0x1f, connection: .wired, silhouette: .cobra, dischargeCurveModelKey: nil, notOnMouse: [.battery]),
        // Cobra Pro on its cable, from two in-app reports on 0.12.1 (firmware v2.50, 2026-12-06
        // and 12-07, one with credit Eduard): battery (charging), DPI and stages, polling and
        // lighting all passed with 0x1f, on onboard slot 1. LOGO and SCROLL dimmed, the red
        // showed, and everything came back. The second passed with Razer's services running.
        // SCROLL keeps its own brightness: between Eduard's dongle and cable reports LOGO went
        // from 18 to 51 and SCROLL stayed at 17, so the slider writes both, on both links.
        .init(pid: 0x00AF, name: "Razer Cobra Pro (Wired)", unverified: [], hasBattery: true, hasLighting: true, maxDPI: 30000, transactionId: 0x1f, matrixTransactionId: 0x1f, extraBrightnessLeds: [Razer.scrollLed], connection: .wired, silhouette: .cobraPro, dischargeCurveModelKey: nil),
        // Its dongle, from three in-app reports on 0.12.1 (firmware v2.50, 2026-12-05, one with
        // credit Eduard): battery, DPI and polling passed every time with 0x1f. Lighting passed
        // twice, on onboard slot 1 with no Razer software running: LOGO and SCROLL dimmed, a
        // static red landed, and everything came back. The one miss (neither dim nor red seen)
        // looks like the same mouse nine minutes earlier, on slot 2 with Razer's services
        // running, so it isn't counted. The owner later confirmed that run was theirs, with
        // Synapse for Mac installed: MacRazer couldn't change anything then, and everything
        // passed once Synapse was uninstalled. So the miss was Synapse, not the slot. The
        // firmware echoed a 45000 DPI write; 30000 is the vendor spec.
        .init(pid: 0x00B0, name: "Razer Cobra Pro (Wireless)", unverified: [], hasBattery: true, hasLighting: true, maxDPI: 30000, transactionId: 0x1f, matrixTransactionId: 0x1f, extraBrightnessLeds: [Razer.scrollLed], connection: .wirelessDongle, silhouette: .cobraPro, dischargeCurveModelKey: nil),
        // OpenRazer uses 0xFF for the Atheris, but 0x1f is what this app was hardware-tested
        // with (README) — verified behavior wins over the reference here.
        .init(pid: 0x0062, name: "Razer Atheris", unverified: [], hasBattery: true, hasLighting: false, maxDPI: 7200, transactionId: 0x1f, matrixTransactionId: 0x1f, connection: .wirelessDongle, silhouette: .atheris, dischargeCurveModelKey: nil, hasCableLink: false, canCharge: false),
        // Basilisk V3 X HyperSpeed: AA-cell wireless (2.4 GHz dongle or Bluetooth — no
        // charging, so `is_charging` is always false). Scroll-wheel-only lighting. 0x1f
        // everywhere per razermouse_driver.c.
        //
        // Hardware-verified with this app: battery, DPI read/write, the stage table, polling
        // rate, lighting effects, and brightness on SCROLL_LED. The 18000 ceiling is the
        // vendor spec — the reporter exercised DPI at 6400, so the top of the range is the
        // one field here not demonstrated on a device.
        // Its Multi-function trigger sends macOS nothing on the dongle either: a 0.15.0 report
        // (2026-12-26, no credit given) didn't hear it, and its owner couldn't tell why it can't be
        // remapped. So the Buttons page says so here too.
        .init(pid: 0x00B9, name: "Razer Basilisk V3 X HyperSpeed", unverified: [], hasBattery: true, hasLighting: true, maxDPI: 18000, transactionId: 0x1f, matrixTransactionId: 0x1f, brightnessLed: Razer.scrollLed, connection: .wirelessDongle, silhouette: .cobra, dischargeCurveModelKey: nil, hasMultiFunctionTrigger: true, hasCableLink: false, canCharge: false),
        // Basilisk Mobile over the dongle (#83, from oss3, firmware v1.0): battery, DPI and its
        // five stages (counted from 1), polling, a static colour (on ZERO_LED, as every effect
        // is sent) and brightness on LOGO_LED all passed with 0x1f (0x3f and 0x08 answer too; 0xFF and 0x80 time out). It answers
        // the charging read, so it charges, by its USB-C cable (0x00D3, below). The firmware
        // echoed a 45000 DPI write, so the echo can't bound it: 18000 is its Focus X 18K
        // sensor's ceiling, as OpenRazer has it. OpenRazer gives it static and off only, no
        // other effects. It also connects over Bluetooth (0x00D5, above).
        .init(pid: 0x00D4, name: "Razer Basilisk Mobile (Wireless)", unverified: [], hasBattery: true, hasLighting: true, maxDPI: 18000, transactionId: 0x1f, matrixTransactionId: 0x1f, connection: .wirelessDongle, silhouette: .cobra, dischargeCurveModelKey: nil, effects: [.staticColor, .off]),
        // Its cable, from OpenRazer's ids alone (0x00D3): nothing tried on it yet, so the device
        // test asks for every step.
        .init(pid: 0x00D3, name: "Razer Basilisk Mobile (Wired)", unverified: [.battery, .dpi, .polling, .lighting], hasBattery: true, hasLighting: true, maxDPI: 18000, transactionId: 0x1f, matrixTransactionId: 0x1f, connection: .wired, silhouette: .cobra, dischargeCurveModelKey: nil, effects: [.staticColor, .off]),
        // Basilisk X HyperSpeed: the older AA-cell sibling — no lighting at all, and
        // razermouse_driver.c gives it 0xFF for every command it supports. An in-app report
        // (credit MagnetTileMan) passed battery, DPI, stages and polling with 0xFF; every
        // lighting group answers 0x05.
        .init(pid: 0x0083, name: "Razer Basilisk X HyperSpeed", unverified: [], hasBattery: true, hasLighting: false, maxDPI: 16000, transactionId: 0xff, matrixTransactionId: 0xff, connection: .wirelessDongle, silhouette: .cobra, dischargeCurveModelKey: nil, hasCableLink: false, canCharge: false, notOnMouse: [.lighting]),
        // Orochi V2 over the dongle (in-app report on 0.7.0, firmware v1.0, no credit given):
        // battery, DPI and stages (400 to 6400), and polling passed with 0x1f, and every id
        // answers. It runs on one AA or AAA cell, so there's no cable and no charging read. No
        // lighting: every group answers 0x05. 18000 is the vendor spec.
        .init(pid: 0x00E0, name: "Razer Orochi V2", unverified: [], hasBattery: true, hasLighting: false, maxDPI: 18000, transactionId: 0x1f, matrixTransactionId: 0x1f, connection: .wirelessDongle, silhouette: .cobra, dischargeCurveModelKey: nil, hasCableLink: false, canCharge: false, notOnMouse: [.lighting]),
        // Orochi V2 on its other dongle id, 0x0094 (OpenRazer's receiver id). Two 0.10.0 reports
        // (2026-11-27, firmware v1.3 and v1.1, no credit given) passed battery, DPI and stages
        // (400 to 6400), and polling with 0x1f, the same as 0x00E0. No lighting: every group
        // answers 0x05.
        .init(pid: 0x0094, name: "Razer Orochi V2", unverified: [], hasBattery: true, hasLighting: false, maxDPI: 18000, transactionId: 0x1f, matrixTransactionId: 0x1f, connection: .wirelessDongle, silhouette: .cobra, dischargeCurveModelKey: nil, hasCableLink: false, canCharge: false, notOnMouse: [.lighting]),
        // Basilisk V3 on the cable (in-app report by SuperSpacer54376): DPI, the stage table,
        // polling, static color and brightness all passed. It takes 0x1f everywhere except the
        // DPI-stages pair, which answers on 0xFF as razermouse_driver.c says. Battery answers
        // 0x05, as a wired-only mouse should. LOGO and SCROLL answer brightness; ZERO and
        // BACKLIGHT return 0x03. The firmware echoed a 45000 DPI write; 26000 is its sensor's.
        // Two reports (0.14.0 and 0.15.0, firmware v1.2, 2026-12-22 and 12-27, no credit given)
        // passed all but lighting: the red showed, the dim didn't, though LOGO and SCROLL read
        // back 0. The zone effect read answers on 0x0A too, and nothing dimmed that one, so the
        // underglow likely stayed lit, as on the V3 Pro 35K. It has the 35K's zones now
        // (`effectZones`). Brightness on 0x0A hasn't been tried on this model, so it stays best
        // effort, out of `extraBrightnessLeds`, until a report shows it.
        .init(pid: 0x0099, name: "Razer Basilisk V3", unverified: [], hasBattery: false, hasLighting: true, maxDPI: 26000, transactionId: 0x1f, matrixTransactionId: 0x1f, transactionOverrides: [0x0406: 0xff, 0x0486: 0xff], extraBrightnessLeds: [Razer.scrollLed], connection: .wired, silhouette: .cobra, dischargeCurveModelKey: nil, notOnMouse: [.battery]),
        // Basilisk V3 35K (in-app report on 0.10.0, firmware v1.0, no credit given): wired only,
        // so no battery (0x05). DPI and stages, polling and lighting passed with 0x1f, and every
        // id answers. Unlike the Basilisk V3, its stage table answers on 0x1f too. LOGO and
        // SCROLL answer brightness, both dimmed and came back, and the red showed. The zone
        // effect read answers on 0x00, 0x01, 0x04 and 0x0A, as on the V3 Pro 35K, so it gets
        // the same zones. 35000 is the vendor spec (its Focus Pro 35K sensor).
        .init(pid: 0x00CB, name: "Razer Basilisk V3 35K", unverified: [], hasBattery: false, hasLighting: true, maxDPI: 35000, transactionId: 0x1f, matrixTransactionId: 0x1f, extraBrightnessLeds: [Razer.scrollLed], connection: .wired, silhouette: .cobra, dischargeCurveModelKey: nil, notOnMouse: [.battery]),
        // Basilisk V2 (in-app report on firmware v1.4, no credit given): DPI and stages, polling
        // and lighting all passed with 0x1f, and every id answers. LOGO and SCROLL answer
        // brightness, and both dimmed and went back. The battery read answers 0x05. 20000 is the
        // vendor spec, and the top stage it shipped with.
        .init(pid: 0x0085, name: "Razer Basilisk V2", unverified: [], hasBattery: false, hasLighting: true, maxDPI: 20000, transactionId: 0x1f, matrixTransactionId: 0x1f, extraBrightnessLeds: [Razer.scrollLed], connection: .wired, silhouette: .cobra, dischargeCurveModelKey: nil, notOnMouse: [.battery]),
        // Basilisk Ultimate over its dongle (two in-app reports, no credit given): battery, DPI
        // and stages, and polling passed with 0x1f on firmware v1.6 and v1.2. LOGO and SCROLL
        // answer brightness. On v1.6 every write read back as sent (0, then 255, then the
        // original 53), but the owner saw neither the dim nor the red. On v1.2 lighting passed.
        // One report each way, so lighting stays hidden and unverified until a third settles
        // it. 20000 is the vendor spec.
        // Five more reports on 0.9.0 (2026-11-13 and 11-14, firmware v1.3 to v1.8) left it
        // unsettled. Brightness dims every time, but the static red showed only once, and that
        // owner wrote that the lights went dark at the start and turned red only when the mouse
        // was lifted off the desk, so the mouse dims itself while it rests. Another owner wrote
        // that the mouse kept cycling colours while the effect read said static green. The zone
        // effect read answers on 0x00, 0x01, 0x04, 0x0A, 0x10 and 0x11, and the effect goes to
        // ZERO_LED, which may not reach every zone (see the cable row below).
        // A 0.10.0 report (firmware v1.8, through a Mouse Dock) dimmed LOGO and SCROLL and
        // brought them back, but the red didn't show, though every zone took the static
        // write. So brightness works and colour doesn't yet, and lighting stays hidden.
        // Another 0.10.0 report (firmware v1.7, 2026-11-23, also through a Mouse Dock) passed:
        // every zone took the red and the owner saw it. One each way on 0.10.0, so it still
        // waits.
        // Three 0.12.1 reports (2026-12-06, two owners, firmware v1.3 and v1.7, no Razer
        // software running) all failed: the red never showed, though brightness was raised to
        // 255 first. On v1.7 the dim showed. On v1.3 brightness read 0 before the test, so the
        // lights started off and the dim couldn't show. Lighting stays hidden.
        // Another 0.12.1 report (2026-12-07, firmware v1.1, no Razer software running) saw
        // neither the dim nor the red, with slot 3 active and every write sent to slot 1. So
        // its test now goes to the slot in use (`testsInActiveSlot`). That can't explain the
        // v1.7 report, where the dim showed and the red didn't.
        // Two more 0.12.1 reports (2026-12-08 and 12-09, firmware v1.8 and v1.7) had slot 1
        // active, so the slot can't explain them. One ran with no Razer software. Both saw the
        // dim and not the red, and on v1.7 the dongle timed out after the red writes. So
        // neither the slot nor Razer's software explains the missing red. Lighting stays hidden.
        // A 0.13.0 report (2026-12-16, firmware v1.8, slot 1, no Razer software) began with every
        // light at 0, so the dim couldn't show, and the side strips stayed off through the red.
        // LOGO and SCROLL went to 255 and took the red, and the owner still didn't see it. The
        // test now turns lights that are off on first and reads each zone's effect after the red.
        // The first 0.14.0 report (2026-12-18, firmware v1.6, slot 1, no Razer software) began
        // with every light at 38, so nothing needed turning on. The dim showed and the red
        // didn't, again. The report was trimmed to fit, and the effect read after the red was
        // dropped with it. Lighting stays hidden.
        // Four 0.15.0 reports (2026-12-24 and 12-25, slot 1) kept that read. Three failed, two of
        // them from one mouse: they began on the spectrum effect, one with the lights at 38 and two
        // with them at 0. The red read back as stored, yet nobody saw it. The fourth (firmware v1.8,
        // credit Supeeeeeeer) began on a static colour at 255, and its owner saw the dim and the
        // red.
        // Another 0.15.0 report (2026-12-26, firmware v1.7, slot 1, through a Mouse Dock, no Razer
        // software, credit mevazquez000-elmo) passed too, and it began on the spectrum effect with
        // every light at 85. So a running effect doesn't explain the missing red on its own. Three
        // passes against many fails, and nothing tells them apart yet. Lighting stays hidden.
        // One more fail (0.15.0, 2026-12-29, firmware v1.7, slot 1, Razer software running) began on
        // the wave effect at 255. The dim showed, and the red read back as stored on every zone but
        // wasn't seen.
        // Two more fails (0.16.1, 2026-12-31, slot 1) saw the dim and not the red, which again read
        // back as stored. One (firmware v1.7) began on spectrum at 85. The other (firmware v1.8,
        // beside a Mouse Dock, no Razer software) began on a static colour at 255, just as the pass
        // on v1.8 did. So the effect and level it starts from don't explain the missing red either.
        .init(pid: 0x0088, name: "Razer Basilisk Ultimate (Wireless)", unverified: [.lighting], hasBattery: true, hasLighting: false, maxDPI: 20000, transactionId: 0x1f, matrixTransactionId: 0x1f, connection: .wirelessDongle, silhouette: .cobra, dischargeCurveModelKey: nil),
        // Its cable (two in-app reports on 0.9.0, firmware v1.3 and v1.8, no credit given):
        // battery (charging), DPI and stages, and polling passed with 0x1f, and every id
        // answers. Lighting passed on both: LOGO and SCROLL dimmed, turned red and came back. On
        // v1.3 the owner added that only the scroll wheel changed, not every zone. The effect
        // goes to ZERO_LED, and the zone effect read answers on 0x01, 0x04, 0x10 and 0x11 (the
        // scroll wheel, the logo and the two side strips), so the lighting controls stay hidden
        // until the effect reaches them all. 20000 is the vendor spec, as on the dongle.
        // A 0.10.0 report (firmware v1.7, 2026-11-25), with red sent to each zone, passed
        // lighting: LOGO and SCROLL dimmed, every zone took the red and the owner saw it. So
        // the effect reaches them all now, and the lighting controls show. SCROLL answered
        // brightness in every report, so it's recorded for the slider.
        .init(pid: 0x0086, name: "Razer Basilisk Ultimate (Wired)", unverified: [], hasBattery: true, hasLighting: true, maxDPI: 20000, transactionId: 0x1f, matrixTransactionId: 0x1f, extraBrightnessLeds: [Razer.scrollLed], connection: .wired, silhouette: .cobra, dischargeCurveModelKey: nil),
        // Basilisk (in-app report on 0.9.0, firmware v1.0, no credit given): DPI and polling
        // passed with 0x1f, and every id answers. The battery read answers 0x05. LOGO and SCROLL
        // answer brightness, but both read 0 (the lights were off), and the owner saw no red, so
        // lighting stays hidden until a test shows it. Its zones read as spectrum. The vendor spec
        // is 16000, but it was running at 26000 and took a 25950 write, so the slider goes to
        // 26000. It holds two DPI stages.
        // Two 0.10.0 reports (firmware v1.0, 2026-11-23, four minutes apart, likely one owner),
        // with red sent to each zone, passed lighting: LOGO and SCROLL dimmed, turned red and
        // came back. The one fail came before 0.10.0's per-zone writes, with the lights off.
        .init(pid: 0x0064, name: "Razer Basilisk", unverified: [], hasBattery: false, hasLighting: true, maxDPI: 26000, transactionId: 0x1f, matrixTransactionId: 0x1f, extraBrightnessLeds: [Razer.scrollLed], connection: .wired, silhouette: .cobra, dischargeCurveModelKey: nil, notOnMouse: [.battery]),
        // Naga Hex V2 (in-app report on firmware v1.0, credited to foivos92): DPI and polling
        // passed with 0x1f. It has no battery: the read answers with zeros. Every LED group
        // answers brightness with 0 and ignores writes: OpenRazer drives this model with the
        // older standard-matrix commands, which nothing here builds, so lighting stays hidden
        // and unverified, as on the Naga Chroma. The stage table read returns 0x03, so the
        // popover shows no stages. 16000 is the vendor spec; it took 45000 without clamping.
        .init(pid: 0x0050, name: "Razer Naga Hex V2", unverified: [.lighting], hasBattery: false, hasLighting: false, maxDPI: 16000, transactionId: 0x1f, matrixTransactionId: 0x1f, connection: .wired, silhouette: .cobra, dischargeCurveModelKey: nil, notOnMouse: [.battery]),
        // Naga 2014 (in-app report on 0.12.1, firmware v1.0, 2026-12-11, no credit given): DPI
        // and polling passed with 0x1f. It's wired only: the battery read answers with zeros.
        // Every LED group answers brightness with 0 and ignores writes, as on the Naga Hex V2,
        // so lighting stays hidden. The stage table read returns 0x03, so the popover shows no
        // stages. 8200 is the vendor spec.
        // A second report (0.15.0, 2026-12-26, same firmware, Razer software running, no credit given)
        // saw neither the dim nor the red. The effect read answers with zeros on every zone from
        // 0x00 to 0x11, on all five ids, and a brightness of 255 reads back 0. So it takes these
        // commands and ignores them, as the Mamba 2015 does.
        .init(pid: 0x0040, name: "Razer Naga 2014", unverified: [.lighting], hasBattery: false, hasLighting: false, maxDPI: 8200, transactionId: 0x1f, matrixTransactionId: 0x1f, connection: .wired, silhouette: .cobra, dischargeCurveModelKey: nil, notOnMouse: [.battery]),
        // DeathAdder 2000 (two in-app reports, 0.12.1 and 0.13.0, firmware v1.2, 2026-12-12, no
        // credit given). It calls itself "Razer DeathAdder"; the full name is OpenRazer's. DPI
        // and polling passed with 0x1f, and every id answers. Battery, the stage table and every
        // extended lighting command answer 0x05. OpenRazer drives its logo and scroll wheel
        // lights with the older LED commands, which nothing here builds, so lighting stays
        // hidden and unverified, as on the Naga Hex V2.
        // 2000 is OpenRazer's DPI_MAX; it took 45000 without clamping.
        .init(pid: 0x004F, name: "Razer DeathAdder 2000", unverified: [.lighting], hasBattery: false, hasLighting: false, maxDPI: 2000, transactionId: 0x1f, matrixTransactionId: 0x1f, connection: .wired, silhouette: .cobra, dischargeCurveModelKey: nil, notOnMouse: [.battery]),
        // DeathAdder Chroma (in-app report on 0.14.0, firmware v1.4, 2026-12-21, no credit
        // given). DPI and polling passed with 0x1f. Battery reads all zeros: it's wired and has
        // none. Every brightness write reads back 0, so neither the dim nor the red showed: its
        // lights need commands nothing here builds, and lighting stays hidden and unverified, as
        // on the DeathAdder 2000. It has no stage table, so the popover shows no stages. 10000
        // is the vendor spec.
        .init(pid: 0x0043, name: "Razer DeathAdder Chroma", unverified: [.lighting], hasBattery: false, hasLighting: false, maxDPI: 10000, transactionId: 0x1f, matrixTransactionId: 0x1f, connection: .wired, silhouette: .cobra, dischargeCurveModelKey: nil, notOnMouse: [.battery]),
        // Diamondback Chroma (in-app report on 0.13.0, firmware v1.0, 2026-12-16, no credit
        // given). It calls itself "Razer Diamondback"; the full name is OpenRazer's. DPI and
        // polling passed with 0x1f, and every id answers. Battery reads all zeros: it's wired and
        // has none. Every lighting zone from 0x00 to 0x11 answers the effect read with zeros, and
        // each brightness write is acked but reads back 0, so nothing landed. Its lights need
        // commands nothing here builds, so lighting stays hidden and unverified, as on the
        // DeathAdder 2000. 16000 is OpenRazer's DPI_MAX.
        .init(pid: 0x004C, name: "Razer Diamondback Chroma", unverified: [.lighting], hasBattery: false, hasLighting: false, maxDPI: 16000, transactionId: 0x1f, matrixTransactionId: 0x1f, connection: .wired, silhouette: .cobra, dischargeCurveModelKey: nil, notOnMouse: [.battery]),
        // Abyssus Essential (in-app report on 0.12.1, firmware v1.1, 2026-12-10, no credit
        // given): DPI and polling passed with 0x1f. No battery (0x05). LOGO and SCROLL take
        // brightness. The owner saw the dim but left the red unanswered, so lighting stays
        // hidden until a test shows the colour. The stage table read returns 0x03, so the
        // popover shows no stages. 7200 is the vendor spec; it took 45000 without clamping.
        .init(pid: 0x006B, name: "Razer Abyssus Essential", unverified: [.lighting], hasBattery: false, hasLighting: false, maxDPI: 7200, transactionId: 0x1f, matrixTransactionId: 0x1f, connection: .wired, silhouette: .cobra, dischargeCurveModelKey: nil, notOnMouse: [.battery]),
        // DeathAdder Essential (two in-app reports, no credit given): wired only, battery 0x05.
        // DPI, the stage table and polling passed with 0x1f (every id answers on the cable);
        // it ships at 125 Hz. Its one light is green only (vendor spec): brightness on LOGO
        // dims it, but no color can show, so one run saw no red. That is the most it can do,
        // so lighting counts as verified rather than asking every owner for a test that can't
        // pass. 6400 is the vendor spec.
        .init(pid: 0x0098, name: "Razer DeathAdder Essential", unverified: [], hasBattery: false, hasLighting: true, maxDPI: 6400, transactionId: 0x1f, matrixTransactionId: 0x1f, connection: .wired, silhouette: .cobra, dischargeCurveModelKey: nil, fixedColor: true, notOnMouse: [.battery]),
        // The older DeathAdder Essential and its White Edition: wired only, 6400 DPI.
        // razermouse_driver.c gives them 0xFF for DPI and polling, and OpenRazer drives their
        // light with the older single-LED commands. The White Edition has no report yet, so
        // it has no lighting here. The 2018 one reports the same product string
        // as the 0x0098 row; its name here says the year so the two read apart in lists.
        // Nothing matches rows by name across the same link, so the difference is harmless,
        // but tell them apart by product id, not by name.
        // A 0.9.0 report on the 2018 one (firmware v1.1) passed DPI and polling with 0xff, and
        // the extended-matrix brightness this app sends dimmed LOGO and SCROLL and came back.
        // The red didn't show, and the owner says its one light is green only, so it gets
        // brightness and no colours, like the 0x0098 row.
        .init(pid: 0x006E, name: "Razer DeathAdder Essential (2018)", unverified: [], hasBattery: false, hasLighting: true, maxDPI: 6400, transactionId: 0xff, matrixTransactionId: 0xff, extraBrightnessLeds: [Razer.scrollLed], connection: .wired, silhouette: .cobra, dischargeCurveModelKey: nil, fixedColor: true, notOnMouse: [.battery]),
        // DeathAdder Essential White Edition (in-app report on 0.9.0, firmware v1.0, no credit
        // given): DPI and polling passed with 0xff. LOGO and SCROLL answer brightness, and
        // both dimmed and came back. The red didn't show, and the owner says its light is
        // white only, so it gets brightness and no colours, like the 2018 row above.
        .init(pid: 0x0071, name: "Razer DeathAdder Essential White Edition", unverified: [], hasBattery: false, hasLighting: true, maxDPI: 6400, transactionId: 0xff, matrixTransactionId: 0xff, extraBrightnessLeds: [Razer.scrollLed], connection: .wired, silhouette: .cobra, dischargeCurveModelKey: nil, fixedColor: true, notOnMouse: [.battery]),
        // Orochi 2013. A second in-app report (0.9.0, firmware v1.2, on the cable, no credit
        // given) passed polling with 0x1f: it read 125 Hz, set 500 Hz and went back. DPI passed
        // again; the stages read answers 0x03. The battery read answers with zeros and every
        // lighting group refuses, as before.
        .init(pid: 0x0039, name: "Razer Orochi 2013", unverified: [], hasBattery: false, hasLighting: false, maxDPI: 6400, transactionId: 0x1f, matrixTransactionId: 0x1f, connection: .wired, silhouette: .cobra, dischargeCurveModelKey: nil),
        // Viper Ultimate (Wireless). A report on 0.9.0 (firmware v1.6, 2026-11-09) passed
        // battery, DPI and polling, and LOGO dimmed, but the owner saw no red. Its zone effect
        // read answers on LOGO (0x04) only, not on ZERO_LED, where the effect goes. One report
        // against the earlier passes, so the row stays as it is.
        // Idle time and the low battery threshold (OpenRazer's device_idle_time and
        // charge_low_threshold, transaction id 0xFF; razermouse_driver.c lists both PIDs).
        // Checked on this dongle on 2026-12-07, docked and undocked, macOS 27.3: idle 60, 75,
        // 120 and 900 s and thresholds 15, 20 and 25% each read back exactly with status 0x02,
        // and the popover's sliders set 1 min and 25%. At 60 s the mouse went dark after about
        // a minute and the dongle stopped answering until the mouse moved. Not tried:
        // thresholds above 25% (the code stops there, as OpenRazer does) and what the mouse
        // does at the threshold.
        .init(pid: 0x007b, name: "Razer Viper Ultimate (Wireless)", unverified: [], hasBattery: true, hasLighting: true, maxDPI: 20000, transactionId: 0xff, matrixTransactionId: 0x3f, connection: .wirelessDongle, silhouette: .cobra, dischargeCurveModelKey: nil, supportsIdleTime: true, supportsLowBatteryThreshold: true, resetsOnboardSideButtonsOverUSB: true),
        // Viper Ultimate (Wired): an in-app report over the cable passed battery, DPI, polling
        // and lighting with the same ids as the wireless side.
        // Idle time and the low battery threshold: untested on the cable. OpenRazer lists this
        // PID for device_idle_time and charge_low_threshold with transaction id 0xFF
        // (razermouse_driver.c), and mouse.py's RazerViperUltimateWired has get/set_idle_time
        // and get/set_low_battery_threshold, but only the dongle (0x007B) has been run. A
        // failed write shows an error under the control.
        .init(pid: 0x007a, name: "Razer Viper Ultimate (Wired)", unverified: [], hasBattery: true, hasLighting: true, maxDPI: 20000, transactionId: 0xff, matrixTransactionId: 0x3f, connection: .wired, silhouette: .cobra, dischargeCurveModelKey: nil, supportsIdleTime: true, supportsLowBatteryThreshold: true, resetsOnboardSideButtonsOverUSB: true),
        // Pro Click V2 Vertical Edition on the cable (#35, from k6n7frbrtc-hub): battery and a
        // static color (status 0x02, the mouse visibly changed) worked with 0x1f. DPI, polling
        // and brightness weren't tried here. OpenRazer drives its brightness, static, spectrum
        // and wave on ZERO_LED, but breathing on BACKLIGHT_LED, which this app doesn't do per
        // effect yet. 30000 DPI is the vendor spec (Focus Pro 30K sensor). ZERO_LED for
        // brightness is OpenRazer's word only, but no group answers it, so the slider is
        // hidden. Two later reports on the cable (credited to tekumara) passed DPI and stages.
        // Their polling read answered 0x04, which is 250 Hz. No LED group answers brightness,
        // on the cable or the dongle, but the zone effect read answers on 0x00 and 0x0A, and
        // the dongle's owner can switch effects: its lighting is effects only.
        // A 0.10.0 report on the cable (2026-11-22, sent twice) passed polling: it read
        // 250 Hz, set 500 Hz and went back. Its lighting step marked lighting as not on this
        // mouse, because the test only ran when some group answered brightness.
        // A 0.13.0 report on the cable (#251, tekumara, firmware v1.0, 2026-12-13) passed
        // lighting: red sent to 0x00 and 0x0A showed. The mouse's own effect read as 0, so what
        // was running isn't known, and the test put the app's own colour there instead, which
        // the mouse took. One pass is enough here because the dongle passed twice on the same
        // zones.
        .init(pid: 0x00C7, name: "Razer Pro Click V2 Vertical Edition (Wired)", unverified: [], hasBattery: true, hasLighting: true, maxDPI: 30000, transactionId: 0x1f, matrixTransactionId: 0x1f, brightnessLed: Razer.zeroLed, connection: .wired, silhouette: .cobra, dischargeCurveModelKey: nil, hasBrightness: false, model: RazerDevices.proClickV2Vertical),
        // Its HyperSpeed dongle (in-app report on firmware v1.0, no credit given): battery, DPI
        // and stages, and polling passed with 0x1f. 0xFF and 0x80 time out, which is why the
        // first tries over it found nothing. Lighting as on the cable: effects, no brightness.
        // Three 0.11.0 reports (2026-11-30, three owners) with red sent to 0x00 only: it
        // showed over breathing, not over spectrum (one fail, one owner couldn't tell). The
        // zone read answers on 0x0A too, so effects now go there as well. Still unverified.
        // The first report since (0.12.1, firmware v1.0, 2026-12-05, no credit given) passed:
        // the red showed and the effect came back. The second (0.13.0, 2026-12-15, no credit
        // given) passed too, so lighting is verified here.
        .init(pid: 0x00C8, name: "Razer Pro Click V2 Vertical Edition", unverified: [], hasBattery: true, hasLighting: true, maxDPI: 30000, transactionId: 0x1f, matrixTransactionId: 0x1f, brightnessLed: Razer.zeroLed, connection: .wirelessDongle, silhouette: .cobra, dischargeCurveModelKey: nil, hasBrightness: false, model: RazerDevices.proClickV2Vertical),
        // Naga Pro over the dongle (#69): battery, DPI and stages, polling, static color and
        // brightness all passed the in-app test with 0x1f. 0xFF and 0x80 time out. It has
        // three lit zones and LOGO, SCROLL and BACKLIGHT all answer brightness (ZERO refuses),
        // so the slider writes all three.
        .init(pid: 0x0090, name: "Razer Naga Pro (Wireless)", unverified: [], hasBattery: true, hasLighting: true, maxDPI: 20000, transactionId: 0x1f, matrixTransactionId: 0x1f, extraBrightnessLeds: [Razer.scrollLed, Razer.backlightLed], connection: .wirelessDongle, silhouette: .cobra, dischargeCurveModelKey: nil),
        // Naga Pro on the cable (in-app report on firmware v2.2, no credit given): battery, DPI
        // and stages, polling, static color and brightness all passed with 0x1f, and every id
        // answers. LOGO, SCROLL and BACKLIGHT answer brightness, as over the dongle.
        .init(pid: 0x008F, name: "Razer Naga Pro (Wired)", unverified: [], hasBattery: true, hasLighting: true, maxDPI: 20000, transactionId: 0x1f, matrixTransactionId: 0x1f, extraBrightnessLeds: [Razer.scrollLed, Razer.backlightLed], connection: .wired, silhouette: .cobra, dischargeCurveModelKey: nil),
        // Naga V3 Pro over the dongle (#33, report from chris-agnew): battery, DPI and stages,
        // polling, static color and brightness all passed with 0x1f. 0xFF and 0x80 time out.
        // Same three-zone lighting as the Naga Pro, so the slider writes all three. The
        // firmware echoed a 45000 DPI write; 30000 is the vendor spec.
        .init(pid: 0x00E8, name: "Razer Naga V3 Pro (Wireless)", unverified: [], hasBattery: true, hasLighting: true, maxDPI: 30000, transactionId: 0x1f, matrixTransactionId: 0x1f, extraBrightnessLeds: [Razer.scrollLed, Razer.backlightLed], connection: .wirelessDongle, silhouette: .cobra, dischargeCurveModelKey: nil),
        // Naga V3 Pro on the cable (two in-app reports, one from chris-agnew): every test passed
        // with 0x1f, the same zones as the dongle. Its control interface is the second one.
        .init(pid: 0x00E7, name: "Razer Naga V3 Pro (Wired)", unverified: [], hasBattery: true, hasLighting: true, maxDPI: 30000, transactionId: 0x1f, matrixTransactionId: 0x1f, extraBrightnessLeds: [Razer.scrollLed, Razer.backlightLed], connection: .wired, silhouette: .cobra, dischargeCurveModelKey: nil),
        // Naga Trinity (in-app report, no credit given): wired only, so no battery (0x05).
        // DPI, polling, static color and brightness passed with 0x1f. LOGO and SCROLL answer
        // brightness, ZERO and BACKLIGHT return 0x03. 16000 is OpenRazer's DPI_MAX. A second
        // report from another owner saw neither the dim nor the red, though every write
        // succeeded; kept verified until a third report says which one is right. The third
        // (0.11.0, firmware v1.2, 2026-11-28, no credit given) saw neither either, again with
        // every write acked: two misses to one pass. Its zone reads answer on LOGO, SCROLL and
        // the side (0x11), all on spectrum, and ZERO answers as LOGO. That owner's mouse has
        // three onboard slots with slot 2 active, while every write names slot 1 (the first
        // argument, OpenRazer's VARSTORE). On the Basilisk V4 Pro (PR #55) a write to a slot
        // that isn't active is acked and changes nothing, which would explain both misses.
        // Its effects also go to each zone (`effectZones`), in case ZERO_LED is the problem.
        // By 2026-12-06 there were three passes and seven missed runs, in two patterns:
        // - Slot 2 active, no Razer software (2026-11-28 and 12-01): neither the dim nor the
        //   red. The app's lighting now goes to the slot in use (`lightsInActiveSlot`).
        // - Slot 1 with Razer's software running (12-05 twice, 12-06): the dim, but not the
        //   red. A Huntsman Mini on one of those Macs missed its red the same way, so Razer's
        //   software putting its own colours back is the likely cause. One run with only its
        //   helper services passed, and so did one with none of it (12-06, macOS 14.5).
        // The October misses (0.6.1) recorded neither the slot nor the software. No report
        // has tried slot 2 since the test began to follow the slot, so lighting is offered
        // but stays unverified until one passes there.
        .init(pid: 0x0067, name: "Razer Naga Trinity", unverified: [.lighting], hasBattery: false, hasLighting: true, maxDPI: 16000, transactionId: 0x1f, matrixTransactionId: 0x1f, extraBrightnessLeds: [Razer.scrollLed], connection: .wired, silhouette: .cobra, dischargeCurveModelKey: nil, notOnMouse: [.battery], sideKeysTypeNumbers: true),
        // Naga Classic Edition (in-app report on 0.10.0, firmware v1.0, credit spellbook):
        // wired only, so no battery (0x05). DPI and stages, polling and lighting passed with
        // 0x1f. LOGO and SCROLL answer brightness, both dimmed and came back, and the red
        // showed. The zone effect read also answers on 0x04, 0x0A and 0x11. Its 12-key side
        // grid types 1 to 0, minus and equals. 16000 is the vendor spec, as on the Trinity.
        .init(pid: 0x0093, name: "Razer Naga Classic Edition", unverified: [], hasBattery: false, hasLighting: true, maxDPI: 16000, transactionId: 0x1f, matrixTransactionId: 0x1f, extraBrightnessLeds: [Razer.scrollLed], connection: .wired, silhouette: .cobra, dischargeCurveModelKey: nil, notOnMouse: [.battery]),
        // Naga Epic (in-app report on 0.12.1, firmware v1.4, 2026-12-07, no credit given): an
        // older Naga that works by cable or through its charging dock. Battery (100%, not
        // charging) and polling (1000 to 500 Hz and back) passed with 0x1f, and every id answers
        // the firmware read. The usual DPI read (04/85) returned 0x03: OpenRazer gives this
        // mouse the one-byte command, with 0xFF, so only that pair uses 0xFF here. Nobody has
        // tried it from this app, so DPI is unverified. Every extended-matrix lighting zone
        // refused. OpenRazer drives only its scroll light, with older commands the app doesn't
        // build, so lighting stays hidden. 5600 is OpenRazer's DPI_MAX.
        // The report didn't say cable or dock, and OpenRazer has this one id for the mouse. The
        // community usb.ids list names 0x001F the cable and 0x0021 the dock, so this row is the
        // cable. Unknown: whether the dock's id takes the same commands. It has no row.
        .init(pid: 0x001F, name: "Razer Naga Epic (Wired)", unverified: [.dpi, .lighting], hasBattery: true, hasLighting: false, maxDPI: 5600, transactionId: 0x1f, matrixTransactionId: 0x1f, transactionOverrides: [0x0401: 0xff, 0x0481: 0xff], connection: .wired, silhouette: .cobra, dischargeCurveModelKey: nil, usesOneByteDPI: true),
        // Naga Chroma (in-app report, no credit given): an older wired-only Naga. DPI and
        // polling passed with 0x1f. Its battery read answers zeros. The extended-matrix
        // brightness commands are acknowledged but every zone reads back 0 and nothing
        // changes, so it likely takes the older standard-matrix (class 0x03) lighting
        // commands. Lighting stays off until those are tried. The DPI stages read fails (0x03).
        .init(pid: 0x0053, name: "Razer Naga Chroma", unverified: [.lighting], hasBattery: false, hasLighting: false, maxDPI: 16000, transactionId: 0x1f, matrixTransactionId: 0x1f, connection: .wired, silhouette: .cobra, dischargeCurveModelKey: nil, notOnMouse: [.battery]),
        // Mouse Dock Pro: the dock acts as the receiver for the mouse paired to it, so what
        // answers is that mouse. The one report (no credit given) had a Naga V3 Pro behind
        // it: battery, DPI, static color and brightness passed with 0x1f. The classic polling
        // command answers "not supported" (0x05). Brightness stays on LOGO_LED alone, since
        // other mice the dock pairs with may lack the Naga's side panel. The dock's own
        // lighting is not reachable here. Its cable is the mouse's own link, under the mouse's
        // own product id, so the test doesn't ask for one.
        // A 0.10.0 report (credit maesta2), with a Basilisk V4 HyperSpeed on the dock, passed
        // polling with polling_rate2: it read 8000 Hz, set 500 Hz and put 8000 back, so the top
        // rate is 8000. Identify failed there only because that mouse has no lights: the
        // dock's lighting is the mouse's, and this row's comes from a Naga V3 Pro.
        // A second 0.10.0 report (firmware v1.1, credit Kartas), with a Naga V3 Pro on it,
        // passed everything: polling 8000 Hz to 500 and back, and LOGO, SCROLL and BACKLIGHT
        // dimmed and turned red.
        .init(pid: 0x00A4, name: "Razer Mouse Dock Pro", unverified: [], hasBattery: true, hasLighting: true, maxDPI: 30000, transactionId: 0x1f, matrixTransactionId: 0x1f, connection: .wirelessDongle, silhouette: .cobra, dischargeCurveModelKey: nil, hasCableLink: false, usesPollingRate2: true, maxPollingRate: 8000),
        // Mouse Dock V2 Pro: like the Mouse Dock Pro, a charging dock that is the receiver for
        // the mouse on it. One report (credited to cparedes) with a Basilisk V4 Pro on it:
        // battery, DPI and stages, and lighting passed with 0x1f. The classic polling command
        // answers 0x05, as on the V4 Pro itself. Brightness on LOGO_LED alone, as on the first
        // dock. 35000 covers the V4 Pro. The dock doesn't say which mouse is on it, so the
        // slider goes that high for any mouse, and one with a lower ceiling holds its own top.
        // No cable test, as on the first dock.
        // A 0.10.0 report (2026-11-24) passed polling with polling_rate2: it read 8000 Hz, set
        // 500 Hz and went back, so the picker goes to 8000 as on the first dock.
        // Another (2026-11-25) passed polling again, 2000 Hz to 500 and back. Identify failed:
        // the firmware read 0.0 on most ids, likely the dock answering with no mouse awake on
        // it. The row stands.
        .init(pid: 0x00F1, name: "Razer Mouse Dock V2 Pro", unverified: [], hasBattery: true, hasLighting: true, maxDPI: 35000, transactionId: 0x1f, matrixTransactionId: 0x1f, connection: .wirelessDongle, silhouette: .cobra, dischargeCurveModelKey: nil, hasCableLink: false, usesPollingRate2: true, maxPollingRate: 8000),
        // HyperFlux V2 charging mat: like the Mouse Dock Pro, the mat is the receiver for the
        // mouse on it, so what answers is that mouse. The one report (no credit given) passed
        // battery, DPI and stages, and polling with 0x1f. 0x80 times out, and 0xFF answers with
        // a different firmware (v1.0.16, likely the mat itself) and times out on every lighting
        // read, so 0xFF reaches another device than 0x1f does. The mouse behind it
        // has a tilt wheel and answers Smart Reel, but the report doesn't name it. LOGO and
        // SCROLL answer brightness and the static red showed. A second report, on 0.8.0 with
        // mat firmware v2.50, passed everything again and confirmed the lights went dark and
        // then red, so lighting is verified too. It also read charging as on, which is why
        // `canCharge` stays true here. Brightness stays on LOGO_LED alone, as on the dock.
        // The firmware echoed a 45000 DPI write; 30000 matches the dock's row.
        // The mat has no cable mode for the mouse, so no cable link is asked about.
        .init(pid: 0x00CF, name: "Razer HyperFlux V2", unverified: [], hasBattery: true, hasLighting: true, maxDPI: 30000, transactionId: 0x1f, matrixTransactionId: 0x1f, connection: .wirelessDongle, silhouette: .cobra, dischargeCurveModelKey: nil, hasCableLink: false),
        // Basilisk V4 HyperSpeed over the dongle (in-app report, no credit given): battery and
        // DPI answered with 0x1f. 0xFF and 0x80 time out. Every LED group the sweep asks refuses
        // a brightness read. The classic polling command answers "not supported" (0x05), and
        // 1000 Hz is its top rate (HyperSpeed). The 26000 DPI
        // ceiling is the app's default for unknown models, not a measured value. The name has
        // no "(Wireless)": usage stats count models by it, and 0.6 already sent it this way.
        // A 0.12.1 report (firmware v1.0, 2026-12-06, no credit given) got 0x05 from
        // polling_rate2 too, so the test marked polling as not on this mouse. The cable takes
        // polling_rate2, so the dongle may simply fix the rate. One report: polling stays
        // unverified until another dongle says the same.
        // Two more 0.12.1 reports (2026-12-08, firmware v1.0, two Macs, one with no Razer
        // software) got the same 0x05, and so did two on 0.13.0 (2026-12-13). Five reports agree, so
        // the picker was hidden and a profile left the rate alone (`ignoresPollingWrites`).
        // k4ton found why (#55, firmware v1.0): this dongle takes its own pair, 00:0E to set and
        // 00:8E to read (`PollingCommand.basiliskV4HyperSpeed`, openrazer/openrazer#2959). On
        // their mouse it read 1000 Hz, set 500 Hz and read 500 back. So the picker is back with
        // 125, 500 and 1000 Hz.
        // Four 0.15.0 reports from three Macs (2026-12-24, firmware v1.0, slot 1, no credit given)
        // passed polling with it: 1000 Hz to 500 and back. So polling is verified.
        // k4ton also found its lighting (#55): brightness and effects go to ZERO_LED, and
        // brightness reads back only on 0x0A (`brightnessReadLed`), which is why the sweep found
        // nothing. Their device test on slot 1 (2026-11-24, a build of #55) dimmed the lights
        // and turned them red, but read 0 on 0x0A before it. On 2026-12-24 60% and 33% each
        // read back right there, straight after the write.
        // A 0.16.1 report (2026-12-31, firmware v1.0, slot 1, no Razer software, no credit given)
        // settled it: a lit mouse read 85 on 0x0A before anything was written, the owner saw the
        // dim and the red, and both went back. So lighting is verified.
        .init(pid: 0x00EA, name: "Razer Basilisk V4 HyperSpeed", unverified: [], hasBattery: true, hasLighting: true, maxDPI: 26000, transactionId: 0x1f, matrixTransactionId: 0x1f, brightnessLed: Razer.zeroLed, brightnessReadLed: Razer.underglowLed, connection: .wirelessDongle, silhouette: .cobra, dischargeCurveModelKey: nil, pollingCommand: .basiliskV4HyperSpeed),
        // Basilisk V4 Pro over the dongle (in-app report, no credit given): battery, DPI and
        // stages, static color and brightness passed with 0x1f. LOGO and SCROLL answer
        // brightness, ZERO and BACKLIGHT return 0x03. The classic polling command answers
        // "not supported" (0x05), the same gap as the V4 HyperSpeed, so the row stays
        // unverified. 35000 is the vendor spec (its Focus Pro 35K sensor).
        // A 0.10.0 report (firmware v1.2) passed polling with polling_rate2, 1000 Hz to 500
        // and back. 8000 Hz is from fn-milans's work on this mouse (#55).
        // A later one (firmware v1.1, 2026-11-23) saw the red but not the dim. The dim reaches
        // LOGO and SCROLL only, and the zone read lists 0x0A too, so the underglow may have
        // stayed lit. One report against earlier passes: the row stands.
        .init(pid: 0x00E3, name: "Razer Basilisk V4 Pro (Wireless)", unverified: [], hasBattery: true, hasLighting: true, maxDPI: 35000, transactionId: 0x1f, matrixTransactionId: 0x1f, extraBrightnessLeds: [Razer.scrollLed], connection: .wirelessDongle, silhouette: .cobra, dischargeCurveModelKey: nil, usesPollingRate2: true, maxPollingRate: 8000),
        // Basilisk V4 Pro on the cable (in-app report on firmware v1.1 from by_hlz): battery,
        // DPI and stages, static color and brightness passed with 0x1f, and every id answers.
        // LOGO and SCROLL answer brightness. The classic polling command answers 0x05, as over
        // the dongle. Its control interface is the fourth one. Same 35000 ceiling as the dongle.
        // A 0.10.0 report (firmware v1.2, credit Maude) passed polling with polling_rate2,
        // 1000 Hz to 500 and back. 8000 Hz is from fn-milans's work on this mouse (#55).
        .init(pid: 0x00E2, name: "Razer Basilisk V4 Pro (Wired)", unverified: [], hasBattery: true, hasLighting: true, maxDPI: 35000, transactionId: 0x1f, matrixTransactionId: 0x1f, extraBrightnessLeds: [Razer.scrollLed], connection: .wired, silhouette: .cobra, dischargeCurveModelKey: nil, usesPollingRate2: true, maxPollingRate: 8000),
        // DeathAdder V3 HyperSpeed over the dongle (in-app report, no credit given): DPI and
        // stages and polling passed with 0x1f. It has no lighting (every group answers 0x05).
        // The battery read timed out in the first report and in a 0.7.0 run on firmware v1.10,
        // then answered with 0x1f in a 0.7.0 run on v1.2. The timeouts look like the mouse
        // sleeping, but a v1.10 quirk isn't ruled out.
        .init(pid: 0x00C5, name: "Razer DeathAdder V3 HyperSpeed", unverified: [], hasBattery: true, hasLighting: false, maxDPI: 26000, transactionId: 0x1f, matrixTransactionId: 0x1f, connection: .wirelessDongle, silhouette: .cobra, dischargeCurveModelKey: nil, notOnMouse: [.lighting]),
        // DeathAdder V3 HyperSpeed on the cable (two in-app reports, one credited to fxaxg):
        // battery, DPI and stages, and polling passed with 0x1f on firmware v1.10 and v1.2.
        // Every lighting group answers 0x05, as over the dongle. The name has no "(Wired)",
        // to match the dongle row and what the mouse reports, so usage stats count it as one
        // model. modelName still pairs the two rows by name.
        .init(pid: 0x00C4, name: "Razer DeathAdder V3 HyperSpeed", unverified: [], hasBattery: true, hasLighting: false, maxDPI: 26000, transactionId: 0x1f, matrixTransactionId: 0x1f, connection: .wired, silhouette: .cobra, dischargeCurveModelKey: nil, notOnMouse: [.lighting]),
        // DeathAdder V2 Pro over the dongle (in-app report, no credit given): battery answered
        // with 0x1f (0x3f and 0x08 answer too; 0xFF and 0x80 time out). A 0.7.0 report then
        // passed DPI, polling and lighting. Only LOGO answers brightness; the rest return
        // 0x03. 20000 is the vendor spec.
        .init(pid: 0x007D, name: "Razer DeathAdder V2 Pro (Wireless)", unverified: [], hasBattery: true, hasLighting: true, maxDPI: 20000, transactionId: 0x1f, matrixTransactionId: 0x1f, connection: .wirelessDongle, silhouette: .cobra, dischargeCurveModelKey: nil),
        // DeathAdder V2 Pro on the cable (in-app report on firmware v2.1, no credit given):
        // battery (charging), DPI and stages, and polling passed with 0x1f. Only LOGO answers
        // brightness, as over the dongle. Taking it to 0 worked, but every command after that
        // failed at the USB level, the restore included, so the logo may have been left dark.
        // A second report (0.9.0, firmware v2.5) then passed lighting on the cable: LOGO went
        // dark, turned red and came back, with every command answering. The zone effect read
        // answers on 0x00, 0x04 and 0x0A. The failure was on firmware v2.1 and the pass on
        // v2.5, and the table can't tell them apart, so lighting is on for both. If a v2.1
        // owner reports the logo stuck dark again, a firmware gate is the fix.
        .init(pid: 0x007C, name: "Razer DeathAdder V2 Pro (Wired)", unverified: [], hasBattery: true, hasLighting: true, maxDPI: 20000, transactionId: 0x1f, matrixTransactionId: 0x1f, connection: .wired, silhouette: .cobra, dischargeCurveModelKey: nil),
        // Viper V3 HyperSpeed over the dongle (in-app report, no credit given): battery, DPI and
        // stages, and polling all passed with 0x1f (0x3f and 0x08 answer too; 0xFF and 0x80 time
        // out). It has no lighting: every group answers 0x05. The firmware echoed a 45000 DPI
        // write, so the echo can't bound it: 26000 is the ceiling of its Focus X 26K sensor. It
        // runs on an AA cell, so it has no cable mode to ask about.
        .init(pid: 0x00B8, name: "Razer Viper V3 HyperSpeed", unverified: [], hasBattery: true, hasLighting: false, maxDPI: 26000, transactionId: 0x1f, matrixTransactionId: 0x1f, connection: .wirelessDongle, silhouette: .cobra, dischargeCurveModelKey: nil, hasCableLink: false, canCharge: false, notOnMouse: [.lighting]),
        // Viper V4 Pro on the cable (in-app report, no credit given): battery and DPI and stages
        // passed with 0x1f (every id tried answers on the cable). It has no lighting: every group
        // answers 0x05. The classic polling command answers "not supported" (0x05), as on the
        // Basilisk V4 models, so it takes polling_rate2. Its read answered `00 01`, 8000 Hz,
        // Its control interface is the fourth one. Its sensor is the Focus Pro 50K, but 45000
        // is as high as the app writes (the driver's clamp), and the firmware echoed it.
        // A 0.10.0 report (firmware v1.4, credit Kartas) passed polling with polling_rate2: it
        // read 8000 Hz, set 500 Hz and put 8000 back.
        .init(pid: 0x00E5, name: "Razer Viper V4 Pro (Wired)", unverified: [], hasBattery: true, hasLighting: false, maxDPI: 45000, transactionId: 0x1f, matrixTransactionId: 0x1f, connection: .wired, silhouette: .cobra, dischargeCurveModelKey: nil, usesPollingRate2: true, maxPollingRate: 8000, notOnMouse: [.lighting]),
        // Viper V4 Pro over the dongle (in-app report from Robotxm): battery and DPI and stages
        // passed with 0x1f, and every id tried answers. No lighting (every group answers 0x05),
        // and the classic polling command answers 0x05, as on its cable. Same 45000 ceiling.
        // 8000 Hz is the vendor spec for its HyperPolling dongle.
        // Two 0.10.0 runs over the dongle (firmware v1.4, the same day the cable passed) failed
        // polling: both polling_rate2 writes for 500 Hz answered 0x02, but the read stayed at
        // 8000 Hz. So the picker was hidden (`ignoresPollingWrites`) until a report showed a
        // rate landing. A 0.11.0 report (firmware v1.2, 2026-12-01) did: polling_rate2 read
        // 1000 Hz, set 500 Hz, read 500 back and put 1000 back. One pass to two fails, and the
        // fails differ in firmware and starting rate, so the picker shows again but polling
        // stays unverified: the device test keeps asking until more reports confirm it.
        // Two more passes (2026-12-05 and 12-06, no credit given): firmware v1.2 on 0.12.1 and
        // v1.1 on 0.10.0, each 1000 Hz to 500 and back. Three passes on v1.1 and v1.2 (the two
        // v1.2 ones may be one owner) against the two v1.4 misses from one owner, which
        // started at 8000 Hz. Polling is verified; a v1.4 mouse at 8000 Hz is the case to
        // watch for in issue reports.
        // Another pass (0.15.0, 2026-12-28, firmware v1.1): 2000 Hz to 500 and back.
        .init(pid: 0x00E6, name: "Razer Viper V4 Pro (Wireless)", unverified: [], hasBattery: true, hasLighting: false, maxDPI: 45000, transactionId: 0x1f, matrixTransactionId: 0x1f, connection: .wirelessDongle, silhouette: .cobra, dischargeCurveModelKey: nil, usesPollingRate2: true, maxPollingRate: 8000, notOnMouse: [.lighting]),
        // Basilisk V4 HyperSpeed on the cable (two in-app reports, no credit given): battery and
        // DPI and stages passed with 0x1f, and every id answers. As over the dongle, every LED
        // group refuses brightness and the classic polling command answers 0x05. Its control
        // interface is the fourth one. The owner found 2 of its 4 thumb buttons and one wheel
        // tilt unusable for remapping: the tilt sends horizontal scroll (consumer page 0x238),
        // and the other two thumb buttons sent nothing standard during the button step.
        // Two 0.10.0 reports (firmware v1.0, 2026-11-23) passed polling with polling_rate2:
        // 1000 Hz to 500 and back. Lighting stays off: no group answers brightness, though the
        // zone effect read answers on 0x00 and 0x0A.
        .init(pid: 0x00EB, name: "Razer Basilisk V4 HyperSpeed (Wired)", unverified: [], hasBattery: true, hasLighting: false, maxDPI: 26000, transactionId: 0x1f, matrixTransactionId: 0x1f, connection: .wired, silhouette: .cobra, dischargeCurveModelKey: nil, usesPollingRate2: true),
        // Pro Click V2 over the dongle (in-app report, no credit given): battery, DPI and stages,
        // and polling passed with 0x1f. 0xFF and 0x80 time out. No brightness (every group
        // returns 0x03). 30000 is the vendor spec, as for the Vertical Edition. Its zone effect
        // read answers on 0x00 and 0x0A, though, and a cable report's owner wrote "Lighting no
        // longer working": it may take effects without brightness, like the Vertical. A 0.11.0
        // report over the dongle (firmware v1.0, 2026-11-28, no credit given) says the same:
        // brightness 0x03 on every group, zone reads on 0x00 and 0x0A, and the owner wrote that
        // the mouse does have lights. So it is set up as the Vertical is: effects on ZERO_LED
        // and 0x0A (`effectZones`), no slider, lighting unverified until the test's red step lands.
        // It has landed since: three dongle reports saw the red (the last on 0.13.0, 2026-12-16,
        // no credit given) against one miss, so lighting is verified here. The miss sent the same
        // writes as the passes, from the same spectrum start, with the same Razer software
        // running, and both zones acked the red. Its owner had seen the red four hours earlier,
        // so the miss most likely came from the answer, not the mouse.
        .init(pid: 0x00D1, name: "Razer Pro Click V2", unverified: [], hasBattery: true, hasLighting: true, maxDPI: 30000, transactionId: 0x1f, matrixTransactionId: 0x1f, connection: .wirelessDongle, silhouette: .cobra, dischargeCurveModelKey: nil, hasBrightness: false),
        // Its cable (in-app report on firmware v1.0, no credit given): battery, DPI and stages,
        // and polling passed with 0x1f. Lighting as over the dongle. A 0.13.0 report on the cable
        // (2026-12-16, no credit given) passed everything, the red included. One pass is enough
        // here because the dongle passed on the same zones, as on the Vertical's cable.
        .init(pid: 0x00D0, name: "Razer Pro Click V2 (Wired)", unverified: [], hasBattery: true, hasLighting: true, maxDPI: 30000, transactionId: 0x1f, matrixTransactionId: 0x1f, connection: .wired, silhouette: .cobra, dischargeCurveModelKey: nil, hasBrightness: false),
        // Pro Click over the dongle and on the cable (in-app reports on firmware v1.2, no credit
        // given): battery, DPI and stages, and polling passed with 0x1f, and every id answers.
        // No lighting: every group answers 0x05. The firmware echoed a 45000 DPI write; 16000
        // is the vendor spec. Both rows carry the name the mouse reports, so usage stats count
        // it as one model.
        .init(pid: 0x0077, name: "Razer Pro Click", unverified: [], hasBattery: true, hasLighting: false, maxDPI: 16000, transactionId: 0x1f, matrixTransactionId: 0x1f, connection: .wirelessDongle, silhouette: .cobra, dischargeCurveModelKey: nil, notOnMouse: [.lighting]),
        .init(pid: 0x0080, name: "Razer Pro Click", unverified: [], hasBattery: true, hasLighting: false, maxDPI: 16000, transactionId: 0x1f, matrixTransactionId: 0x1f, connection: .wired, silhouette: .cobra, dischargeCurveModelKey: nil, notOnMouse: [.lighting]),
        // Viper (in-app report on firmware v1.3, no credit given): a wired-only mouse. DPI and
        // stages, polling, static color and brightness passed with 0x1f, and every id answers.
        // The battery read answers 0x05. Only LOGO answers brightness. 16000 is the vendor
        // spec. The owner found the two left side buttons not detected for remapping.
        .init(pid: 0x0078, name: "Razer Viper", unverified: [], hasBattery: false, hasLighting: true, maxDPI: 16000, transactionId: 0x1f, matrixTransactionId: 0x1f, connection: .wired, silhouette: .cobra, dischargeCurveModelKey: nil, notOnMouse: [.battery]),
        // Viper Mini (in-app report on firmware v1.1, no credit given): DPI, polling and
        // lighting passed with 0x1f, and every id answers. LOGO dimmed, turned red and came
        // back. No battery (0x05). It holds a single DPI stage. 8500 is the vendor spec.
        .init(pid: 0x008A, name: "Razer Viper Mini", unverified: [], hasBattery: false, hasLighting: true, maxDPI: 8500, transactionId: 0x1f, matrixTransactionId: 0x1f, connection: .wired, silhouette: .cobra, dischargeCurveModelKey: nil, notOnMouse: [.battery]),
        // Viper Mini Signature Edition on its cable (in-app report on 0.9.0, firmware v1.5, no
        // credit given): battery (charging), DPI and polling passed with 0x1f, and every id
        // answers. No lighting: every group answers 0x05. It holds a single DPI stage. 30000 is
        // the vendor spec. Its dongle is the next row.
        .init(pid: 0x009E, name: "Razer Viper Mini Signature Edition (Wired)", unverified: [], hasBattery: true, hasLighting: false, maxDPI: 30000, transactionId: 0x1f, matrixTransactionId: 0x1f, connection: .wired, silhouette: .cobra, dischargeCurveModelKey: nil, notOnMouse: [.lighting]),
        // Its dongle (in-app report on 0.12.1, firmware v1.5, 2026-12-05, no credit given):
        // battery, DPI and polling passed with 0x1f. As on the cable, no lighting: no group
        // answers brightness, and every zone read answers 0x05. It holds a single DPI stage.
        .init(pid: 0x009F, name: "Razer Viper Mini Signature Edition (Wireless)", unverified: [], hasBattery: true, hasLighting: false, maxDPI: 30000, transactionId: 0x1f, matrixTransactionId: 0x1f, connection: .wirelessDongle, silhouette: .cobra, dischargeCurveModelKey: nil, notOnMouse: [.lighting]),
        // DeathAdder V2 Mini (two in-app reports on 0.9.0, no credit given): DPI and stages, and
        // polling passed with 0x1f on firmware v1.0 and v1.2, and every id answers. The battery
        // read answers 0x05. Only LOGO answers brightness, and it dimmed both times, but the red
        // showed on v1.2 only. One each way, so lighting stays hidden until a third report
        // settles it. 8500 is the vendor spec.
        // Third report (0.11.0, firmware v1.2, 2026-11-29, no credit given): with per-zone
        // effects the logo dimmed and turned red. Two passes to one, so lighting is on.
        .init(pid: 0x008C, name: "Razer DeathAdder V2 Mini", unverified: [], hasBattery: false, hasLighting: true, maxDPI: 8500, transactionId: 0x1f, matrixTransactionId: 0x1f, connection: .wired, silhouette: .cobra, dischargeCurveModelKey: nil, notOnMouse: [.battery]),
        // DeathAdder V3 Pro over its first dongle (in-app report on firmware v2.1, no credit
        // given): battery, DPI and stages, and polling passed with 0x1f. 0xFF and 0x80 time
        // out. No lighting: every group returns 0x03. It also answers the polling_rate2 read,
        // but the classic command works. 30000 is the vendor spec. The later generation reports
        // the same name, so each row names its model to keep one's cable from pairing with the
        // other's dongle.
        .init(pid: 0x00B7, name: "Razer DeathAdder V3 Pro", unverified: [], hasBattery: true, hasLighting: false, maxDPI: 30000, transactionId: 0x1f, matrixTransactionId: 0x1f, connection: .wirelessDongle, silhouette: .cobra, dischargeCurveModelKey: nil, notOnMouse: [.lighting], model: RazerDevices.deathAdderV3Pro),
        // Its cable (in-app report on firmware v2.2, no credit given): battery (charging), DPI,
        // and polling passed with 0x1f, and every id answers. No lighting: every group returns
        // 0x03. It holds a single DPI stage, and took a 45000 write without clamping.
        .init(pid: 0x00B6, name: "Razer DeathAdder V3 Pro", unverified: [], hasBattery: true, hasLighting: false, maxDPI: 30000, transactionId: 0x1f, matrixTransactionId: 0x1f, connection: .wired, silhouette: .cobra, dischargeCurveModelKey: nil, notOnMouse: [.lighting], model: RazerDevices.deathAdderV3Pro),
        // DeathAdder V3 Pro over its later dongle (in-app report on firmware v2.0, no credit
        // given): the same results as the first one.
        .init(pid: 0x00C3, name: "Razer DeathAdder V3 Pro", unverified: [], hasBattery: true, hasLighting: false, maxDPI: 30000, transactionId: 0x1f, matrixTransactionId: 0x1f, connection: .wirelessDongle, silhouette: .cobra, dischargeCurveModelKey: nil, notOnMouse: [.lighting], model: RazerDevices.deathAdderV3ProLater),
        // Its cable (in-app report on 0.15.0, firmware v2.0, 2026-12-28, no credit given): battery
        // (charging), DPI and stages (five, 400 to 6400), and polling passed with 0x1f, and every
        // id answers. No lighting: every group returns 0x03. The polling_rate2 read isn't supported.
        .init(pid: 0x00C2, name: "Razer DeathAdder V3 Pro", unverified: [], hasBattery: true, hasLighting: false, maxDPI: 30000, transactionId: 0x1f, matrixTransactionId: 0x1f, connection: .wired, silhouette: .cobra, dischargeCurveModelKey: nil, notOnMouse: [.lighting], model: RazerDevices.deathAdderV3ProLater),
        // Viper V3 Pro SE over the dongle (in-app report on firmware v1.0, no credit given):
        // battery, DPI and stages, and polling passed with 0x1f. 0xFF and 0x80 time out. No
        // lighting: every group answers 0x05. 35000 is the vendor spec. Its cable has no row.
        .init(pid: 0x00DF, name: "Razer Viper V3 Pro SE", unverified: [], hasBattery: true, hasLighting: false, maxDPI: 35000, transactionId: 0x1f, matrixTransactionId: 0x1f, connection: .wirelessDongle, silhouette: .cobra, dischargeCurveModelKey: nil, notOnMouse: [.lighting]),
        // Viper 8KHz (in-app report on firmware v1.0, no credit given): a wired-only mouse.
        // DPI and stages, static color and brightness passed with 0x1f, and every id answers.
        // Only LOGO answers brightness. The battery read answers 0x05. The classic polling
        // command answers 0x05 too, while the polling_rate2 read answers, so like the Basilisk
        // V4 models it takes that pair, and polling stays unverified until a test passes it.
        // 20000 is the vendor spec.
        // A 0.10.0 report (firmware v1.3) passed polling with polling_rate2: it read 8000 Hz,
        // set 500 Hz and put 8000 back.
        .init(pid: 0x0091, name: "Razer Viper 8KHz", unverified: [], hasBattery: false, hasLighting: true, maxDPI: 20000, transactionId: 0x1f, matrixTransactionId: 0x1f, connection: .wired, silhouette: .cobra, dischargeCurveModelKey: nil, usesPollingRate2: true, maxPollingRate: 8000, notOnMouse: [.battery]),
        // Naga V2 HyperSpeed over the dongle (two in-app reports on firmware v1.1, no credit
        // given): battery, DPI and stages, and polling passed with 0x1f. 0xFF and 0x80 time out.
        // No lighting: every group answers 0x05. The charging read answers 0x05 too: it runs on
        // an AA cell, so it has no cable mode to ask about. 30000 is the vendor spec.
        .init(pid: 0x00B4, name: "Razer Naga V2 HyperSpeed", unverified: [], hasBattery: true, hasLighting: false, maxDPI: 30000, transactionId: 0x1f, matrixTransactionId: 0x1f, connection: .wirelessDongle, silhouette: .cobra, dischargeCurveModelKey: nil, hasCableLink: false, canCharge: false, notOnMouse: [.lighting]),
        // Naga V2 Pro over its dongle (in-app report on 0.14.0, firmware v1.2, 2026-12-20, no
        // credit given): battery and charging, DPI and stages (400 to 12500), polling, and
        // lighting all passed with 0x1f. 0xFF and 0x80 time out. LOGO (0x04) and BACKLIGHT
        // (0x05) dimmed and came back, and a static red on ZERO_LED showed. Its button table
        // gives the side plate's keys keyboard keys (1 to 0, - and =). Lights and DPI as on its
        // cable (0x00A7). 30000 is the vendor spec.
        .init(pid: 0x00A8, name: "Razer Naga V2 Pro (Wireless)", unverified: [], hasBattery: true, hasLighting: true, maxDPI: 30000, transactionId: 0x1f, matrixTransactionId: 0x1f, extraBrightnessLeds: [Razer.backlightLed], connection: .wirelessDongle, silhouette: .cobra, dischargeCurveModelKey: nil),
        // Naga V2 Pro on the cable (in-app report, no credit given): battery, DPI and stages,
        // polling, static color and brightness all passed with 0x1f, and every id answers.
        // LOGO and BACKLIGHT answer brightness (SCROLL and ZERO return 0x03), so the slider
        // writes both. 30000 is the vendor spec.
        .init(pid: 0x00A7, name: "Razer Naga V2 Pro (Wired)", unverified: [], hasBattery: true, hasLighting: true, maxDPI: 30000, transactionId: 0x1f, matrixTransactionId: 0x1f, extraBrightnessLeds: [Razer.backlightLed], connection: .wired, silhouette: .cobra, dischargeCurveModelKey: nil),
        // Taipan (in-app report, no credit given): an older wired-only mouse. DPI and polling
        // passed with 0x1f, and every id answers. The battery read returns 0x03. Every LED group
        // refuses the extended-matrix commands, so its light likely takes the older single-LED
        // ones; no lighting here until someone tries them, and lighting stays unverified so a
        // report can say. The DPI stages read fails (0x03).
        // 8200 is its sensor's ceiling and the DPI it reported. The owner found only the two
        // left side buttons detected for remapping, of six extra buttons.
        .init(pid: 0x0034, name: "Razer Taipan", unverified: [.lighting], hasBattery: false, hasLighting: false, maxDPI: 8200, transactionId: 0x1f, matrixTransactionId: 0x1f, connection: .wired, silhouette: .cobra, dischargeCurveModelKey: nil, notOnMouse: [.battery]),
        // Basilisk V3 Pro 35K on the cable (two in-app reports, no credit given): battery, DPI
        // and stages, and polling passed with 0x1f. LOGO and SCROLL answer brightness and every
        // lighting write is acknowledged. In the first report the owner saw neither the dim
        // nor the red; in the second, on firmware v2.50, lighting passed, while the same
        // mouse's dongle failed it minutes earlier. One each way, as on the Basilisk Ultimate,
        // so the lighting controls stay hidden until a third report settles it. Both zones are
        // recorded for the slider for when they are. 35000 is the spec. Two more reports on
        // 0.9.0 and firmware v3.0 (2026-11-13) split the same way, one pass and one fail.
        // A 0.10.0 report (firmware v3.0, 2026-11-22), the first with red sent to each zone:
        // the red showed, the dim didn't. The dim only reaches LOGO and SCROLL, the groups the
        // sweep asks; the underglow (0x0A) took the red but may have stayed lit. Still hidden.
        // Four more 0.10.0 reports (firmware v3.0, 2026-11-24 to 11-25, likely one owner) split
        // two and two. The red showed every time; each fail was the dim. That fits the
        // underglow staying lit, which the next release's test dims too, so a report on it
        // settles this. A 0.11.0 report (firmware v3.0, 2026-11-29), the first to dim the
        // underglow too, passed: the lights dimmed and turned red. Three passes to two, and
        // the fails all came before the underglow was dimmed, so lighting is on.
        .init(pid: 0x00CC, name: "Razer Basilisk V3 Pro 35K (Wired)", unverified: [], hasBattery: true, hasLighting: true, maxDPI: 35000, transactionId: 0x1f, matrixTransactionId: 0x1f, extraBrightnessLeds: [Razer.scrollLed], connection: .wired, silhouette: .cobra, dischargeCurveModelKey: nil),
        // Its dongle (in-app report on firmware v2.50, no credit given): battery, DPI and
        // stages, and polling passed. Lighting failed, as on the cable's first report. A
        // second report (0.9.0, 2026-11-13) passed lighting, so it stood one each way.
        // A third (0.10.0, firmware v2.52, 2026-11-23), with red sent to each zone, passed:
        // the lights dimmed and turned red, and LOGO and SCROLL answered brightness, so
        // SCROLL is recorded now. Two passes to one, and the fail came before 0.10.0's
        // per-zone writes.
        .init(pid: 0x00CD, name: "Razer Basilisk V3 Pro 35K (Wireless)", unverified: [], hasBattery: true, hasLighting: true, maxDPI: 35000, transactionId: 0x1f, matrixTransactionId: 0x1f, extraBrightnessLeds: [Razer.scrollLed], connection: .wirelessDongle, silhouette: .cobra, dischargeCurveModelKey: nil),
        // Basilisk V3 Pro 35K Phantom Green Edition (in-app report on 0.10.0, firmware v2.53,
        // no credit given): battery, DPI and stages, and polling passed with 0x1f. Lighting
        // was skipped. The owner picked "dongle", but OpenRazer (PR 2583) lists 0x00D6 as the
        // cable and 0x00D7 as the dongle. Both were attached and the battery read said
        // charging, so this row follows OpenRazer.
        // Two 0.12.1 reports two minutes apart (firmware v2.51, 2026-12-07, likely one owner, on
        // the cable, slot 1): the first passed lighting, the second saw the dim but not the
        // red, though every zone acked it. A third (0.14.0, firmware v2.53, 2026-12-24) passed:
        // LOGO, SCROLL and the underglow dimmed, turned red and came back. Two passes to one,
        // as on the plain 35K's dongle, so lighting is on. LOGO was at 0 and SCROLL at 255, so
        // each keeps its own brightness and the slider writes both.
        .init(pid: 0x00D6, name: "Razer Basilisk V3 Pro 35K Phantom Green Edition (Wired)", unverified: [], hasBattery: true, hasLighting: true, maxDPI: 35000, transactionId: 0x1f, matrixTransactionId: 0x1f, extraBrightnessLeds: [Razer.scrollLed], connection: .wired, silhouette: .cobra, dischargeCurveModelKey: nil),
        // Its dongle (in-app report on 0.12.1, firmware v2.51, 2026-12-07, no credit given):
        // battery, DPI and stages, and polling passed with 0x1f. Neither the dim nor the red
        // showed, but with no row the test dimmed only LOGO and SCROLL and sent the red only to
        // ZERO_LED. The zone read answers on 0x0A too, so it gets the cable's zones, and
        // lighting waits for a report that uses them.
        .init(pid: 0x00D7, name: "Razer Basilisk V3 Pro 35K Phantom Green Edition (Wireless)", unverified: [.lighting], hasBattery: true, hasLighting: false, maxDPI: 35000, transactionId: 0x1f, matrixTransactionId: 0x1f, connection: .wirelessDongle, silhouette: .cobra, dischargeCurveModelKey: nil),
        // Basilisk V3 Pro over its dongle (in-app report on firmware v1.1, no credit given):
        // battery, DPI and stages, polling and lighting all passed with 0x1f. LOGO and SCROLL
        // answer brightness, and both dimmed and came back. 30000 is the vendor spec.
        .init(pid: 0x00AB, name: "Razer Basilisk V3 Pro (Wireless)", unverified: [], hasBattery: true, hasLighting: true, maxDPI: 30000, transactionId: 0x1f, matrixTransactionId: 0x1f, extraBrightnessLeds: [Razer.scrollLed], connection: .wirelessDongle, silhouette: .cobra, dischargeCurveModelKey: nil),
        // Its cable (in-app report on firmware v1.1, no credit given): battery (charging), DPI
        // and stages, polling and lighting all passed with 0x1f, as over the dongle. LOGO and
        // SCROLL dimmed and came back. It took a 45000 write; 30000 stays as the vendor spec.
        .init(pid: 0x00AA, name: "Razer Basilisk V3 Pro (Wired)", unverified: [], hasBattery: true, hasLighting: true, maxDPI: 30000, transactionId: 0x1f, matrixTransactionId: 0x1f, extraBrightnessLeds: [Razer.scrollLed], connection: .wired, silhouette: .cobra, dischargeCurveModelKey: nil),
        // DeathAdder V3 on the cable (two in-app reports on firmware v1.1, no credit given): DPI
        // and stages passed. No battery and no lighting. Like the Basilisk V4 models
        // it refuses the classic polling command (0x05) and answers polling_rate2 (`00 08`,
        // 1000 Hz), which it now gets. 30000 is the vendor spec.
        // 8000 Hz is the vendor spec. The first reads answered 1000 Hz.
        // A third report (0.10.0, 2026-11-22) passed polling_rate2: 1000 Hz to 500 Hz and back.
        // A fourth (0.13.0, firmware v1.2, 2026-12-18) started at 8000 Hz (`00 01`). It was
        // sent 500 Hz and read back 4000 Hz (`00 02`). Writing 8000 Hz back read back 8000 Hz.
        // One report can't tell whether the mouse refused 500 Hz from 8000 or answered too
        // soon. Polling stays verified on the earlier passes.
        .init(pid: 0x00B2, name: "Razer DeathAdder V3", unverified: [], hasBattery: false, hasLighting: false, maxDPI: 30000, transactionId: 0x1f, matrixTransactionId: 0x1f, connection: .wired, silhouette: .cobra, dischargeCurveModelKey: nil, usesPollingRate2: true, maxPollingRate: 8000, notOnMouse: [.battery, .lighting]),
        // DeathAdder V2 X HyperSpeed over its dongle (in-app report on firmware v1.2, no credit
        // given): battery, DPI and stages, and polling passed. It runs on an AA cell,
        // so there's no cable and no charging read. No lighting. 14000 is the vendor spec.
        .init(pid: 0x009C, name: "Razer DeathAdder V2 X HyperSpeed", unverified: [], hasBattery: true, hasLighting: false, maxDPI: 14000, transactionId: 0x1f, matrixTransactionId: 0x1f, connection: .wirelessDongle, silhouette: .cobra, dischargeCurveModelKey: nil, hasCableLink: false, canCharge: false, notOnMouse: [.lighting]),
        // Pro Click Mini over its dongle (in-app report on firmware v1.0, no credit given):
        // battery, DPI and stages, and polling passed with 0x1f. It runs on AA cells: the
        // charging read answers 0x05, and there's no cable. No lighting. 12000 is the vendor
        // spec.
        .init(pid: 0x009A, name: "Razer Pro Click Mini (Wireless)", unverified: [], hasBattery: true, hasLighting: false, maxDPI: 12000, transactionId: 0x1f, matrixTransactionId: 0x1f, connection: .wirelessDongle, silhouette: .cobra, dischargeCurveModelKey: nil, hasCableLink: false, canCharge: false, notOnMouse: [.lighting]),
        // DeathAdder V4 Pro on the cable (in-app report on firmware v1.20, no credit given):
        // battery (charging), DPI and stages, and polling passed with 0x1f, and every id
        // answers. No lighting: every group answers 0x05. The polling_rate2 read answered
        // `00 04`, 2000 Hz, while the classic one read 1000 Hz and set 500 Hz and back. OpenRazer
        // drives this mouse with polling_rate2, which reaches 8000 Hz, but no report has
        // written it, so the row keeps the classic command that passed for now, and the device
        // test tries the newer one on both links (`testsPollingRate2`; an owner asked for 8000
        // Hz on 2026-12-18). 45000 is as high as the app writes; it took a 45000 write.
        .init(pid: 0x00BE, name: "Razer DeathAdder V4 Pro (Wired)", unverified: [], hasBattery: true, hasLighting: false, maxDPI: 45000, transactionId: 0x1f, matrixTransactionId: 0x1f, connection: .wired, silhouette: .cobra, dischargeCurveModelKey: nil, testsPollingRate2: true, notOnMouse: [.lighting]),
        // Its dongle (in-app report on 0.9.0, firmware v1.20, no credit given): battery, DPI
        // and stages, and the classic polling command passed with 0x1f (0x08 answers too; 0x3f,
        // 0xFF and 0x80 don't). The polling_rate2 read answered `00 08`, 1000 Hz. It has no
        // lighting: every LED reads brightness 0 and an empty effect, and nothing lit up.
        .init(pid: 0x00BF, name: "Razer DeathAdder V4 Pro (Wireless)", unverified: [], hasBattery: true, hasLighting: false, maxDPI: 45000, transactionId: 0x1f, matrixTransactionId: 0x1f, connection: .wirelessDongle, silhouette: .cobra, dischargeCurveModelKey: nil, testsPollingRate2: true, notOnMouse: [.lighting]),
        // Viper V3 Pro over its dongle (in-app report on firmware v1.12, no credit given):
        // battery, DPI and stages, and polling passed. No lighting. 35000 is the
        // vendor spec. Its cable has no row yet.
        .init(pid: 0x00C1, name: "Razer Viper V3 Pro (Wireless)", unverified: [], hasBattery: true, hasLighting: false, maxDPI: 35000, transactionId: 0x1f, matrixTransactionId: 0x1f, connection: .wirelessDongle, silhouette: .cobra, dischargeCurveModelKey: nil, notOnMouse: [.lighting]),
        // DeathAdder Elite (in-app report on firmware v1.6, no credit given): DPI and polling
        // passed. No battery. Lighting was skipped, so it stays hidden until a test
        // runs it. 16000 is the vendor spec. A second report (0.10.0, 2026-11-22) passed
        // lighting with 0x1f: LOGO and SCROLL answer brightness, both dimmed and came back,
        // and the red showed. Synapse was running on that Mac and didn't get in the way.
        .init(pid: 0x005C, name: "Razer DeathAdder Elite", unverified: [], hasBattery: false, hasLighting: true, maxDPI: 16000, transactionId: 0x1f, matrixTransactionId: 0x1f, extraBrightnessLeds: [Razer.scrollLed], connection: .wired, silhouette: .cobra, dischargeCurveModelKey: nil, notOnMouse: [.battery]),
        // DeathAdder V2 (two in-app reports on firmware v1.4, no credit given): DPI and stages,
        // and polling passed with 0x1f. No battery. The first report skipped lighting. In the
        // second, LOGO and SCROLL answered brightness, both dimmed and came back, and a static
        // color landed, so the slider writes both. 20000 is the vendor spec.
        .init(pid: 0x0084, name: "Razer DeathAdder V2", unverified: [], hasBattery: false, hasLighting: true, maxDPI: 20000, transactionId: 0x1f, matrixTransactionId: 0x1f, extraBrightnessLeds: [Razer.scrollLed], connection: .wired, silhouette: .cobra, dischargeCurveModelKey: nil, notOnMouse: [.battery]),
        // Naga X (in-app report on firmware v1.0, no credit given): DPI and stages, and polling
        // passed with 0x1f. No battery (0x05). Its control interface is the fourth one. Only
        // SCROLL answers brightness, and it reads back what was written, but the owner saw
        // neither the dim nor the red, so lighting stays hidden until a test shows it working.
        // The zone effect read answers on 0x00, 0x01 and 0x11, which a working report should
        // pick the zones from. A second report (0.9.0, 2026-11-12) saw the red, but left the
        // dim unanswered, so lighting still waits. Its side grid types 1 to 0, minus and
        // equals, and it has no button table: the read fails. 18000 is the vendor spec.
        // A third report (0.10.0, 2026-11-21) went the same way: red shown, dim not.
        // A fourth (0.10.0, 2026-11-23) went the other way: SCROLL dimmed, but the red, sent to
        // ZERO_LED alone, didn't show. Its zones are recorded below, so the next test sends the
        // red to each and dims the side grid too.
        // That test (0.13.0, 2026-12-15, no Razer software running, no credit given) passed in full:
        // SCROLL and LEFT_SIDE both dimmed and came back, and the red, sent to each zone, showed.
        // So lighting is on, and the slider writes both.
        .init(pid: 0x0096, name: "Razer Naga X", unverified: [], hasBattery: false, hasLighting: true, maxDPI: 18000, transactionId: 0x1f, matrixTransactionId: 0x1f, brightnessLed: Razer.scrollLed, extraBrightnessLeds: [Razer.leftSideLed], connection: .wired, silhouette: .cobra, dischargeCurveModelKey: nil, notOnMouse: [.battery]),
        // Mamba 2015 Wireless on its charging dock (in-app report on 0.10.0, firmware v1.0,
        // 2026-11-27, no credit given; the device calls itself "Razer Mamba Dock"): battery
        // (charging read included), DPI and polling passed with 0x1f, and every id answers.
        // The stage table read fails (0x03), so the popover shows no stages. Lighting failed:
        // every group acks brightness but reads back 0, and neither the dim nor the red showed.
        // Like the Mamba Tournament Edition, OpenRazer drives it with the older standard-matrix
        // commands, so lighting stays hidden. 16000 is the vendor spec.
        .init(pid: 0x0045, name: "Razer Mamba 2015 (Wireless)", unverified: [.lighting], hasBattery: true, hasLighting: false, maxDPI: 16000, transactionId: 0x1f, matrixTransactionId: 0x1f, connection: .wirelessDongle, silhouette: .cobra, dischargeCurveModelKey: nil),
        // The same mouse on its cable (in-app report on 0.15.0, firmware v1.0, 2026-12-25, credit
        // RobonatZeus; the device calls itself "Razer Mamba", model RC30-013601). As on the dock,
        // battery (charging), DPI and polling passed with 0x1f, every id answers, and the stage table
        // read fails (0x03). Lighting failed the same way too: brightness is acked but reads back 0,
        // and neither the dim nor the red showed. So it stays hidden.
        .init(pid: 0x0044, name: "Razer Mamba 2015 (Wired)", unverified: [.lighting], hasBattery: true, hasLighting: false, maxDPI: 16000, transactionId: 0x1f, matrixTransactionId: 0x1f, connection: .wired, silhouette: .cobra, dischargeCurveModelKey: nil),
        // Mamba Tournament Edition (in-app report on firmware v1.3, no credit given): DPI and
        // polling passed with 0x1f. It's wired only: the battery read answers with zeros. Every
        // LED group answers brightness with 0 and ignores writes, as on the Naga Hex V2:
        // OpenRazer drives it with the older standard-matrix commands, which nothing here
        // builds, so lighting stays hidden. The stage table read returns 0x03, so the popover
        // shows no stages. 16000 is the vendor spec.
        .init(pid: 0x0046, name: "Razer Mamba Tournament Edition", unverified: [.lighting], hasBattery: false, hasLighting: false, maxDPI: 16000, transactionId: 0x1f, matrixTransactionId: 0x1f, connection: .wired, silhouette: .cobra, dischargeCurveModelKey: nil, notOnMouse: [.battery]),
        // Mamba Elite (in-app report on firmware v1.1, no credit given): DPI and stages, and
        // polling passed with 0x1f. No battery. LOGO and SCROLL answer brightness, but the
        // lighting step was skipped, so lighting waits. 16000 is the vendor spec.
        // Two 0.10.0 reports (firmware v1.0, 2026-11-23, one credited to mikey-vivedia) saw the
        // red but not the dim: once "not sure", once "no". The zone effect read answers on
        // 0x10 and 0x11 too, the side strips the dim doesn't reach, so its zones are recorded
        // below and the next test dims them. Its side buttons are set on the mouse to type
        // Alt+Left and Alt+Right, so the button step saw keys, not buttons 4 and 5.
        // 2026-11-27/28, firmware v1.1: one more red-but-no-dim (its logo was already off,
        // so only the scroll wheel went dark) and the first full pass, logo and scroll both
        // dimming and turning red. Three dim misses to one pass, all on 0.10.0, which dims
        // neither side strip: lighting stays hidden until a report from the release that does.
        // 2026-12-04, 0.11.0 (firmware v1.1, no credit given): the first test that dims the side
        // strips too passed in full. LOGO, SCROLL and both sides dimmed and turned red, and
        // everything came back, so lighting is on.
        .init(pid: 0x006C, name: "Razer Mamba Elite", unverified: [], hasBattery: false, hasLighting: true, maxDPI: 16000, transactionId: 0x1f, matrixTransactionId: 0x1f, connection: .wired, silhouette: .cobra, dischargeCurveModelKey: nil, notOnMouse: [.battery]),
        // Mamba Wireless on its cable (one 0.11.0 report on firmware v1.12, 2026-11-28, no
        // credit given): battery, DPI and stages, and polling passed with 0x1f. LOGO and SCROLL
        // answer brightness and every write was acked, but neither the dim nor the red showed.
        // Its onboard slot 2 was active, as on the Naga Trinity whose writes all went to
        // slot 1, so its device test now uses the active slot too. Lighting waits on that.
        // Not proven, though: its DPI read naming slot 1 returned 3000, the DPI the button
        // step saw live on slot 2, so for DPI that byte reached the profile in use. If the
        // lighting misses again on slot 2, the slot isn't the cause. 16000 is the vendor spec.
        // 2026-12-09, 0.12.1 (firmware v1.4, slot 1 active, no credit given): lighting passed,
        // the dim and the red on LOGO and SCROLL. Its receiver passed the same day. So lighting
        // was offered again, unverified until a test on slot 2 passed.
        // 2026-12-15, 0.13.0 (firmware v1.4, slot 2 active, no credit given): it passed, on the
        // cable and twice over the receiver, within an hour, so likely one owner. The dim and the red showed with writes naming slot
        // 2, where the first report's, naming slot 1, didn't. So the app's lighting names the
        // slot in use too (`lightsInActiveSlot`). DPI keeps VARSTORE, per the read above.
        .init(pid: 0x0073, name: "Razer Mamba Wireless (Wired)", unverified: [], hasBattery: true, hasLighting: true, maxDPI: 16000, transactionId: 0x1f, matrixTransactionId: 0x1f, extraBrightnessLeds: [Razer.scrollLed], connection: .wired, silhouette: .cobra, dischargeCurveModelKey: nil),
        // Its receiver (0x0072), first from OpenRazer's ids alone. 0x3f is OpenRazer's id for
        // both its links. 2026-12-09, 0.12.1 (firmware v1.4, slot 1 active, no Razer software,
        // no credit given): battery, DPI and polling passed with 0x3f, and LOGO and SCROLL
        // dimmed and turned red. Two tests on slot 2 passed on 2026-12-15 (see the cable),
        // so lighting is verified and goes to the slot in use.
        .init(pid: 0x0072, name: "Razer Mamba Wireless (Wireless)", unverified: [], hasBattery: true, hasLighting: true, maxDPI: 16000, transactionId: 0x3f, matrixTransactionId: 0x3f, extraBrightnessLeds: [Razer.scrollLed], connection: .wirelessDongle, silhouette: .cobra, dischargeCurveModelKey: nil),
        // Mamba HyperFlux (one 0.10.0 report on firmware v1.0, 2026-11-28, no credit given):
        // the mouse has no battery, it runs on power from its Firefly HyperFlux mat, and the
        // mat is the USB device, so it shows up like a wired mouse. Battery reads answer 0%
        // and charging, which is the mat, not a cell, so battery is "not on this mouse". DPI,
        // polling and lighting passed with 0x1f, LOGO and SCROLL dimming and turning red.
        // 16000 is the vendor spec. Its DPI buttons change the stage on the mouse.
        .init(pid: 0x0068, name: "Razer Mamba HyperFlux", unverified: [], hasBattery: false, hasLighting: true, maxDPI: 16000, transactionId: 0x1f, matrixTransactionId: 0x1f, connection: .wired, silhouette: .cobra, dischargeCurveModelKey: nil, notOnMouse: [.battery]),
        // Basilisk Essential (two 0.10.0 reports on firmware v1.2, no credit given): polling
        // and lighting passed with 0x1f, LOGO and SCROLL dimming and turning red. No battery.
        // Its DPI read answers X with Y always 0. X read back every write, so DPI counts as
        // verified, and `singleAxisDPI` lets the test confirm on X. Its stage table read
        // [800, 4100] while the button step saw the DPI button cycle 6400, 800, 1800 and
        // 3600: the table it answers with isn't the one its button uses, so the popover
        // doesn't offer to edit it. 6400 is the vendor spec.
        .init(pid: 0x0065, name: "Razer Basilisk Essential", unverified: [], hasBattery: false, hasLighting: true, maxDPI: 6400, transactionId: 0x1f, matrixTransactionId: 0x1f, extraBrightnessLeds: [Razer.scrollLed], connection: .wired, silhouette: .cobra, dischargeCurveModelKey: nil, singleAxisDPI: true, buttonIgnoresStageTable: true, notOnMouse: [.battery]),
        // Naga Left Handed Edition (0.10.0 report on firmware v1.0, no credit given): DPI,
        // stages, polling and lighting all passed with 0x1f, LOGO and SCROLL dimming and
        // turning red. No battery, and no polling_rate2. Its twelve side keys type 1 to 0, -
        // and =, like the other Nagas. 20000 is OpenRazer's DPI_MAX.
        .init(pid: 0x008D, name: "Razer Naga Left Handed Edition", unverified: [], hasBattery: false, hasLighting: true, maxDPI: 20000, transactionId: 0x1f, matrixTransactionId: 0x1f, extraBrightnessLeds: [Razer.scrollLed], connection: .wired, silhouette: .cobra, dischargeCurveModelKey: nil, notOnMouse: [.battery]),
        // Lancehead Tournament Edition (#139): wired only. The first row came from OpenRazer
        // alone, with 0x3f and 0xFF for the DPI-stages pair. Then an in-app report (0.9.0,
        // firmware v1.1, no credit given) ran it as an unknown mouse on 0x1f, and DPI, the stages
        // read, polling and lighting all passed there; every id answers identify. LOGO and SCROLL
        // answer brightness, and both dimmed, turned red and came back. No battery (0x05).
        // That unit held a single DPI stage; the second read five. 16000 is the daemon's DPI_MAX. The zone effect read also
        // answers on 0x10 and 0x11, its side strips, which the effect on ZERO_LED may not reach
        // (on the Basilisk Ultimate's cable only the scroll wheel changed), and brightness was
        // tried on LOGO and SCROLL only, so lighting stayed hidden. A second report (0.10.0,
        // firmware v1.2, @fortinmike) passed everything again on 0x1f. The effect went to all
        // five zones (`effectZones`) and every write answered, and the colour put back at the
        // end turned the whole mouse, side strips too. So lighting is on. Brightness is
        // confirmed on LOGO and SCROLL; the side strips get it best effort.
        // OpenRazer drives it with 0x3f, so a unit that stays silent on 0x1f still gets the
        // search for the id it answers.
        .init(pid: 0x0060, name: "Razer Lancehead Tournament Edition", unverified: [], hasBattery: false, hasLighting: true, maxDPI: 16000, transactionId: 0x1f, matrixTransactionId: 0x1f, idMayDiffer: true, extraBrightnessLeds: [Razer.scrollLed], connection: .wired, silhouette: .cobra, dischargeCurveModelKey: nil, notOnMouse: [.battery]),
    ]

    static func info(pid: Int) -> RazerDeviceInfo? { known.first { $0.pid == pid } }
    /// Product ids reachable over Bluetooth, which `HIDDevice.bluetoothControlDevice()`
    /// looks for before anything touches CoreBluetooth.
    /// Bluetooth rows whose firmware may not offer Razer's service (#35's Pro Click V2 Vertical
    /// Edition had only the standard ones). Such a mouse is shown as one to use over its dongle
    /// or cable (`BluetoothServiceMemory`).
    static let razerServiceMayBeMissing: Set<Int> = [0x00C9]

    static var bluetoothPIDs: Set<Int> { Set(known.filter { $0.connection == .bluetooth }.map(\.pid)) }

    /// Whether a Bluetooth device's ids are a model MacRazer can control there. Most carry
    /// Razer's Bluetooth vendor id (0x068E). The Naga Pro keeps the USB one (0x1532), so both
    /// count, always with a product id the registry lists for Bluetooth. Only for a device
    /// known to be on Bluetooth: the vendor id no longer says so.
    static func isBluetoothModel(vendorID: Int?, productID: Int?) -> Bool {
        guard let vendorID, let productID, BLEProtocol.razerVendorIds.contains(vendorID) else { return false }
        return bluetoothPIDs.contains(productID)
    }

    /// Model names that work over Bluetooth, for user-facing text ("Razer Cobra HyperSpeed").
    /// Only fully supported rows: a Bluetooth row with only its battery confirmed isn't one
    /// to send people to Bluetooth for.
    static var bluetoothModelNames: [String] {
        known.filter { $0.connection == .bluetooth && fullySupported($0) }
            .map { $0.name.replacingOccurrences(of: " (Bluetooth)", with: "") }
    }
    static func fullySupported(pid: Int) -> Bool { info(pid: pid).map(fullySupported(_:)) ?? false }
    /// A row's name without the link in brackets: "Razer Naga Pro (Wired)" is "Razer Naga Pro".
    static func modelName(_ name: String) -> String {
        name.replacingOccurrences(of: #" \((Wired|Wireless|Bluetooth)\)$"#, with: "", options: .regularExpression)
    }
    /// Each row's `modelName`, worked out once: the popover asks on every redraw.
    private static let modelNames: [Int: String] = Dictionary(
        known.map { ($0.pid, $0.model ?? modelName($0.name)) }, uniquingKeysWith: { first, _ in first })
    private static func modelName(of row: RazerDeviceInfo) -> String {
        modelNames[row.pid] ?? row.model ?? modelName(row.name)
    }
    static let deathAdderV3Pro = "Razer DeathAdder V3 Pro"
    static let deathAdderV3ProLater = "Razer DeathAdder V3 Pro (later)"
    static let proClickV2Vertical = "Razer Pro Click V2 Vertical Edition"
    /// An unlisted mouse's model from its name, or nil when generations share the name, so it
    /// can't say which one the mouse is.
    private static func unlistedModel(named name: String) -> String? {
        let model = modelName(name)
        return known.contains { $0.model != nil && modelName($0.name) == model } ? nil : model
    }
    /// The model `pid` belongs to, whatever its link. Nil for one the registry can't place, so
    /// two generations that share a name never pass for one mouse.
    static func model(pid: Int) -> String? {
        info(pid: pid).map(modelName(of:))
    }

    /// Whether the registry fully supports the model `pid` is on another link, `connection`:
    /// a row with the same model name on that link. False when `pid` isn't known.
    static func fullySupported(modelOf pid: Int, on connection: RazerConnection) -> Bool {
        guard let name = info(pid: pid).map(modelName(of:)) else { return false }
        return known.contains { $0.connection == connection && fullySupported($0) && modelName(of: $0) == name }
    }
    /// What the row for `pid` still needs a report for, or nil when the model isn't known.
    static func unverified(pid: Int) -> [RazerFeature]? { info(pid: pid).map(unverified(_:)) }

    // MARK: - Ids found at run time

    /// Whether the registry's transaction id for `pid` is a guess: a model not on record, or
    /// one on record with nothing shown working on hardware yet. Only for these does
    /// `HIDDevice.findAnsweringLink` try other ids and interfaces when the mouse is silent.
    /// A verified row's id is known to work, so silence there means asleep or unplugged.
    static func guessesProtocol(pid: Int) -> Bool {
        guard let info = info(pid: pid) else { return true }
        return info.idMayDiffer || verified(pid: pid).isEmpty
    }

    /// Whether a silent `pid` gets `HIDDevice.findAnsweringLink`'s search at all. Every mouse
    /// whose protocol is a guess does, over every id. A verified mouse on a cable does too,
    /// but only on its own id: a cable mouse doesn't sleep, so silence there means the wrong
    /// interface. A Basilisk V3 (2026-12-10, firmware 1.02) timed out on its first interface
    /// and answered on its fourth, and without this it never left the first. A verified
    /// wireless mouse is left out: silence there means asleep, and a search each time it
    /// dozed off would cost reads with nobody looking.
    static func searchesInterfaces(pid: Int) -> Bool {
        guessesProtocol(pid: pid) || connection(pid: pid) == .wired
    }

    /// An id a mouse answered to, and the registry id (or the 0x1f default) it stands in for.
    struct LearnedId: Equatable, Sendable {
        /// The id that went unheard. Only commands that would go out on it change.
        let replacing: UInt8
        let id: UInt8
    }

    /// Per interface (by registry ID, new on every replug), the id a mouse answered to
    /// after its registry id didn't. Per interface, not per pid, so two mice of one model
    /// each keep their own, and a replug starts from the row again. In memory only: probing
    /// again on the next launch is cheap, and a stale id saved to disk could outlive a fix
    /// to the row. Locked: HID traffic reads it off the main thread.
    private static let learned = OSAllocatedUnfairLock<[UInt64: LearnedId]>(initialState: [:])

    /// From now on, every command over `link` that would go out on `replacing` goes out on
    /// `id` instead. The row's other ids (a per-command override, the matrix id) stay as
    /// they are: only the id shown unheard is replaced.
    static func learnTransactionId(_ id: UInt8, replacing: UInt8, link: UInt64) {
        learned.withLock { $0[link] = LearnedId(replacing: replacing, id: id) }
    }
    static func learnedTransactionId(link: UInt64) -> LearnedId? { learned.withLock { $0[link] } }
    /// Drops what was learned on interfaces not in `attached`, the ones unplugged since.
    static func forgetLearnedTransactionIds(keeping attached: Set<UInt64>) {
        learned.withLock { $0 = $0.filter { attached.contains($0.key) } }
    }
    /// For tests.
    static func forgetLearnedTransactionIds() { learned.withLock { $0 = [:] } }

    // MARK: - Lighting of the mouse on a dock

    /// Receivers whose lighting is the lighting of the mouse on them. The dock doesn't say
    /// which mouse that is, so its row can't know. The Mouse Dock Pro's row came from a Naga
    /// V3 Pro report. A later one with a Basilisk V4 HyperSpeed on it, which has no lights,
    /// refused every brightness read. So the app asks the mouse (`DeviceProbe.dockedLighting`)
    /// and what it answers decides `hasLighting` and the brightness zones.
    static let lightingFollowsDockedMouse: Set<Int> = [0x00A4]

    /// Per pid, the groups the docked mouse answered on. Empty: it has no lights. Missing: not
    /// asked yet, or nothing heard, so the row's values stand. Per pid, since one dock at a
    /// time is what anyone has. In memory only: the mouse on the dock can change.
    private static let dockedLighting = OSAllocatedUnfairLock<[Int: [UInt8]]>(initialState: [:])

    /// Records what the mouse on dock `pid` answered. nil forgets it. Ignored on other pids.
    static func learnDockedLighting(_ found: DeviceProbe.DockedLighting, pid: Int) {
        guard lightingFollowsDockedMouse.contains(pid) else { return }
        dockedLighting.withLock {
            switch found {
            case .lit(let leds): $0[pid] = leds
            case .unlit: $0[pid] = []
            case .unknown: $0[pid] = nil
            }
        }
    }
    /// The groups the mouse on dock `pid` answered on, nil when not known.
    static func dockedLightingLeds(pid: Int?) -> [UInt8]? {
        guard let pid, lightingFollowsDockedMouse.contains(pid) else { return nil }
        return dockedLighting.withLock { $0[pid] }
    }
    /// For tests.
    static func forgetDockedLighting() { dockedLighting.withLock { $0 = [:] } }

    /// Polls between re-asks of an unlit mouse on a dock: about two minutes while it answers.
    static let dockUnlitReprobePolls = 8

    /// Whether a poll should ask the mouse on a dock for its lights again. Always while
    /// nothing is known. A lit mouse when the brightness read failed, since an unlit one may
    /// be there now. An unlit mouse when the read answered, and every
    /// `dockUnlitReprobePolls` polls besides: the read asks one group, and a lit mouse put on
    /// the dock may light only others.
    static func shouldReprobeDock(known: [UInt8]?, brightnessAnswered: Bool, pollsSinceProbe: Int) -> Bool {
        guard let known else { return true }
        if !known.isEmpty { return !brightnessAnswered }
        return brightnessAnswered || pollsSinceProbe >= dockUnlitReprobePolls
    }

    // MARK: - The online support list

    /// Posted on the main thread when the online support list changes what a row still needs.
    static let supportChanged = Notification.Name("RazerDevices.supportChanged")
    /// Per pid, the features the online support list still has as unverified. Only rows it
    /// covers and that passed `SupportList`'s checks are here. It can only narrow a row,
    /// never add to it, and nothing that talks to the mouse reads it: transaction ids, LEDs,
    /// DPI and the rest always come from the row as built. Locked, since the HID side asks
    /// for rows off the main thread.
    private static let narrowed = OSAllocatedUnfairLock<[Int: Set<RazerFeature>]>(initialState: [:])

    /// Replaces what the online support list says. Call on the main thread; observers of
    /// `supportChanged` update there.
    static func applySupportList(_ remaining: [Int: Set<RazerFeature>]) {
        let changed = narrowed.withLock { current in
            defer { current = remaining }
            return current != remaining
        }
        if changed { NotificationCenter.default.post(name: supportChanged, object: nil) }
    }

    /// What `row` still needs: its own list, less what the online list has confirmed since,
    /// in the row's test order.
    private static func unverified(_ row: RazerDeviceInfo) -> [RazerFeature] {
        guard let remaining = narrowed.withLock({ $0[row.pid] }) else { return row.unverified }
        return row.unverified.filter(remaining.contains)
    }
    private static func fullySupported(_ row: RazerDeviceInfo) -> Bool { unverified(row).isEmpty }
    /// What has been shown working on `pid`'s link: the features the row has, less those still
    /// unverified. Lighting counts when it is unverified, even with the controls hidden, since
    /// the mouse has it and the test is what would turn it on.
    static func verified(pid: Int) -> [RazerFeature] {
        guard let info = info(pid: pid) else { return [] }
        return verified(info, missing: unverified(info))
    }
    private static func verified(_ info: RazerDeviceInfo, missing: [RazerFeature]) -> [RazerFeature] {
        RazerFeature.allCases.filter { feature in
            switch feature {
            case .battery where !info.hasBattery, .lighting where !info.hasLighting: return false
            // Bluetooth has no polling command, so it never counts as working there.
            case .polling where info.connection == .bluetooth: return false
            default: return !missing.contains(feature)
            }
        }
    }

    /// How far the registry supports one link of a mouse.
    enum LinkSupport: Equatable {
        /// Every control is verified on this link.
        case full
        /// Some controls are verified and some aren't, so a test can ask for just those.
        case partly(works: [RazerFeature], missing: [RazerFeature])
        /// Not on record, or on record with nothing shown working yet.
        case unknown
    }

    static func support(pid: Int) -> LinkSupport {
        guard let info = info(pid: pid) else { return .unknown }
        return support(info, missing: unverified(info))
    }
    private static func support(_ info: RazerDeviceInfo, missing: [RazerFeature]) -> LinkSupport {
        if missing.isEmpty { return .full }
        let works = verified(info, missing: missing)
        return works.isEmpty ? .unknown : .partly(works: works, missing: missing)
    }

    /// What a report would do for one link of a mouse, worked out once from one read of the
    /// support list: the support prompt, its popover card and the device test all go by it.
    struct LinkAsk: Equatable {
        let support: LinkSupport
        /// Still unverified on this link, and a test on it can confirm it (`askable`).
        let here: [RazerFeature]
        /// Still unverified on this link, but only another link's test can confirm it: over
        /// Bluetooth, the polling rate.
        let elsewhere: [RazerFeature]
        /// The model's other links still worth a report.
        let links: [LinkToTest]
        /// Not on record: everything is worth a test.
        let unknownModel: Bool
        /// A test here can teach nothing new: fully supported, or all it lacks needs another link.
        var nothingToRunHere: Bool { !unknownModel && here.isEmpty }
        /// Whether a report would still help, here or on another link. What the prompt asks about.
        var needsReport: Bool { unknownModel || !here.isEmpty || !links.isEmpty }
    }

    static func ask(pid: Int) -> LinkAsk {
        guard let info = info(pid: pid) else {
            return LinkAsk(support: .unknown, here: [], elsewhere: [], links: [], unknownModel: true)
        }
        let missing = unverified(info)
        let here = askable(missing, on: info.connection)
        return LinkAsk(support: support(info, missing: missing), here: here,
                       elsewhere: missing.filter { !here.contains($0) },
                       links: linksToTest(besides: pid), unknownModel: false)
    }

    /// Whether a report would still teach us something about this mouse: on this link, or on
    /// another way the same model connects. What the support prompt asks about.
    static func needsReport(pid: Int) -> Bool { ask(pid: pid).needsReport }

    /// What a report from `link` could confirm out of `missing`. The Bluetooth test reads the
    /// battery and, with its checks (`DeviceTestSteps.bluetoothChecks`), sets DPI and lighting
    /// the way the app does there. It has no polling rate to set.
    static func askable(_ missing: [RazerFeature], on link: RazerConnection) -> [RazerFeature] {
        link == .bluetooth ? missing.filter { $0 != .polling } : missing
    }

    /// Whether the app may change `pid`'s DPI. Over USB an unverified DPI is still offered, as
    /// the README says. Over Bluetooth it isn't: until a Bluetooth test's DPI check shows it
    /// working, a model whose DPI nobody has set there only shows its stages.
    static func writesDPI(pid: Int) -> Bool {
        guard let info = info(pid: pid), info.connection == .bluetooth else { return true }
        return !unverified(info).contains(.dpi)
    }

    /// The other rows of a model whose only ask was a test on `connection`: fully supported
    /// themselves, with `connection` among their links to test. A report from that link
    /// answers them. `name` is the tested mouse's own name, for a product id not on record.
    static func rowsAnswered(byReportFrom pid: Int, name: String, on connection: RazerConnection) -> [Int] {
        guard let model = model(pid: pid) ?? unlistedModel(named: name)
        else { return [] }
        return known.filter {
            $0.pid != pid && modelName(of: $0) == model && fullySupported($0)
                && linksToTest(besides: $0.pid).contains { $0.connection == connection }
        }.map(\.pid)
    }

    /// Another way the same model connects that is still worth a report.
    struct LinkToTest: Equatable {
        let connection: RazerConnection
        /// What that link's row still needs, or nil when the registry has no row for it.
        let missing: [RazerFeature]?
    }

    /// The other links of `pid`'s model worth testing. A link with a row is worth it when the
    /// row isn't fully supported. Bluetooth is only ever suggested from a row: nothing else
    /// says the mouse has it. A cable or dongle without a row is suggested for a mouse with a
    /// battery on the other USB link, since a wired-only mouse has no dongle, unless the row
    /// says it has no cable mode. Otherwise whether it has a cable is unknown, so the wording
    /// has to allow for "it doesn't".
    static func linksToTest(besides pid: Int) -> [LinkToTest] {
        guard let info = info(pid: pid) else { return [] }
        let model = modelName(of: info)
        let siblings = known.filter { $0.pid != pid && modelName(of: $0) == model }
        var links: [LinkToTest] = []
        for link in [RazerConnection.wired, .wirelessDongle, .bluetooth] where link != info.connection {
            if let row = siblings.first(where: { $0.connection == link }) {
                let missing = askable(unverified(row), on: link)
                if !missing.isEmpty { links.append(.init(connection: link, missing: missing)) }
            } else if link != .bluetooth, info.connection != .bluetooth, info.hasBattery,
                      link != .wired || info.hasCableLink {
                links.append(.init(connection: link, missing: nil))
            }
        }
        return links
    }

    /// Defaults assume a full-featured mouse for unknown models (so we still attempt controls).
    static func hasBattery(pid: Int) -> Bool { info(pid: pid)?.hasBattery ?? true }
    /// On a dock, what the mouse on it answered, once known (`dockedLightingLeds`).
    static func hasLighting(pid: Int) -> Bool {
        if let docked = dockedLightingLeds(pid: pid) { return !docked.isEmpty }
        return info(pid: pid)?.hasLighting ?? true
    }
    /// False for an AA-cell mouse, which has nothing to charge.
    static func canCharge(pid: Int) -> Bool { info(pid: pid)?.canCharge ?? true }
    static func maxDPI(pid: Int) -> Int { info(pid: pid)?.maxDPI ?? 26000 }
    static func supportsDpiButtonBinding(pid: Int) -> Bool { info(pid: pid)?.supportsDpiButtonBinding ?? false }
    static func onboardButton(pid: Int) -> OnboardButton { info(pid: pid)?.onboardButton ?? .dpiCycle }
    /// Nil for an unknown mouse: driver mode is written only where it was seen working.
    static func dpiButtonPrivateKeys(pid: Int) -> DpiButtonPrivateKeys? { info(pid: pid)?.dpiButtonPrivateKeys }
    /// Links driver mode is never engaged on, but normal mode is written back to when a read
    /// finds the mouse still in driver mode: the cable's, carried over when it is unplugged and
    /// the mouse goes on over its dongle, or an earlier run's (`DpiDriverModeBook`, `canEngage`).
    /// The Cobra HyperSpeed's dongle: nobody has tried driver mode there, but normal mode is
    /// the mouse's own state, so writing it back is the harmless direction. On a real Cobra
    /// (2026-12-17) the dongle answered the read, and a mouse unplugged from its cable in
    /// driver mode already read normal mode on the dongle half a second later: the firmware
    /// drops it itself. This is the safety net for when it doesn't, or after a crash.
    static let driverModeRestoreOnly: Set<Int> = [0x00DB]
    static func restoresDriverModeOnly(pid: Int) -> Bool { driverModeRestoreOnly.contains(pid) }
    static func hasMultiFunctionTrigger(pid: Int) -> Bool { info(pid: pid)?.hasMultiFunctionTrigger ?? false }
    static func sideKeysTypeNumbers(pid: Int) -> Bool { info(pid: pid)?.sideKeysTypeNumbers ?? false }
    /// Whether the Buttons page explains that the side keypad can't be remapped. Every Naga has
    /// one: a fixed 12 button panel, or a 6, 7 or 12 button plate. Out of the box its buttons
    /// type number keys, which the event tap can't tell from the keyboard. A Naga V3 owner
    /// asked why nothing showed up (2026-12-11), on a model without `sideKeysTypeNumbers`,
    /// which also adds device-test reads and so stays on the one model they were made for.
    static func hasSideKeypad(pid: Int) -> Bool {
        sideKeysTypeNumbers(pid: pid) || (info(pid: pid)?.name.hasPrefix("Razer Naga") ?? false)
    }
    /// Whether MacRazer reads this model's side buttons over Bluetooth: what the note adds on a
    /// link where it doesn't (`RemapView.sideKeypadExplanation`).
    static func remapsSideKeysOverBluetooth(modelOf pid: Int) -> Bool {
        guard let name = model(pid: pid) else { return false }
        return known.contains { $0.connection == .bluetooth && modelName(of: $0) == name && remapsSideKeys(pid: $0.pid) }
    }
    static func supportsSleepTimeout(pid: Int) -> Bool { info(pid: pid)?.supportsSleepTimeout ?? false }
    static func supportsIdleTime(pid: Int) -> Bool { info(pid: pid)?.supportsIdleTime ?? false }
    static func supportsLowBatteryThreshold(pid: Int) -> Bool { info(pid: pid)?.supportsLowBatteryThreshold ?? false }
    static func detectsOnboardSideButtonRemaps(pid: Int) -> Bool { info(pid: pid)?.detectsOnboardSideButtonRemaps ?? false }
    static func resetsOnboardSideButtonsOverUSB(pid: Int) -> Bool { info(pid: pid)?.resetsOnboardSideButtonsOverUSB ?? false }
    static func supportsStageEditing(pid: Int) -> Bool { info(pid: pid)?.supportsStageEditing ?? false }
    /// Editing a stage over the dongle or cable: any USB row whose DPI is verified. The stage
    /// write itself isn't covered by the device test yet, so the controller reads the table
    /// back after every write and reports a mismatch.
    static func supportsUSBStageEditing(pid: Int) -> Bool {
        guard let info = info(pid: pid) else { return false }
        return info.connection != .bluetooth && !info.unverified.contains(.dpi)
            && !info.buttonIgnoresStageTable && !info.usesOneByteDPI
    }
    static func usesOneByteDPI(pid: Int) -> Bool { info(pid: pid)?.usesOneByteDPI ?? false }
    static func singleAxisDPI(pid: Int) -> Bool { info(pid: pid)?.singleAxisDPI ?? false }
    static func ignoresPollingWrites(pid: Int) -> Bool { info(pid: pid)?.ignoresPollingWrites ?? false }
    static func verifiesBrightnessWrite(pid: Int) -> Bool { info(pid: pid)?.verifiesBrightnessWrite ?? false }
    static func usesPollingRate2(pid: Int) -> Bool { info(pid: pid)?.usesPollingRate2 ?? false }
    static func testsPollingRate2(pid: Int) -> Bool { info(pid: pid)?.testsPollingRate2 ?? false }
    static func maxPollingRate(pid: Int) -> Int { info(pid: pid)?.maxPollingRate ?? 1000 }
    /// The polling command a mouse takes: the row's own, else polling_rate2 or the classic one.
    static func pollingCommand(pid: Int?) -> PollingCommand {
        guard let pid, let row = info(pid: pid) else { return .classic }
        return row.pollingCommand ?? (row.usesPollingRate2 ? .rate2 : .classic)
    }
    /// The rate a profile saved at `hz` asks of this mouse: no more than its top rate, and on
    /// the Basilisk V4 HyperSpeed dongle the nearest of its own three (the lower one on a tie),
    /// as no one has set another there yet. A cable profile at 250 Hz gets 125.
    static func profilePollingRate(_ hz: Int, pid: Int?) -> Int {
        let capped = min(hz, pid.map(maxPollingRate(pid:)) ?? 1000)
        guard pollingCommand(pid: pid) == .basiliskV4HyperSpeed else { return capped }
        return RazerCommands.pollingRatesV4HyperSpeed.min { abs($0 - capped) < abs($1 - capped) } ?? capped
    }
    /// The rates the picker offers, lowest first. The classic command's three for most mice,
    /// every polling_rate2 rate up to the row's `maxPollingRate` for the newer ones, and the
    /// Basilisk V4 HyperSpeed dongle's own three.
    static func pollingRates(pid: Int?) -> [Int] {
        if pollingCommand(pid: pid) == .basiliskV4HyperSpeed { return RazerCommands.pollingRatesV4HyperSpeed }
        guard let pid, let row = info(pid: pid), row.usesPollingRate2 else { return RazerCommands.supportedPollingRates }
        return RazerCommands.pollingRate2Codes.map(\.hz).filter { $0 <= row.maxPollingRate }.sorted()
    }
    static func fixedColor(pid: Int) -> Bool { info(pid: pid)?.fixedColor ?? false }
    static func hasBrightness(pid: Int) -> Bool { info(pid: pid)?.hasBrightness ?? true }
    static func effects(pid: Int) -> [LightingEffect] { info(pid: pid)?.effects ?? LightingEffect.allCases }
    /// Empty for a model not on record: the test is how anyone finds out.
    static func notOnMouse(pid: Int) -> Set<RazerFeature> { info(pid: pid)?.notOnMouse ?? [] }
    /// Per-command transaction id: explicit per-command override, else the class split (see
    /// `RazerDeviceInfo.matrixTransactionId`). 0x1f default for unknown models — the
    /// Cobra-family id this app has hardware verified. Then, while the row is still a guess,
    /// an id learned on `link` (`learnTransactionId`) stands in for the one it replaced.
    static func transactionId(pid: Int, commandClass: UInt8, commandId: UInt8, link: UInt64? = nil) -> UInt8 {
        let id = registryTransactionId(pid: pid, commandClass: commandClass, commandId: commandId)
        if let link, let learned = learnedTransactionId(link: link), learned.replacing == id, guessesProtocol(pid: pid) {
            return learned.id
        }
        return id
    }

    private static func registryTransactionId(pid: Int, commandClass: UInt8, commandId: UInt8) -> UInt8 {
        guard let info = info(pid: pid) else { return 0x1f }
        if let override = info.transactionOverrides[UInt16(commandClass) << 8 | UInt16(commandId)] {
            return override
        }
        return commandClass == 0x0F ? info.matrixTransactionId : info.transactionId
    }

    /// nil for unknown models — the UI then shows a neutral "USB" chip, which is true for
    /// both a cable and a dongle.
    static func connection(pid: Int?) -> RazerConnection? {
        pid.flatMap { info(pid: $0)?.connection }
    }
    /// Whether `wired` is the cable of the same model `dongle` is the dongle of: two rows of
    /// one mouse, so with both plugged in the cable is the one to use. It carries everything,
    /// and with the cable in, the dongle has nothing to add.
    static func isCable(_ wired: Int, ofDongle dongle: Int) -> Bool {
        guard let cable = info(pid: wired), let receiver = info(pid: dongle),
              cable.connection == .wired, receiver.connection == .wirelessDongle else { return false }
        return modelName(of: cable) == modelName(of: receiver)
    }
    static func silhouette(pid: Int?) -> RazerMouseSilhouette { pid.flatMap { info(pid: $0)?.silhouette } ?? .cobra }
    static func dischargeCurveModelKey(pid: Int) -> String? { info(pid: pid)?.dischargeCurveModelKey }
    /// LED group for brightness get/set. Unknown models fall back to LOGO_LED, the id the
    /// Cobra family answers on.
    /// On a dock, the first group the mouse on it answered on.
    static func brightnessLed(pid: Int?) -> UInt8 {
        if let first = dockedLightingLeds(pid: pid)?.first { return first }
        return pid.flatMap { info(pid: $0)?.brightnessLed } ?? Razer.logoLed
    }
    /// The LED that answers for `led`'s brightness: `led` itself, except on a model that reads
    /// its `brightnessLed` somewhere else (`RazerDeviceInfo.brightnessReadLed`).
    static func brightnessReadLed(pid: Int?, for led: UInt8) -> UInt8 {
        guard let info = pid.flatMap({ info(pid: $0) }), led == info.brightnessLed else { return led }
        return info.brightnessReadLed ?? led
    }
    /// The write and read LEDs of a model with a `brightnessReadLed`, for the device test, whose
    /// sweep reads each LED it would write. Nil for every other.
    static func brightnessSplitRead(pid: Int?) -> (led: UInt8, readLed: UInt8)? {
        let led = brightnessLed(pid: pid), readLed = brightnessReadLed(pid: pid, for: led)
        return led == readLed ? nil : (led, readLed)
    }
    /// The zones the row confirms for brightness: `brightnessLed`, then `extraBrightnessLeds`.
    /// On a dock, the first answering group alone. The others are best effort
    /// (`brightnessLeds`), since a zone can answer a read and still not be a light.
    static func confirmedBrightnessLeds(pid: Int?) -> [UInt8] {
        if let first = dockedLightingLeds(pid: pid)?.first { return [first] }
        return [brightnessLed(pid: pid)] + (pid.flatMap { info(pid: $0)?.extraBrightnessLeds } ?? [])
    }
    /// Every LED group a brightness write goes to, `brightnessLed` first. The confirmed
    /// zones, then each effect zone (`effectZones`) not already listed, so the slider dims
    /// every zone an effect lights. ZERO_LED is left out: it is the all-zones id for
    /// effects, not a zone of its own. Unlisted mice keep their confirmed zones alone. On a
    /// dock, every other group the mouse on it answered on comes before the effect zones.
    /// None on a model without brightness (`hasBrightness`): its row's zone is only a
    /// placeholder, and its effect zones take colour, not brightness.
    static func brightnessLeds(pid: Int?) -> [UInt8] {
        if let pid, !hasBrightness(pid: pid) { return [] }
        var leds = confirmedBrightnessLeds(pid: pid)
        for led in (dockedLightingLeds(pid: pid) ?? []) + effectLeds(pid: pid) where led != Razer.zeroLed && !leds.contains(led) {
            leds.append(led)
        }
        return leds
    }

    /// Models whose lights have each been seen holding a different brightness, so the popover
    /// offers the Lights page (`LightsPage`). In the page's order. Not worked out from the
    /// confirmed zones: every mouse here with several has only ever been set to one level for
    /// all, and a zone can answer without being a light of its own. Each group must be one of
    /// the row's confirmed zones, and all of them must be listed, or the main slider would set
    /// a light the page doesn't show.
    ///
    /// Cobra HyperSpeed: seen with the logo at 1% and the light underneath at 50%. Both take
    /// writes over the dongle and Bluetooth; the cable takes the dongle's commands.
    static let separateLights: [Int: [(led: UInt8, place: LightPlace)]] = [
        0x00DB: cobraHyperSpeedLights,
        0x00DA: cobraHyperSpeedLights,
        0x00DC: cobraHyperSpeedLights,
    ]
    private static let cobraHyperSpeedLights: [(led: UInt8, place: LightPlace)] = [
        (Razer.logoLed, .logo), (Razer.underglowLed, .underneath),
    ]

    /// The LED groups an effect goes to, one write each, for mice that acknowledge an
    /// effect on ZERO_LED without showing it. Device test reports showed this on the
    /// Viper Ultimate, Basilisk Ultimate, Basilisk, DeathAdder V2 Mini and Basilisk V3 Pro
    /// 35K: status 0x02, brightness dims, but the colour stays. OpenRazer drives these per
    /// zone (`logo_`, `scroll_`, `left_`, `right_matrix_effect_*`), so the zones come from
    /// razermouse_driver.c, and 0x0A on the 35K from its reports' zone reads. ZERO_LED stays
    /// first, so a unit whose firmware does show it keeps working.
    /// USB only: Bluetooth pids keep ZERO_LED.
    static let effectZones: [Int: [UInt8]] = [
        // Viper Ultimate: logo only (OpenRazer has logo_matrix_effect_* and nothing else).
        0x007A: [Razer.zeroLed, Razer.logoLed],
        0x007B: [Razer.zeroLed, Razer.logoLed],
        // Basilisk Ultimate: logo, scroll wheel and both side strips. The dongle's report
        // also answered its zone read on 0x0A, so the dongle gets it too. The cable's
        // report answered on 0x01, 0x04, 0x10 and 0x11 only, and OpenRazer has no 0x0A or
        // backlight zone for this mouse, so the cable leaves it out.
        0x0086: [Razer.zeroLed, Razer.logoLed, Razer.scrollLed, Razer.leftSideLed, Razer.rightSideLed],
        0x0088: [Razer.zeroLed, Razer.logoLed, Razer.scrollLed, Razer.leftSideLed, Razer.rightSideLed, Razer.underglowLed],
        // Basilisk (2018): logo and scroll wheel.
        0x0064: [Razer.zeroLed, Razer.logoLed, Razer.scrollLed],
        // DeathAdder V2 Mini: logo only.
        0x008C: [Razer.zeroLed, Razer.logoLed],
        // Basilisk V3 Pro 35K: logo and scroll wheel per OpenRazer, and 0x0A answers too.
        0x00CC: [Razer.zeroLed, Razer.logoLed, Razer.scrollLed, Razer.underglowLed],
        0x00CD: [Razer.zeroLed, Razer.logoLed, Razer.scrollLed, Razer.underglowLed],
        // Its Phantom Green Edition: the same zones answer, cable and dongle.
        0x00D6: [Razer.zeroLed, Razer.logoLed, Razer.scrollLed, Razer.underglowLed],
        0x00D7: [Razer.zeroLed, Razer.logoLed, Razer.scrollLed, Razer.underglowLed],
        // Lancehead Tournament Edition: logo, scroll wheel and both sides.
        0x0060: [Razer.zeroLed, Razer.logoLed, Razer.scrollLed, Razer.leftSideLed, Razer.rightSideLed],
        // Basilisk V3 35K: as the V3 Pro 35K, from its report's zone read.
        0x00CB: [Razer.zeroLed, Razer.logoLed, Razer.scrollLed, Razer.underglowLed],
        // Basilisk V3: the same zones answer. ZERO_LED shows its colours already; the zones are
        // here so the dim reaches the underglow.
        0x0099: [Razer.zeroLed, Razer.logoLed, Razer.scrollLed, Razer.underglowLed],
        // Mamba Elite: logo, scroll wheel and both side strips, from its reports' zone reads.
        0x006C: [Razer.zeroLed, Razer.logoLed, Razer.scrollLed, Razer.leftSideLed, Razer.rightSideLed],
        // Naga X: scroll wheel and side grid (0x01 and 0x11 answer; 0x00 answers as 0x01).
        0x0096: [Razer.zeroLed, Razer.scrollLed, Razer.leftSideLed],
        // Naga Trinity: logo, scroll wheel and side grid, from its third report's zone reads.
        0x0067: [Razer.zeroLed, Razer.logoLed, Razer.scrollLed, Razer.leftSideLed],
        // Pro Click V2: its zone read on 0x00 answers as 0x0A, so the effects go there too.
        0x00D0: [Razer.zeroLed, Razer.underglowLed],
        0x00D1: [Razer.zeroLed, Razer.underglowLed],
        // Pro Click V2 Vertical: the same two zones answer, cable and dongle.
        0x00C7: [Razer.zeroLed, Razer.underglowLed],
        0x00C8: [Razer.zeroLed, Razer.underglowLed],
        // Mamba Wireless: logo and scroll wheel, as OpenRazer has it. Its cable's zone read
        // also answered on 0x0A, but in a different shape ([1, 10] against [0, 1] and
        // [0, 4]), so that isn't taken as a light.
        0x0072: [Razer.zeroLed, Razer.logoLed, Razer.scrollLed],
        0x0073: [Razer.zeroLed, Razer.logoLed, Razer.scrollLed],
    ]

    /// Models whose device test sends lighting and DPI to the active onboard slot
    /// (`ActiveSlotChannel`), not slot 1. Naga Trinity: its third report had slot 2 of 3
    /// active and saw neither the dim nor the red, though every write was acked and read back.
    /// Mamba Wireless (cable): the same miss, on slot 2, so its receiver is here too.
    /// Basilisk Ultimate (dongle): the same miss, on slot 3. The app's own traffic still uses
    /// slot 1, except lighting on the models in `lightsInActiveSlot` and DPI on those in
    /// `dpiInActiveSlot`. Basilisk V3: see `dpiInActiveSlot`. Basilisk V4 HyperSpeed dongle:
    /// see `lightsInActiveSlot`.
    static let testsInActiveSlot: Set<Int> = [0x0067, 0x0072, 0x0073, 0x0088, 0x0099, 0x00EA]

    /// Models whose lighting the app itself reads and writes on the active onboard slot. Naga
    /// Trinity: both reports with slot 2 active saw no change from writes to slot 1. Mamba
    /// Wireless (both links): with slot 2 active, writes to slot 1 missed (2026-11-28) and
    /// writes to slot 2 passed three times (2026-12-15).
    /// The Basilisk Ultimate (dongle) isn't here either, since its lighting is still hidden.
    /// Basilisk V3: see `dpiInActiveSlot`.
    /// Basilisk V4 HyperSpeed dongle: its settings take the slot as their first argument, as
    /// on the V4 Pro, and k4ton's lighting ran on the slot in use (#55). So does its polling
    /// (`pollingInActiveSlot`).
    static let lightsInActiveSlot: Set<Int> = [0x0067, 0x0072, 0x0073, 0x0099, 0x00EA]

    /// Models whose DPI and DPI stages the app itself reads and writes on the active onboard
    /// slot, as `lightsInActiveSlot` does for lighting. Basilisk V3 (Mat, 2026-12-10, firmware
    /// 1.02, onboard profile 3): DPI and lighting written to slot 1 were acked and read back
    /// from slot 1, but the mouse didn't change. Writing to the slot 05/84 names did. On slot
    /// 1 nothing changes: VARSTORE is slot 1. Every other model keeps VARSTORE until a report
    /// shows the same miss.
    static let dpiInActiveSlot: Set<Int> = [0x0099]

    /// Models whose polling rate the app and the device test read and write on the active
    /// onboard slot. The Basilisk V4 HyperSpeed dongle: the first argument of its 00:0E / 00:8E
    /// pair is the slot, like the V4 Pro's settings commands (k4ton, #55). A write to slot 1
    /// with slot 2 in use would be read back from slot 1 and change nothing. k4ton tried it on
    /// 0.15.0 (2026-12-24): 1000 Hz set on slot 1 and 500 Hz on slot 2 each stayed with their
    /// slot, and the device test passed on slot 2. The 05/84 slot read is the V4 Pro's, which
    /// this dongle answers; a refused read means slot 1.
    static let pollingInActiveSlot: Set<Int> = [0x00EA]

    /// Mice whose colour over Bluetooth goes out with the older command, which paints it without
    /// storing it (`BLEProtocol.staticColourWrite`). It was seen working on both, and both have
    /// one light. The V3 X HyperSpeed reads its stored effect as zeros whatever it shows, so the
    /// newer write may do nothing there. Nobody has tried it on the DeathAdder V2 Pro.
    static let paintsBluetoothColour: Set<Int> = [0x00BA, 0x008E]

    /// Every LED group an effect write goes to. ZERO_LED alone unless `effectZones` lists
    /// the model, which is how every mouse here was driven before.
    static func effectLeds(pid: Int?) -> [UInt8] {
        pid.flatMap { effectZones[$0] } ?? [Razer.zeroLed]
    }
}
