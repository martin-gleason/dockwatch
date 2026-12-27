// Created: 2026-12-27 10:50 -06:00 · Edited: 2026-12-27 10:50 -06:00
import XCTest
@testable import DockCore

/// F1b, D43 — the dock is its Thunderbolt node. The USB lines are the installed app's own
/// (events.jsonl, 2026-12-26T17:42:29Z): the whole tree left in 50 ms, the USB 3 side came
/// back within seconds, and the USB 2 side, with the device the app then called "the dock",
/// did not come back for 22 hours.
final class ThunderboltDockTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_798_300_000)
    private let node = ThunderboltNode(vendorID: 0x1532, modelID: 0x122E, name: "Thunderbolt 4 Dock", uid: 0x8087A781C9203800, registryID: 0x64B26, controller: 2)

    /// The tree as launched on 2026-12-26 09:25:27, in the log's order.
    static let tree: [(vendor: Int, product: Int, location: UInt32, name: String)] = [
        (0x152d, 0x0567, 0x02242000, "External USB 3.0"),
        (0x0bda, 0x8153, 0x02245000, "USB 10_100_1000 LAN"),
        (0x1532, 0x0f21, 0x02146000, "RAZER THUNDERBOLT 4 DOCK CHROMA"),
        (0x1532, 0x0f30, 0x02240000, "USB3.0 Hub"),
        (0x1532, 0x122e, 0x02148000, "Thunderbolt 4 Dock"),
        (0x239a, 0x8029, 0x02111000, "T1000_E_BOOT"),
        (0x05ac, 0x0503, 0x02120000, "Apple Watch Magnetic Charging Cable"),
        (0x8087, 0x0b40, 0x02200000, "USB3.0 Hub"),
        (0x1532, 0x0f2f, 0x02140000, "USB2.0 Hub"),
        (0x0bda, 0x5408, 0x02110000, "USB2.1 Hub"),
        (0x1d5c, 0x5801, 0x02100000, "USB2.0 Hub"),
    ]
    /// What returned at 11:42:32–11:42:58: the USB 3 side only.
    static let returned: [UInt32] = [0x02200000, 0x02240000, 0x02245000, 0x02242000]
    static let drive: UInt32 = 0x02242000

    private func device(_ i: Int, generation: Int = 0) -> USBDeviceDescriptor {
        let d = Self.tree[i]
        return USBDeviceDescriptor(vendorID: d.vendor, productID: d.product, productName: d.name, locationID: d.location, registryID: UInt64(1000 * (generation + 1) + i))
    }
    private var all: [USBDeviceDescriptor] { Self.tree.indices.map { device($0) } }
    private func usb3Back() -> [USBDeviceDescriptor] {
        Self.returned.map { loc in device(Self.tree.firstIndex { $0.location == loc }!, generation: 1) }
    }

    /// Runs the day through a tracker and a hold policy, as the app wires them. Returns the
    /// hold after each step that the log has a time for.
    private func theDay(identifiedBy: DockTracker.Identification, nodeBlinks: Bool = false) -> (tracker: DockTracker, heldAfterLoss: Bool, heldAtNight: Bool, driveIsDocksAtNight: Bool) {
        var tracker = DockTracker(identifiedBy: identifiedBy)
        var policy = HoldPolicy(toggle: true, docked: false)
        func feed(_ changed: Bool) { if changed { _ = policy.apply(.dockChanged(tracker.state == .docked)) } }
        feed(tracker.apply(ThunderboltEvent(kind: .attached, node: node, initial: true), at: t0))
        for d in all { feed(tracker.apply(USBEvent(kind: .attached, device: d, initial: true), at: t0)) }
        XCTAssertTrue(policy.shouldHold, "held at launch")
        // 11:42:29 — everything leaves.
        let loss = t0.addingTimeInterval(8222)
        if nodeBlinks { feed(tracker.apply(ThunderboltEvent(kind: .detached, node: node), at: loss)) }
        for d in all { feed(tracker.apply(USBEvent(kind: .detached, device: d), at: loss)) }
        // 11:42:32 onward — the USB 3 side returns; the node too, if it had left.
        let back = loss.addingTimeInterval(3.4)
        if nodeBlinks {
            let again = ThunderboltNode(vendorID: node.vendorID, modelID: node.modelID, name: node.name, uid: node.uid, registryID: node.registryID + 1, controller: 2)
            feed(tracker.apply(ThunderboltEvent(kind: .attached, node: again), at: back))
        }
        for d in usb3Back() { feed(tracker.apply(USBEvent(kind: .attached, device: d), at: back)) }
        let heldAfterLoss = policy.shouldHold
        // 23:23:29 — eleven and a half hours on, the USB 3 side drops; the volumes follow 1.6 s later.
        let night = loss.addingTimeInterval(11.7 * 3600)
        for d in usb3Back() { feed(tracker.apply(USBEvent(kind: .detached, device: d), at: night)) }
        let heldAtNight = policy.shouldHold
        let drive = tracker.isOnDock(usbLocationID: Self.drive, at: night.addingTimeInterval(1.6))
        return (tracker, heldAfterLoss, heldAtNight, drive)
    }

    /// FR5, D43, M32: the USB 2 side gone for good, and the Mac stays held.
    func testHoldSurvivesTheUSB2SideLeaving() {
        let r = theDay(identifiedBy: .thunderbolt)
        XCTAssertEqual(r.tracker.state, .docked)
        XCTAssertTrue(r.heldAfterLoss, "the hold was released at 11:42:29 on 2026-12-26; it must not be")
        XCTAssertTrue(r.heldAtNight)
        XCTAssertTrue(r.driveIsDocksAtNight, "the volumes lost at 23:23 are the dock's (FR4)")
    }

    /// The same day if the node itself leaves for the 3.4 s of the reset: a gap, then held again
    /// with no USB `0x122E` in sight.
    func testHoldReturnsWhenTheNodeBlinks() {
        let r = theDay(identifiedBy: .thunderbolt, nodeBlinks: true)
        XCTAssertEqual(r.tracker.state, .docked)
        XCTAssertTrue(r.heldAfterLoss)
        XCTAssertTrue(r.heldAtNight)
        XCTAssertTrue(r.driveIsDocksAtNight)
    }

    /// The fallback is the old behaviour, defect included, and says so.
    func testTheUSBFallbackStillLosesTheHold() {
        let r = theDay(identifiedBy: .usb)
        XCTAssertEqual(r.tracker.state, .undocked)
        XCTAssertFalse(r.heldAfterLoss)
        XCTAssertFalse(r.heldAtNight)
        // The controller is still remembered while the USB 3 side sits on it, so the 23:23 loss
        // was marked the dock's in the log; it was the hold that was gone.
        XCTAssertTrue(r.driveIsDocksAtNight)
    }

    /// FR2, M34: a launch on 2026-12-27 09:55 — the node and the USB 3 side, no USB `0x122E`.
    func testLaunchWithoutTheUSBDockDeviceIsDocked() {
        var tracker = DockTracker()
        XCTAssertTrue(tracker.apply(ThunderboltEvent(kind: .attached, node: node, initial: true), at: t0))
        let batch = usb3Back().map { USBEvent(kind: .attached, device: $0, initial: true) }
        XCTAssertEqual(tracker.prime(batch, at: t0), [true, true, true, true])
        XCTAssertEqual(tracker.state, .docked)
        XCTAssertEqual(tracker.dockLocationID, 0x02000000)
        XCTAssertTrue(tracker.isOnDock(usbLocationID: Self.drive, at: t0), "the Dock Volumes menu was empty with three dock drives mounted")
    }

    /// RR20, M35: the dock's numbers on a USB device prove nothing by Thunderbolt.
    func testAUSBDeviceWithTheDocksNumbersIsNotTheDock() {
        let spoof = USBDeviceDescriptor(vendorID: 0x1532, productID: 0x122E, productName: "Thunderbolt 4 Dock", locationID: 0x01100000, registryID: 7)
        var tracker = DockTracker()
        XCTAssertFalse(tracker.apply(USBEvent(kind: .attached, device: spoof), at: t0))
        XCTAssertEqual(tracker.state, .undocked)
        XCTAssertFalse(tracker.isOnDock(spoof, at: t0))
        tracker.apply(ThunderboltEvent(kind: .attached, node: node), at: t0)
        XCTAssertFalse(tracker.isOnDock(spoof, at: t0), "on the Mac's second port, with the real dock on the third")
        XCTAssertEqual(tracker.dockLocationID, 0x02000000)
    }

    /// FR2, M33: vendor and model both. The Mac's own ports and another Razer device are not the dock.
    func testOnlyTheDocksNodeDocks() {
        var tracker = DockTracker()
        let macPort = ThunderboltNode(vendorID: 0x0001, modelID: 0x000F, name: "iOS", uid: 1, registryID: 1, controller: 2)
        let otherRazer = ThunderboltNode(vendorID: 0x1532, modelID: 0x0001, name: "Core X", uid: 2, registryID: 2, controller: 1)
        let otherVendor = ThunderboltNode(vendorID: 0x0002, modelID: 0x122E, name: "?", uid: 3, registryID: 3, controller: 1)
        for n in [macPort, otherRazer, otherVendor] {
            XCTAssertFalse(tracker.apply(ThunderboltEvent(kind: .attached, node: n), at: t0))
        }
        XCTAssertEqual(tracker.state, .undocked)
    }

    /// FR5, D39: a pull. The node goes, the children and volumes after it are still the dock's,
    /// and thirty seconds after the controller empties it is forgotten.
    func testAPullByThunderbolt() {
        var tracker = DockTracker()
        tracker.apply(ThunderboltEvent(kind: .attached, node: node), at: t0)
        for d in all { tracker.apply(USBEvent(kind: .attached, device: d), at: t0) }
        let pull = t0.addingTimeInterval(60)
        XCTAssertTrue(tracker.apply(ThunderboltEvent(kind: .detached, node: node), at: pull))
        XCTAssertEqual(tracker.state, .undocked)
        XCTAssertNil(tracker.dockLocationID)
        for d in all {
            XCTAssertTrue(tracker.isOnDock(d, at: pull), d.summary)
            XCTAssertFalse(tracker.apply(USBEvent(kind: .detached, device: d), at: pull))
        }
        XCTAssertTrue(tracker.isOnDock(usbLocationID: Self.drive, at: pull.addingTimeInterval(1.5)))
        XCTAssertFalse(tracker.isOnDock(usbLocationID: Self.drive, at: pull.addingTimeInterval(30)))
    }

    /// When the registry walk cannot name the port, the USB device's own location stands in.
    func testUnknownPortFallsBackToTheUSBDevicesLocation() {
        let blind = ThunderboltNode(vendorID: 0x1532, modelID: 0x122E, name: nil, uid: 9, registryID: 9, controller: nil)
        var tracker = DockTracker()
        XCTAssertTrue(tracker.apply(ThunderboltEvent(kind: .attached, node: blind), at: t0))
        XCTAssertNil(tracker.dockLocationID)
        tracker.apply(USBEvent(kind: .attached, device: device(4)), at: t0)
        XCTAssertEqual(tracker.dockLocationID, 0x02148000)
        XCTAssertTrue(tracker.isOnDock(usbLocationID: Self.drive, at: t0))
    }

    /// The port's name is where the controller byte comes from.
    func testControllerFromPortName() {
        XCTAssertEqual(ThunderboltNode.controller(fromPortName: "acio2"), 2)
        XCTAssertEqual(ThunderboltNode.controller(fromPortName: "acio0"), 0)
        XCTAssertNil(ThunderboltNode.controller(fromPortName: "usb-drd2"))
        XCTAssertNil(ThunderboltNode.controller(fromPortName: "acio"))
    }

    /// In the fallback a Thunderbolt event changes nothing.
    func testFallbackIgnoresNodes() {
        var tracker = DockTracker(identifiedBy: .usb)
        XCTAssertFalse(tracker.apply(ThunderboltEvent(kind: .attached, node: node), at: t0))
        XCTAssertEqual(tracker.state, .undocked)
    }
}
