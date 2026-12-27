// Created: 2026-12-16 20:20 -06:00 · Edited: 2026-12-16 20:31 -06:00
import XCTest
@testable import DockCore

/// D40, D41, D42 — the dock's return is announced only after a real absence.
final class ArrivalAnnouncerTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private let dock = "Thunderbolt 4 Dock"

    /// Leave at `t0`, come back `gap` seconds later, awake.
    private func back(after gap: TimeInterval, _ a: inout ArrivalAnnouncer) -> String? {
        XCTAssertNil(a.dockChanged(docked: false, name: dock, asleep: false, at: t0))
        return a.dockChanged(docked: true, name: dock, asleep: false, at: t0.addingTimeInterval(gap))
    }

    func testFirstArrivalIsAnnounced() {
        var a = ArrivalAnnouncer()
        XCTAssertEqual(a.dockChanged(docked: true, name: dock, asleep: false, at: t0), dock)
    }

    func testReturnAfterARealAbsenceIsAnnounced() {
        var a = ArrivalAnnouncer()
        XCTAssertEqual(back(after: 31, &a), dock)
    }

    /// The dock's own resets: 1.4 to 12.7 s observed (RR4). M27 announces them.
    func testAQuickReturnIsSilent() {
        var a = ArrivalAnnouncer()
        XCTAssertNil(back(after: 1.4, &a))
        var b = ArrivalAnnouncer()
        XCTAssertNil(back(after: 12.7, &b))
    }

    /// Thirty seconds exactly is still the same visit, as it is for the tracker's memory of
    /// the controller, which forgets at 30 and not before. M28 flips the comparison.
    func testTheBoundaryIsThirtySeconds() {
        var a = ArrivalAnnouncer()
        XCTAssertNil(back(after: 30, &a))
        var b = ArrivalAnnouncer()
        XCTAssertEqual(back(after: 30.001, &b), dock)
    }

    /// One number for how long a dock is remembered (D39, D40). The app builds the
    /// announcer with no arguments, so this is the app's value too.
    func testTheQuietTimeIsTheTrackersMemory() {
        XCTAssertEqual(ArrivalAnnouncer().quiet, DockTracker().remember)
        XCTAssertEqual(ArrivalAnnouncer().quiet, 30)
    }

    /// Each absence is measured from its own leave. M29 keeps the first leave for ever, so
    /// a later ten-second reset reads as a long absence.
    func testEachAbsenceIsMeasuredFromItsOwnLeave() {
        var a = ArrivalAnnouncer()
        XCTAssertNil(back(after: 5, &a))
        XCTAssertNil(a.dockChanged(docked: false, name: dock, asleep: false, at: t0.addingTimeInterval(100)))
        XCTAssertNil(a.dockChanged(docked: true, name: dock, asleep: false, at: t0.addingTimeInterval(110)))
    }

    /// events.jsonl 2026-12-05T18:26:09Z: the dock back after 41 hours, plugged into a
    /// sleeping Mac; the wake was delivered 0.1 s after the attach. Announced at the wake
    /// (F9 review, 1). M30 forgets the held arrival.
    func testADockThatWakesTheMacIsAnnouncedAtTheWake() {
        var a = ArrivalAnnouncer()
        XCTAssertNil(a.dockChanged(docked: false, name: dock, asleep: false, at: t0))
        XCTAssertNil(a.dockChanged(docked: true, name: dock, asleep: true, at: t0.addingTimeInterval(148_712)))
        XCTAssertEqual(a.woke(docked: true, at: t0.addingTimeInterval(148_712.1)), dock)
        XCTAssertNil(a.woke(docked: true, at: t0.addingTimeInterval(148_713)), "once")
    }

    /// 2026-10-20: the dock arrived during sleep and the Mac did not wake for 18 minutes.
    /// Nobody was there; nothing is announced. M31 drops the limit.
    func testAnArrivalLongBeforeTheWakeIsNotAnnounced() {
        var a = ArrivalAnnouncer()
        XCTAssertNil(a.dockChanged(docked: false, name: dock, asleep: true, at: t0))
        XCTAssertNil(a.dockChanged(docked: true, name: dock, asleep: true, at: t0.addingTimeInterval(600)))
        XCTAssertNil(a.woke(docked: true, at: t0.addingTimeInterval(600 + 18 * 60)))
    }

    func testAHeldArrivalIsDroppedIfTheDockLeftAgainOrNeverQualified() {
        var a = ArrivalAnnouncer()
        XCTAssertNil(a.dockChanged(docked: true, name: dock, asleep: true, at: t0))
        XCTAssertNil(a.dockChanged(docked: false, name: dock, asleep: true, at: t0.addingTimeInterval(1)))
        XCTAssertNil(a.woke(docked: false, at: t0.addingTimeInterval(2)))
        // A quick reset while asleep is not held either.
        XCTAssertNil(a.dockChanged(docked: true, name: dock, asleep: true, at: t0.addingTimeInterval(5)))
        XCTAssertNil(a.woke(docked: true, at: t0.addingTimeInterval(5.1)))
    }

    /// The recorded evening of 2026-12-16 through the tracker and the announcer, driven as
    /// the app drives them: the pull at 02:04:59Z and the re-dock at 02:10:28Z (announced),
    /// then a reset of the kind RR4 records, 4.3 s, which is not. M27 fails here too.
    func testRecordedRedockIsAnnouncedOnceAndAResetIsNot() {
        let dockDevice = USBDeviceDescriptor(vendorID: 0x1532, productID: 0x122e, productName: dock, locationID: 0x02148000, registryID: 1)
        let hub = USBDeviceDescriptor(vendorID: 0x1d5c, productID: 0x5801, productName: "USB2.0 Hub", locationID: 0x02100000, registryID: 2)
        let drive = USBDeviceDescriptor(vendorID: 0x152d, productID: 0x0567, productName: "External USB 3.0", locationID: 0x02242000, registryID: 3)
        var tracker = DockTracker(identifiedBy: .usb)
        var announcer = ArrivalAnnouncer()
        _ = tracker.prime([USBEvent(kind: .attached, device: hub, initial: true),
                           USBEvent(kind: .attached, device: dockDevice, initial: true),
                           USBEvent(kind: .attached, device: drive, initial: true)], at: t0)
        var announced: [TimeInterval] = []
        func step(_ kind: USBEvent.Kind, _ d: USBDeviceDescriptor, _ at: TimeInterval) {
            let now = t0.addingTimeInterval(at)
            guard tracker.apply(USBEvent(kind: kind, device: d), at: now) else { return }
            if announcer.dockChanged(docked: tracker.state == .docked, name: d.productName ?? "", asleep: false, at: now) != nil { announced.append(at) }
        }
        step(.detached, hub, 179.192); step(.detached, dockDevice, 179.210); step(.detached, drive, 179.269)
        step(.attached, hub, 507.234); step(.attached, dockDevice, 508.167); step(.attached, drive, 523.470)
        XCTAssertEqual(announced, [508.167])
        step(.detached, dockDevice, 900); step(.attached, dockDevice, 904.3)
        XCTAssertEqual(announced, [508.167])
    }

    func testTheBannerNamesTheDockInPlainText() {
        XCTAssertEqual(ArrivalAnnouncer.title, "Dock connected")
        XCTAssertEqual(ArrivalAnnouncer.body(dockName: dock), "Thunderbolt 4 Dock is attached.")
        XCTAssertFalse(ArrivalAnnouncer.body(dockName: "Dock\u{202E}\n").contains("\n"))
    }
}
