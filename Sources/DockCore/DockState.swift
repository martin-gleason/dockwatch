// Created: 2026-10-18 11:40 -05:00 · Edited: 2026-12-12 16:08 -06:00
// F1-T2 — folds USB events into "is the dock here" (FR1, FR2). Pure; no IOKit.
import Foundation  // Date, TimeInterval (F4c)

public enum DockState: String, Equatable {
    case docked, undocked
}

public struct DockTracker: Equatable {
    public let identity: DockIdentity
    /// Seconds the dock's controller is remembered after the last device on it has gone (F4c).
    /// The volumes of a dock loss are reported by DiskArbitration up to 1.5 s after the last
    /// USB device, and a dock that resets is back within about 13 s with its hubs first; both
    /// must still be judged the dock's. M21 sets it to 0, which is the defect.
    public let remember: TimeInterval
    /// Registry IDs of matching devices currently present. A set, not a flag, so two
    /// matching devices (or a replug that enumerates before the old entry terminates)
    /// cannot leave the tracker saying "undocked" while a dock is still attached.
    private var present: [UInt64: UInt32] = [:]   // registry ID → USB location
    /// The dock's controller as last seen. Kept after the undock so the children that
    /// terminate after the dock device are still judged the dock's (F4b), and forgotten
    /// `remember` seconds after nothing remains on that controller, so a later device there
    /// is not the dock's (security review 2026-10-18, finding 5; F4c).
    public private(set) var lastKnownDockLocationID: UInt32?
    /// When the remembered controller became empty; nil while anything is on it.
    private var emptiedAt: Date?
    /// Every other USB device present, registry ID → location: what decides "nothing remains".
    private var others: [UInt64: UInt32] = [:]

    public init(identity: DockIdentity = .razerThunderbolt4Dock, remember: TimeInterval = 30) {
        self.identity = identity
        self.remember = remember
    }

    public var state: DockState { present.isEmpty ? .undocked : .docked }

    /// The dock device's USB location while docked; F6 derives "on the dock" from it.
    public var dockLocationID: UInt32? { present.values.min() }

    /// The remembered controller, unless it emptied `remember` seconds ago or more.
    private func remembered(at now: Date) -> UInt32? {
        if let emptiedAt, now.timeIntervalSince(emptiedAt) >= remember { return nil }
        return lastKnownDockLocationID
    }

    /// Is this device the dock's? The identifying device always; otherwise anything on the
    /// dock's controller, current or remembered (D28, F4b). Nothing before a dock was seen.
    public func isOnDock(_ device: USBDeviceDescriptor, at now: Date = Date()) -> Bool {
        if identity.matches(device) { return true }
        return isOnDock(usbLocationID: device.locationID, at: now)
    }

    /// The same judgement for a volume, by the USB location of the disk it is on (F4c).
    public func isOnDock(usbLocationID: UInt32?, at now: Date = Date()) -> Bool {
        guard let usbLocationID, let dock = dockLocationID ?? remembered(at: now) else { return false }
        return DockMembership.isOnDock(usbLocationID: usbLocationID, dockLocationID: dock)
    }

    /// The launch batch: every device already present, applied first and judged after, so a
    /// child that IOKit lists before the dock's own device is still the dock's (A3, F4c).
    /// Returns one answer per event, in order. M24 judges as it goes.
    public mutating func prime(_ events: [USBEvent], at now: Date = Date()) -> [Bool] {
        var early: [Bool] = []
        for e in events { early.append(isOnDock(e.device, at: now)); apply(e, at: now) }
        return Self.judgesLaunchBatchWhole ? events.map { isOnDock($0.device, at: now) } : early
    }

    /// Always true; here so M24 can flip it.
    static let judgesLaunchBatchWhole = true

    /// Applies one event. Returns `true` only when `state` changed.
    @discardableResult
    public mutating func apply(_ event: USBEvent, at now: Date = Date()) -> Bool {
        if remembered(at: now) == nil { lastKnownDockLocationID = nil; emptiedAt = nil }
        guard identity.matches(event.device) else {
            switch event.kind {
            case .attached: others[event.device.registryID] = event.device.locationID
            case .detached: others.removeValue(forKey: event.device.registryID)
            }
            noteWhetherEmpty(at: now)
            return false
        }
        let before = state
        switch event.kind {
        case .attached:
            present[event.device.registryID] = event.device.locationID
            lastKnownDockLocationID = event.device.locationID
        case .detached:
            present.removeValue(forKey: event.device.registryID)
        }
        noteWhetherEmpty(at: now)
        return state != before
    }

    /// Undocked and no device left on the remembered controller: start the clock. Anything
    /// on it, the dock included, stops the clock. Judged after each event is applied.
    private mutating func noteWhetherEmpty(at now: Date) {
        guard let last = lastKnownDockLocationID else { return }
        let empty = present.isEmpty && !others.values.contains { DockMembership.isOnDock(usbLocationID: $0, dockLocationID: last) }
        if !empty { emptiedAt = nil } else if emptiedAt == nil { emptiedAt = now }
    }
}
