// Created: 2026-10-18 17:10 -05:00 · Edited: 2026-12-12 16:25 -06:00
import XCTest
@testable import DockCore

/// D28, FR4, FR6 — "on the dock" must hold for every device of a dock pull, whatever order
/// IOKit terminates them in. The fixture is the one recorded pull (events.jsonl,
/// 2026-10-18T17:30:29Z, 18 lines): the dock's own device is eleventh, and the seven after
/// it were neither counted nor collected before F4b (F4 review, finding 1).
final class DockPullFixtureTests: XCTestCase {
    static let pull: [(vendor: Int, product: Int, location: UInt32, name: String)] = [
        (0x8087, 0x0b40, 0x02200000, "USB3.0 Hub"),
        (0x2109, 0x0711, 0x02230000, "USB3.0 SATA Bridge"),
        (0x05e3, 0x0626, 0x02243000, "USB3.1 Hub"),
        (0x152d, 0x0567, 0x02242000, "External USB 3.0"),
        (0x2109, 0x0812, 0x02243200, "USB3.0 Hub"),
        (0x0bda, 0x8153, 0x02245000, "USB 10_100_1000 LAN"),
        (0x1532, 0x0f30, 0x02240000, "USB3.0 Hub"),
        (0x1d5c, 0x5801, 0x02100000, "USB2.0 Hub"),
        (0x1532, 0x0f2f, 0x02140000, "USB2.0 Hub"),
        (0x0bda, 0x5408, 0x02110000, "USB2.1 Hub"),
        (0x1532, 0x122e, 0x02148000, "Thunderbolt 4 Dock"),
        (0x05ac, 0x0503, 0x02120000, "Apple Watch Magnetic Charging Cable"),
        (0x1532, 0x0f21, 0x02146000, "RAZER THUNDERBOLT 4 DOCK CHROMA"),
        (0x05e3, 0x0610, 0x02143000, "USB2.1 Hub"),
        (0x2109, 0x2812, 0x02143200, "USB2.0 Hub"),
        (0x239a, 0x8029, 0x02111000, "T1000_E_BOOT"),
        (0x24f0, 0x0141, 0x02143240, "Das Keyboard"),
        (0x046d, 0xc52b, 0x02143210, "USB Receiver"),
    ]

    private func devices() -> [USBDeviceDescriptor] {
        Self.pull.enumerated().map { i, d in
            USBDeviceDescriptor(vendorID: d.vendor, productID: d.product, productName: d.name, locationID: d.location, registryID: UInt64(1000 + i))
        }
    }

    /// Attach everything (as the priming pass does), then detach in the given order, judging
    /// membership before each detach is applied, as the app does.
    private func judgeDetaches(order: [USBDeviceDescriptor]) -> (onDock: Int, flush: LossCoalescer.Flush?) {
        var tracker = DockTracker(identifiedBy: .usb)
        var losses = LossCoalescer()
        for d in devices() { tracker.apply(USBEvent(kind: .attached, device: d)) }
        XCTAssertEqual(tracker.state, .docked)
        var onDock = 0
        for d in order {
            let member = tracker.isOnDock(d)
            if member { onDock += 1 }
            let changed = tracker.apply(USBEvent(kind: .detached, device: d))
            if changed, tracker.state == .undocked {
                losses.dockDetached()
            } else if member, !tracker.identity.matches(d) {
                losses.add(.device(d.productName ?? "?"))
            }
        }
        return (onDock, losses.flush())
    }

    /// FR4, FR6, M14: the recorded order — seven children terminate after the dock device.
    func testRecordedPullCountsEveryChild() {
        let r = judgeDetaches(order: devices())
        XCTAssertEqual(r.onDock, 18, "all eighteen lines are the dock's")
        XCTAssertEqual(r.flush, .dockDisconnected(devices: 17, volumes: 0))
    }

    /// FR4, FR6: the dock device first, an order IOKit is free to deliver.
    func testDockFirstOrderCountsEveryChild() {
        var order = devices()
        let dock = order.remove(at: 10)
        order.insert(dock, at: 0)
        let r = judgeDetaches(order: order)
        XCTAssertEqual(r.onDock, 18)
        XCTAssertEqual(r.flush, .dockDisconnected(devices: 17, volumes: 0))
    }

