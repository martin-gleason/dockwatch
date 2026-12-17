// Created: 2026-12-16 20:20 -06:00 · Edited: 2026-12-16 20:20 -06:00
import XCTest
@testable import DockCore

/// D40, D41, D42 — the dock's return is announced only after a real absence.
final class ArrivalAnnouncerTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    func testFirstArrivalIsAnnounced() {
        XCTAssertTrue(ArrivalAnnouncer().dockArrived(at: t0))
    }

    func testReturnAfterARealAbsenceIsAnnounced() {
        var a = ArrivalAnnouncer()
        a.dockLeft(at: t0)
        XCTAssertTrue(a.dockArrived(at: t0.addingTimeInterval(31)))
    }

    /// The dock's own resets: 1.4 to 12.7 s observed (RR4). M27 announces them.
    func testAQuickReturnIsSilent() {
        var a = ArrivalAnnouncer()
        a.dockLeft(at: t0)
        XCTAssertFalse(a.dockArrived(at: t0.addingTimeInterval(1.4)))
        XCTAssertFalse(a.dockArrived(at: t0.addingTimeInterval(12.7)))
    }

    /// Thirty seconds exactly is still the same visit, as it is for the tracker's memory of
    /// the controller, which forgets at 30 and not before. M28 flips the comparison.
    func testTheBoundaryIsThirtySeconds() {
        var a = ArrivalAnnouncer()
        a.dockLeft(at: t0)
        XCTAssertFalse(a.dockArrived(at: t0.addingTimeInterval(30)))
        XCTAssertTrue(a.dockArrived(at: t0.addingTimeInterval(30.001)))
    }

    /// Each absence is measured from its own leave. M29 keeps the first leave for ever, so
    /// a later ten-second reset reads as a long absence.
    func testEachAbsenceIsMeasuredFromItsOwnLeave() {
        var a = ArrivalAnnouncer()
        a.dockLeft(at: t0)
        XCTAssertFalse(a.dockArrived(at: t0.addingTimeInterval(5)))
        a.dockLeft(at: t0.addingTimeInterval(100))
        XCTAssertFalse(a.dockArrived(at: t0.addingTimeInterval(110)))
    }

    /// The recorded pull and re-dock of 2026-12-16 (events.jsonl, 02:04:59.930Z the dock's
    /// device detached, 02:10:28.887Z attached, ten other devices around it), through the
    /// tracker as the app drives it: one announcement, at the dock's own device.
    func testRecordedRedockIsAnnouncedOnce() {
        let dock = USBDeviceDescriptor(vendorID: 0x1532, productID: 0x122e, productName: "Thunderbolt 4 Dock", locationID: 0x02148000, registryID: 1)
        let hub = USBDeviceDescriptor(vendorID: 0x1d5c, productID: 0x5801, productName: "USB2.0 Hub", locationID: 0x02100000, registryID: 2)
        let drive = USBDeviceDescriptor(vendorID: 0x152d, productID: 0x0567, productName: "External USB 3.0", locationID: 0x02242000, registryID: 3)
        var tracker = DockTracker()
        var announcer = ArrivalAnnouncer(quiet: tracker.remember)
        _ = tracker.prime([USBEvent(kind: .attached, device: hub, initial: true),
                           USBEvent(kind: .attached, device: dock, initial: true),
                           USBEvent(kind: .attached, device: drive, initial: true)], at: t0)
        var announced = 0
        func step(_ kind: USBEvent.Kind, _ d: USBDeviceDescriptor, _ at: TimeInterval) {
            let now = t0.addingTimeInterval(at)
            guard tracker.apply(USBEvent(kind: kind, device: d), at: now) else { return }
            if tracker.state == .undocked { announcer.dockLeft(at: now) } else if announcer.dockArrived(at: now) { announced += 1 }
        }
        step(.detached, hub, 179.192); step(.detached, dock, 179.210); step(.detached, drive, 179.269)
        XCTAssertEqual(announced, 0)
        step(.attached, hub, 507.234); step(.attached, dock, 508.167); step(.attached, drive, 523.470)
        XCTAssertEqual(announced, 1)
    }

    func testTheBannerNamesTheDockInPlainText() {
        XCTAssertEqual(ArrivalAnnouncer.title, "Dock connected")
        XCTAssertEqual(ArrivalAnnouncer.body(dockName: "Thunderbolt 4 Dock"), "Thunderbolt 4 Dock is attached.")
        XCTAssertFalse(ArrivalAnnouncer.body(dockName: "Dock\u{202E}\n").contains("\n"))
    }
}
