// Created: 2026-12-27 11:40 -06:00 · Edited: 2026-12-27 12:05 -06:00
import XCTest
@testable import DockCore

/// F1b review, findings 1 to 5 — what the app does with each event is decided in DockCore,
/// so it can fail a test.
final class DockSessionTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_798_300_000)
    private let node = ThunderboltNode(vendorID: 0x1532, modelID: 0x122E, name: "Thunderbolt 4 Dock", uid: 0x8087A781C9203800, registryID: 0x65211, controller: 2)
    private let drive: UInt32 = 0x02242000

    private var devices: [USBDeviceDescriptor] {
        DockPullFixtureTests.pull.enumerated().map { i, d in
            USBDeviceDescriptor(vendorID: d.vendor, productID: d.product, productName: d.name, locationID: d.location, registryID: UInt64(1000 + i))
        }
    }

    /// Wired as `AppDelegate` wires it: a device loss is added, a dock change closes the batch.
    private func pull(session: inout DockSession, nodeAfter: Int?) -> (onDock: Int, flush: LossCoalescer.Flush?) {
        var losses = LossCoalescer()
        var onDock = 0
        for (i, d) in devices.enumerated() {
            if i == nodeAfter, session.apply(ThunderboltEvent(kind: .detached, node: node), at: t0).dockChanged { losses.dockDetached() }
            let o = session.apply(USBEvent(kind: .detached, device: d), at: t0)
            if o.onDock { onDock += 1 }
            if o.dockChanged { losses.dockDetached() } else if o.lostDevice { losses.add(.device(d.productName ?? "?")) }
        }
        return (onDock, losses.flush())
    }

    /// FR6, D43: the order the probe recorded when the dock lost power on 2026-12-27 11:16:41 —
    /// six USB devices, the node, then the other twelve. By Thunderbolt the USB device named
    /// like the dock is one of the devices that went, so the banner says 18 where the
    /// fallback says 17.
    func testAPullByThunderboltCountsEveryUSBDevice() {
        var session = DockSession(thunderboltWatched: true)
        _ = session.apply(ThunderboltEvent(kind: .attached, node: node, initial: true), at: t0)
        _ = session.prime(devices.map { USBEvent(kind: .attached, device: $0, initial: true) }, at: t0)
        let r = pull(session: &session, nodeAfter: 6)
        XCTAssertEqual(r.onDock, 18)
        XCTAssertEqual(r.flush, .dockDisconnected(devices: 18, volumes: 0))
        XCTAssertEqual(session.tracker.state, .undocked)
    }

    /// The same pull in the fallback is what it was before F1b.
    func testAPullInTheFallbackCountsSeventeen() {
        var session = DockSession(thunderboltWatched: false)
        _ = session.prime(devices.map { USBEvent(kind: .attached, device: $0, initial: true) }, at: t0)
        XCTAssertEqual(session.tracker.state, .docked, "the fallback must dock on the USB device, or the dock is never held")
        let r = pull(session: &session, nodeAfter: nil)
        XCTAssertEqual(r.onDock, 18)
        XCTAssertEqual(r.flush, .dockDisconnected(devices: 17, volumes: 0))
    }

    /// D33, D43: the node found at launch docks the tracker and is logged, and is not a change
    /// to act on; the same node arriving later is.
    func testANodeFoundAtLaunchIsNotNews() {
        var session = DockSession(thunderboltWatched: true)
        let atLaunch = session.apply(ThunderboltEvent(kind: .attached, node: node, initial: true), at: t0)
        XCTAssertEqual(atLaunch, .init(isDock: true, dockChanged: false, portUnknown: false))
        XCTAssertEqual(session.tracker.state, .docked)
        XCTAssertTrue(session.apply(ThunderboltEvent(kind: .detached, node: node), at: t0).dockChanged)
        XCTAssertTrue(session.apply(ThunderboltEvent(kind: .attached, node: node), at: t0).dockChanged)
    }

    /// D44: the Mac's own ports are switches too; they are not the dock and are not logged.
    func testTheMacsPortsAreNotTheDock() {
        var session = DockSession(thunderboltWatched: true)
        let port = ThunderboltNode(vendorID: 1, modelID: 15, name: "iOS", uid: 1, registryID: 1, controller: 2)
        XCTAssertEqual(session.apply(ThunderboltEvent(kind: .attached, node: port, initial: true), at: t0), .init(isDock: false, dockChanged: false, portUnknown: false))
    }

    /// By Thunderbolt, the USB `0x122E` dropping alone is a device lost and never a dock change;
    /// in the fallback it is the dock.
    func testTheUSBDockDeviceIsADeviceByThunderboltAndTheDockInTheFallback() {
        let usbDock = devices[10]
        var byNode = DockSession(thunderboltWatched: true)
        _ = byNode.apply(ThunderboltEvent(kind: .attached, node: node), at: t0)
        XCTAssertEqual(byNode.apply(USBEvent(kind: .attached, device: usbDock), at: t0), .init(onDock: true, dockChanged: false, lostDevice: false))
        XCTAssertEqual(byNode.apply(USBEvent(kind: .detached, device: usbDock), at: t0), .init(onDock: true, dockChanged: false, lostDevice: true))

        var fallback = DockSession(thunderboltWatched: false)
        XCTAssertFalse(fallback.apply(ThunderboltEvent(kind: .attached, node: node), at: t0).isDock)
        XCTAssertEqual(fallback.apply(USBEvent(kind: .attached, device: usbDock), at: t0), .init(onDock: true, dockChanged: true, lostDevice: false))
        XCTAssertEqual(fallback.apply(USBEvent(kind: .detached, device: usbDock), at: t0), .init(onDock: true, dockChanged: true, lostDevice: false))
    }

    /// Review, finding 4: a node whose port cannot be read says so.
    func testAnUnreadablePortIsReported() {
        var session = DockSession(thunderboltWatched: true)
        let blind = ThunderboltNode(vendorID: 0x1532, modelID: 0x122E, name: nil, uid: 9, registryID: 9, controller: nil)
        XCTAssertTrue(session.apply(ThunderboltEvent(kind: .attached, node: blind), at: t0).portUnknown)
        XCTAssertFalse(session.apply(ThunderboltEvent(kind: .detached, node: blind), at: t0).portUnknown)
    }

    /// D39; review, finding 3: the node leaves last (a pull of the half-dead dock: USB 3 side,
    /// then the node). The volumes after it are the dock's; thirty seconds on, nothing is.
    func testTheControllerIsForgottenWhenTheNodeLeavesLast() {
        var tracker = DockTracker()
        tracker.apply(ThunderboltEvent(kind: .attached, node: node), at: t0)
        let usb3 = devices.filter { $0.locationID >> 20 == 0x022 }
        for d in usb3 { tracker.apply(USBEvent(kind: .attached, device: d), at: t0) }
        for d in usb3 { tracker.apply(USBEvent(kind: .detached, device: d), at: t0.addingTimeInterval(10)) }
        tracker.apply(ThunderboltEvent(kind: .detached, node: node), at: t0.addingTimeInterval(10))
        XCTAssertTrue(tracker.isOnDock(usbLocationID: drive, at: t0.addingTimeInterval(11.5)))
        XCTAssertFalse(tracker.isOnDock(usbLocationID: drive, at: t0.addingTimeInterval(41)))
    }

    /// The thirty seconds run from the dock leaving, not from its USB devices leaving while it
    /// stays: an hour with the node alone, then a pull, and the volumes are still the dock's.
    func testTheClockDoesNotRunWhileDocked() {
        var tracker = DockTracker()
        tracker.apply(ThunderboltEvent(kind: .attached, node: node), at: t0)
        for d in devices { tracker.apply(USBEvent(kind: .attached, device: d), at: t0) }
        for d in devices { tracker.apply(USBEvent(kind: .detached, device: d), at: t0.addingTimeInterval(1)) }
        let pull = t0.addingTimeInterval(3600)
        tracker.apply(ThunderboltEvent(kind: .detached, node: node), at: pull)
        XCTAssertTrue(tracker.isOnDock(usbLocationID: drive, at: pull.addingTimeInterval(1.5)))
        XCTAssertFalse(tracker.isOnDock(usbLocationID: drive, at: pull.addingTimeInterval(30)))
    }
}

/// A5; review, finding 5 — each problem line is cleared by its own source and no other.
final class ProblemBoardTests: XCTestCase {
    func testALogWriteClearsOnlyTheLogLine() {
        var board = ProblemBoard()
        XCTAssertNil(board.text)
        board.set(.assertion, "Sleep assertion: denied")
        board.set(.log, "Log: disk full")
        XCTAssertEqual(board.text, "Sleep assertion: denied · Log: disk full")
        board.clear(.log)
        XCTAssertEqual(board.text, "Sleep assertion: denied", "a good log write must not hide a failed assertion")
        board.clear(.assertion)
        XCTAssertNil(board.text)
    }

    func testTheFallbackLineOutlivesALogFailure() {
        var board = ProblemBoard()
        board.set(.thunderbolt, "Thunderbolt watch failed")
        board.set(.log, "Log: disk full")
        board.clear(.log)
        XCTAssertEqual(board.text, "Thunderbolt watch failed")
        board.set(.log, "Log: again")
        XCTAssertEqual(board.text, "Thunderbolt watch failed · Log: again", "the standing line comes first")
    }
}