    /// FR4: after the dock is gone, a device on another controller is still not the dock's.
    func testOtherControllerIsNeverTheDocks() {
        var tracker = DockTracker(identifiedBy: .usb)
        let straggler = USBDeviceDescriptor(vendorID: 0x046d, productID: 0xc52b, productName: "USB Receiver", locationID: 0x02143210, registryID: 6)
        tracker.apply(USBEvent(kind: .attached, device: straggler))   // primed like everything else
        for d in devices() { tracker.apply(USBEvent(kind: .attached, device: d)) }
        for d in devices() { tracker.apply(USBEvent(kind: .detached, device: d)) }
        let iphone = USBDeviceDescriptor(vendorID: 0x05ac, productID: 0x12a8, productName: "iPhone", locationID: 0x01100000, registryID: 5)
        XCTAssertFalse(tracker.isOnDock(iphone))
        XCTAssertTrue(tracker.isOnDock(straggler), "the dock's controller is remembered while a device remains on it")
        tracker.apply(USBEvent(kind: .detached, device: straggler), at: t0)
        let unseen = USBDeviceDescriptor(vendorID: 0x046d, productID: 0xc52b, productName: "USB Receiver", locationID: 0x02143211, registryID: 7)
        XCTAssertFalse(tracker.isOnDock(unseen, at: t0.addingTimeInterval(30)), "and forgotten half a minute after nothing does (C3-T3, F4c)")
    }

    /// FR4: before any dock was ever seen, nothing is the dock's except the dock itself.
    func testNothingIsOnTheDockBeforeItWasSeen() {
        let tracker = DockTracker(identifiedBy: .usb)
        XCTAssertFalse(tracker.isOnDock(devices()[0]))
        XCTAssertTrue(tracker.isOnDock(devices()[10]), "the identifying device is always the dock")
    }

    private let t0 = Date(timeIntervalSince1970: 1_760_000_000)

    /// The recorded pull at `t0`, every detach applied. Returns the tracker and the coalescer as
    /// the app would hold them, before the flush.
    private func pulled() -> (tracker: DockTracker, losses: LossCoalescer) {
        var tracker = DockTracker(identifiedBy: .usb)
        var losses = LossCoalescer()
        for d in devices() { tracker.apply(USBEvent(kind: .attached, device: d), at: t0.addingTimeInterval(-60)) }
        for d in devices() {
            let member = tracker.isOnDock(d, at: t0)
            if tracker.apply(USBEvent(kind: .detached, device: d), at: t0), tracker.state == .undocked {
                losses.dockDetached()
            } else if member, !tracker.identity.matches(d) {
                losses.add(.device(d.productName ?? "?"))
            }
        }
        return (tracker, losses)
    }

    /// C3-T3, M17: half a minute after the dock and every device on its controller are gone,
    /// the controller is forgotten, so a later device there is not the dock's (security review
    /// 2026-10-18, finding 5; the wait is F4c's).
    func testControllerIsForgottenOnceEmpty() {
        var tracker = pulled().tracker
        let later = USBDeviceDescriptor(vendorID: 0x0781, productID: 0x5581, productName: "SanDisk", locationID: 0x02990000, registryID: 9)
        XCTAssertFalse(tracker.isOnDock(later, at: t0.addingTimeInterval(30)))
        XCTAssertFalse(tracker.isOnDock(usbLocationID: 0x02242000, at: t0.addingTimeInterval(30)))
        tracker.apply(USBEvent(kind: .attached, device: later), at: t0.addingTimeInterval(31))
        XCTAssertNil(tracker.lastKnownDockLocationID, "nothing was on the controller for half a minute")
        XCTAssertFalse(tracker.isOnDock(later, at: t0.addingTimeInterval(32)))
    }

    /// C3-T3, M25 (F4c review, finding 1): the 30 seconds run from the moment the controller
    /// empties. Events elsewhere in the meantime, here an iPhone on a built-in port, do not
    /// start them again.
    func testUnrelatedEventsDoNotRestartTheClock() {
        var tracker = pulled().tracker
        let iphone = USBDeviceDescriptor(vendorID: 0x05ac, productID: 0x12a8, productName: "iPhone", locationID: 0x01100000, registryID: 5)
        tracker.apply(USBEvent(kind: .attached, device: iphone), at: t0.addingTimeInterval(20))
        XCTAssertTrue(tracker.isOnDock(usbLocationID: 0x02242000, at: t0.addingTimeInterval(29)))
        XCTAssertFalse(tracker.isOnDock(usbLocationID: 0x02242000, at: t0.addingTimeInterval(31)))
    }

