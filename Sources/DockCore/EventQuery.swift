// Created: 2026-10-18 16:54 -05:00 · Edited: 2026-12-12 16:25 -06:00
// F4-T1 — the recent events and the 24-hour counters the menu shows (FR4, D28). Pure.
import Foundation

public struct Counters: Equatable {
    public var devicesLost = 0
    public var volumesLost = 0
    public var chargerDrops = 0
    public var wakes = 0
    public init(devicesLost: Int = 0, volumesLost: Int = 0, chargerDrops: Int = 0, wakes: Int = 0) {
        self.devicesLost = devicesLost; self.volumesLost = volumesLost; self.chargerDrops = chargerDrops; self.wakes = wakes
    }
}

/// A bounded ring of the most recent events for the timeline, and one mark per counted
/// event for the 24-hour counters. Seeded from the log at launch and fed by every event
/// recorded since. The marks are pruned by time, never by the ring's size: a busy day has
/// more than `capacity` events, and the counters must still see all of it (F4c).
public struct EventQuery: Equatable {
    enum Counted: Equatable { case device, volume, charger, wake }
    struct Mark: Equatable { let ts: Date; let what: Counted }

    public let capacity: Int
    /// How far back the counters can be asked to look.
    public let window: TimeInterval
    public private(set) var events: [Event] = []
    private(set) var marks: [Mark] = []

    public init(capacity: Int = 500, window: TimeInterval = 24 * 3600, seed: [Event] = []) {
        self.capacity = capacity
        self.window = window
        for e in seed { append(e) }
    }

    public mutating func append(_ event: Event) {
        events.append(event)
        if events.count > capacity { events.removeFirst(events.count - capacity) }
        guard let what = Self.counted(event) else { return }
        marks.append(Mark(ts: event.ts, what: what))
        let cutoff = event.ts.addingTimeInterval(-window)
        // Marks arrive in time order, so the stale ones are at the front.
        marks.removeFirst(marks.firstIndex { $0.ts >= cutoff } ?? marks.count)
    }

    /// Newest first.
    public func recent(_ n: Int) -> [Event] {
        Array(events.suffix(n).reversed())
    }

    /// D28: devices lost = USB detaches on the dock; volumes lost = unclean disappearances on
    /// the dock; charger drops = disconnects that were not the launch baseline; wakes = full
    /// wakes (dark wakes are not observable, D18).
    static func counted(_ e: Event) -> Counted? {
        switch e.kind {
        case .usbDetached where e.detail["dock"] == "true": return .device
        case .volumeDisappeared where e.detail["dock"] == "true": return .volume
        case .powerDisconnected where e.detail["initial"] != "true": return .charger
        case .systemWake: return .wake
        default: return nil
        }
    }

    /// The window is by event time, not position (M5), and no longer than `window`.
    public func counters(window: TimeInterval = 24 * 3600, now: Date = Date()) -> Counters {
        let cutoff = now.addingTimeInterval(-window)
        var c = Counters()
        for m in marks where m.ts >= cutoff {
            switch m.what {
            case .device: c.devicesLost += 1
            case .volume: c.volumesLost += 1
            case .charger: c.chargerDrops += 1
            case .wake: c.wakes += 1
            }
        }
        return c
    }
}

public extension Event {
    /// One formatter for the process (the reviews keep measuring the per-call one at 50 µs).
    static let menuTime: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    /// One menu line: `14:02:17  usb.detached  Das Keyboard`.
    var menuLine: String {
        let f = Self.menuTime
        var extra = ""
        if detail["initial"] == "true" { extra = "  at launch" }
        else if let r = detail["result"] { extra = "  (\(r))" }
        else if kind == .powerConnected, let w = detail["watts"] { extra = "  \(w) W" }
        else if kind == .powerDisconnected, let w = detail["lastWatts"] { extra = "  was \(w) W" }
        return "\(f.string(from: ts))  \(kind.rawValue)  \(subject)\(extra)"
    }
}
