// SPDX-License-Identifier: GPL-2.0-or-later
// Part of MacRazer, a control app for Razer mice on macOS. See LICENSE and NOTICE.md.

import Darwin

/// The clocks the side button pieces compare. A HID value's timestamp
/// (`IOHIDValueGetTimeStamp`) is in `mach_absolute_time` ticks. A CGEvent's is documented as
/// nanoseconds since startup. On Apple silicon one tick is 125/3 ns, so the raw numbers differ
/// about 41.67 times; on Intel the two are the same number. Both stop while the Mac sleeps, so
/// "now" is `CLOCK_UPTIME_RAW`, never the continuous clock.
enum MachTime {
    static let timebase: (numer: UInt32, denom: UInt32) = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return (info.numer, info.denom)
    }()

    /// `ticks` of `mach_absolute_time` in nanoseconds. A full width multiply, so a large tick
    /// count can't overflow on the way: the result is only capped where it really doesn't fit.
    static func nanoseconds(ticks: UInt64, numer: UInt32 = timebase.numer, denom: UInt32 = timebase.denom) -> UInt64 {
        guard numer != denom, denom != 0 else { return ticks }
        let (high, low) = ticks.multipliedFullWidth(by: UInt64(numer))
        guard high < UInt64(denom) else { return .max }
        return UInt64(denom).dividingFullWidth((high, low)).quotient
    }

    /// Now, in nanoseconds since startup, on the clock that stops in sleep like the stamps do.
    static func nowNanoseconds() -> UInt64 { clock_gettime_nsec_np(CLOCK_UPTIME_RAW) }
}

/// How to read a key event's timestamp. Apple documents it as nanoseconds, but nothing here
/// relies on that: the stamp is read both ways and the reading closer to now wins. Pure, so
/// both timebases are tested.
enum EventTimestamp {
    enum Unit: String, Codable, Sendable { case nanoseconds, ticks }

    /// A stamp further than this from now is not a stamp of this event.
    static let tolerance: UInt64 = 5_000_000_000

    /// The stamp `raw` in nanoseconds and how it read, or nil when it can't be used: 0 (an
    /// event made in code and never posted has 0), or neither reading within `tolerance` of
    /// `now`. With a timebase of 1/1 both readings are one number, and it reads as nanoseconds.
    static func read(_ raw: UInt64, now: UInt64,
                     numer: UInt32 = MachTime.timebase.numer, denom: UInt32 = MachTime.timebase.denom)
        -> (nanoseconds: UInt64, unit: Unit)? {
        guard raw != 0 else { return nil }
        func distance(_ value: UInt64) -> UInt64 { value > now ? value - now : now - value }
        let asTicks = MachTime.nanoseconds(ticks: raw, numer: numer, denom: denom)
        let nanosecondsOff = distance(raw), ticksOff = distance(asTicks)
        if nanosecondsOff <= ticksOff {
            return nanosecondsOff <= tolerance ? (raw, .nanoseconds) : nil
        }
        return ticksOff <= tolerance ? (asTicks, .ticks) : nil
    }
}
