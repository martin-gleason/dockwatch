// Created: 2026-12-16 20:20 -06:00 · Edited: 2026-12-16 20:20 -06:00
// F9-T1 — whether the dock's return is news (D40, D41, D42). Pure; time is passed in.
import Foundation

/// The dock resets itself and is back in seconds; that is a loss banner already (FR6) and
/// not also an arrival. Only a return after more than `quiet` seconds is announced, and a
/// first arrival, when the app has never seen the dock leave.
public struct ArrivalAnnouncer: Equatable {
    /// Seconds the dock may be gone and its return still be the same visit. The app passes
    /// `DockTracker.remember`, so one number says how long a dock is remembered.
    public let quiet: TimeInterval
    public private(set) var leftAt: Date?

    public init(quiet: TimeInterval = 30) {
        self.quiet = quiet
    }

    /// The dock's own device detached (the tracker went undocked).
    public mutating func dockLeft(at now: Date = Date()) {
        leftAt = now
    }

    /// The dock's own device attached (the tracker went docked). True when it should be
    /// announced. The launch batch never comes here: a dock found at launch is not news.
    public func dockArrived(at now: Date = Date()) -> Bool {
        guard let leftAt else { return true }
        return now.timeIntervalSince(leftAt) > quiet
    }

    public static let title = "Dock connected"

    /// The name goes into a notification body; it is plain text from here (C3 review, 2).
    public static func body(dockName: String) -> String {
        "\(Event.plain(dockName)) is attached."
    }
}
