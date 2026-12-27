// Created: 2026-12-27 11:40 -06:00 · Edited: 2026-12-27 12:00 -06:00
// F1b (review, finding 1) — what the app does with each USB and Thunderbolt event, decided
// here so it can be tested: which tracker, whether the dock's state changed, what is a loss.
// Pure; no IOKit, no AppKit.
import Foundation

public struct DockSession: Equatable {
    public private(set) var tracker: DockTracker

    /// By the dock's Thunderbolt node when it can be watched; by the USB device when it
    /// cannot, so a dock the app cannot see by Thunderbolt is still held (D43).
    public init(thunderboltWatched: Bool) {
        tracker = DockTracker(identifiedBy: thunderboltWatched ? .thunderbolt : .usb)
    }

    public struct USBOutcome: Equatable {
        /// Judged before the tracker moved, so the children of a leaving dock still count (F4b).
        public let onDock: Bool
        /// The dock came or went with this event. Only in the fallback.
        public let dockChanged: Bool
        /// A device dropped from the dock. By Thunderbolt the USB device named like the dock
        /// is one of them; in the fallback it is the dock itself and is not.
        public let lostDevice: Bool
    }

    public struct ThunderboltOutcome: Equatable {
        /// The dock's own node, to be logged (D44). The Mac's ports are switches too.
        public let isDock: Bool
        /// The dock came or went and the hold, the banner and the loss count should follow.
        /// False for a node found at launch: the hold is decided once after the launch batch,
        /// and a dock found at launch is not news (D33).
        public let dockChanged: Bool
        /// The dock's node is here and its Mac port could not be read, so membership rests on
        /// the USB device's location. The menu must say so (review, finding 4).
        public let portUnknown: Bool
    }

    public mutating func apply(_ e: USBEvent, at now: Date = Date()) -> USBOutcome {
        let isDockItself = tracker.identifiedBy == .usb && tracker.identity.matches(e.device)
        let onDock = tracker.isOnDock(e.device, at: now)
        let changed = tracker.apply(e, at: now)
        return USBOutcome(onDock: onDock, dockChanged: changed,
                          lostDevice: !changed && e.kind == .detached && onDock && !isDockItself)
    }

    public mutating func apply(_ e: ThunderboltEvent, at now: Date = Date()) -> ThunderboltOutcome {
        let isDock = tracker.identifiedBy == .thunderbolt && tracker.identity.matches(e.node)
        let changed = tracker.apply(e, at: now)
        return ThunderboltOutcome(isDock: isDock, dockChanged: changed && !e.initial,
                                  portUnknown: isDock && e.kind == .attached && e.node.controller == nil)
    }

    /// The launch batch, judged whole (A3, F4c).
    public mutating func prime(_ events: [USBEvent], at now: Date = Date()) -> [Bool] {
        tracker.prime(events, at: now)
    }
}

/// The menu's problem lines, one per source, each cleared only by its own source's next
/// success (A5; review, finding 5). A failed log write must not hide a failed sleep assertion,
/// and a good log write must not clear one.
public struct ProblemBoard: Equatable {
    public enum Source: Int, CaseIterable, Comparable {
        /// Standing facts first: they stay for the life of the app.
        case thunderbolt, monitor, assertion, launchAtLogin, log
        public static func < (a: Source, b: Source) -> Bool { a.rawValue < b.rawValue }
    }

    private var lines: [Source: String] = [:]

    public init() {}

    public mutating func set(_ source: Source, _ text: String) { lines[source] = text }
    public mutating func clear(_ source: Source) { lines[source] = nil }

    /// What the menu shows: every standing problem, most lasting first. Nil when there is none.
    public var text: String? {
        let all = Source.allCases.compactMap { lines[$0] }
        return all.isEmpty ? nil : all.joined(separator: " · ")
    }
}