    /// FR4, FR6, D27, D28, M21 (F4c): DiskArbitration reports the volumes of a dock loss after
    /// the last USB device has gone (20 ms to 1.5 s later in the installed app's log). They are
    /// the dock's, and the one notification counts them. Locations are the real drives'.
    func testVolumesAfterThePullAreTheDocks() {
        var (tracker, losses) = pulled()
        let after = t0.addingTimeInterval(1.5)
        for (name, location) in [("Quantum Realms", 0x02242000), ("Backups", 0x02242000), ("Additional Archives", 0x02242000), ("Down Under", 0x02230000)] as [(String, UInt32)] {
            XCTAssertTrue(tracker.isOnDock(usbLocationID: location, at: after), name)
            losses.add(.volume(name))
        }
        XCTAssertFalse(tracker.isOnDock(usbLocationID: 0x01100000, at: after), "a drive on a built-in port is not")
        XCTAssertFalse(tracker.isOnDock(usbLocationID: nil, at: after), "nor a disk that is not USB")
        XCTAssertEqual(losses.flush(), .dockDisconnected(devices: 17, volumes: 4))
        _ = tracker.apply(USBEvent(kind: .attached, device: devices()[7]), at: after)
    }

    /// F4c: a dock that resets comes back hubs first (3.3 s after the loss in the log of
    /// 2026-12-12; the dock's own device a second later). The hubs are the dock's on arrival,
    /// and stay so while they are there.
    func testChildrenOfAReturningDockAreTheDocksBeforeItArrives() {
        var tracker = pulled().tracker
        let hub = devices()[7]
        XCTAssertTrue(tracker.isOnDock(hub, at: t0.addingTimeInterval(3.3)))
        tracker.apply(USBEvent(kind: .attached, device: hub), at: t0.addingTimeInterval(3.3))
        XCTAssertTrue(tracker.isOnDock(devices()[0], at: t0.addingTimeInterval(600)), "the clock stops while anything is on the controller")
    }

    /// A3, M24 (F4c): at launch IOKit lists devices in its own order; in the recorded one the
    /// dock's own device is eleventh. The batch is applied, then judged: all eighteen are the
    /// dock's, and a device on a built-in port is not.
    func testLaunchBatchIsJudgedWhole() {
        var tracker = DockTracker(identifiedBy: .usb)
        let iphone = USBDeviceDescriptor(vendorID: 0x05ac, productID: 0x12a8, productName: "iPhone", locationID: 0x01100000, registryID: 5)
        let batch = ([iphone] + devices()).map { USBEvent(kind: .attached, device: $0, initial: true) }
        XCTAssertEqual(tracker.prime(batch, at: t0), [false] + Array(repeating: true, count: 18))
        XCTAssertEqual(tracker.state, .docked)
    }

    /// C3-T3: children seen before the dock device at priming, detached after it, still count,
    /// and the controller is forgotten only after the last of them.
    func testChildrenPrimedBeforeTheDockStillCountToTheLast() {
        var tracker = DockTracker(identifiedBy: .usb)
        var primed = devices()
        let dock = primed.remove(at: 10)
        for d in primed { tracker.apply(USBEvent(kind: .attached, device: d)) }
        tracker.apply(USBEvent(kind: .attached, device: dock))
        tracker.apply(USBEvent(kind: .detached, device: dock))
        XCTAssertEqual(tracker.state, .undocked)
        XCTAssertNotNil(tracker.lastKnownDockLocationID, "children remain")
        var counted = 0
        for d in primed {
            if tracker.isOnDock(d) { counted += 1 }
            tracker.apply(USBEvent(kind: .detached, device: d), at: t0)
        }
        XCTAssertEqual(counted, 17)
        XCTAssertFalse(tracker.isOnDock(primed[0], at: t0.addingTimeInterval(30)))
    }
}
