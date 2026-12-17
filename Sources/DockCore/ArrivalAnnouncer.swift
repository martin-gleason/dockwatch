// Created: 2026-12-16 20:20 -06:00 · Edited: 2026-12-16 20:31 -06:00
// F9-T1 — whether the dock's return is news (D40, D41, D42). Pure; time is passed in.
import Foundation

/// The dock resets itself and is back in seconds; that is a loss banner already (FR6) and
/// not also an arrival. Only a return after more than `quiet` seconds is announced, and a
/// first arrival, when the app has never seen the dock leave.
///
/// The whole decision is here, the sleeping Mac included, so the app only reports what
/// happened and posts what comes back (F9 review, 1 and 2).
public struct ArrivalAnnouncer: Equatable {
    /// Seconds the dock may be gone and its return still be the same visit: the same number
    /// as the tracker's memory of the dock's controller (D39), read and not restated.
    public let quiet: TimeInterval
    /// A dock plugged into a sleeping Mac wakes it, and its attach is delivered a moment
    /// before the wake is (0.0 to 1.2 s in the log). An arrival that qualified while asleep
    /// is announced if the Mac wakes within this many seconds; otherwise nobody was there.
    public let wakeGrace: TimeInterval
    public private(set) var leftAt: Date?
    private var pending: (name: String, at: Date)?

    public init(quiet: TimeInterval = DockTracker().remember, wakeGrace: TimeInterval = 5) {
        self.quiet = quiet
        self.wakeGrace = wakeGrace
    }

    /// The tracker changed state: the dock's own device left or arrived. Returns the dock's
    /// name when its arrival should be announced now. The launch batch never comes here: a
    /// dock found at launch is not news.
    public mutating func dockChanged(docked: Bool, name: String, asleep: Bool, at now: Date = Date()) -> String? {
        pending = nil
        guard docked else {
            leftAt = now
            return nil
        }
        if let leftAt, now.timeIntervalSince(leftAt) <= quiet { return nil }
        if asleep {
            pending = (name, now)
            return nil
        }
        return name
    }

    /// The Mac woke. Returns the dock's name when an arrival was held back a moment ago and
    /// the dock is still there.
    public mutating func woke(docked: Bool, at now: Date = Date()) -> String? {
        defer { pending = nil }
        guard let pending, docked, now.timeIntervalSince(pending.at) <= wakeGrace else { return nil }
        return pending.name
    }

    public static func == (a: ArrivalAnnouncer, b: ArrivalAnnouncer) -> Bool {
        a.quiet == b.quiet && a.wakeGrace == b.wakeGrace && a.leftAt == b.leftAt
            && a.pending?.name == b.pending?.name && a.pending?.at == b.pending?.at
    }

    public static let title = "Dock connected"

    /// The name goes into a notification body; it is plain text from here (C3 review, 2).
    public static func body(dockName: String) -> String {
        "\(Event.plain(dockName)) is attached."
    }
}
