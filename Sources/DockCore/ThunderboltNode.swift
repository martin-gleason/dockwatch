// Created: 2026-12-27 10:40 -06:00 · Edited: 2026-12-27 10:40 -06:00
// F1b-T2 — what DockCore knows about one Thunderbolt switch (the dock, or a Mac port). Plain data; no IOKit here.

public struct ThunderboltNode: Equatable, Hashable {
    /// "Device Vendor ID" and "Device Model ID" of the IOThunderboltSwitch.
    public let vendorID: Int
    public let modelID: Int
    public let name: String?
    /// The switch's "UID": the same across replugs, unlike the registry ID.
    public let uid: UInt64
    public let registryID: UInt64
    /// The Mac port the node is on, as the top byte of a USB location: the `2` of `acio2`,
    /// whose USB devices enumerate under `0x02……`. Nil when the registry walk did not find it.
    public let controller: UInt8?

    public init(vendorID: Int, modelID: Int, name: String?, uid: UInt64, registryID: UInt64, controller: UInt8?) {
        self.vendorID = vendorID
        self.modelID = modelID
        self.name = name
        self.uid = uid
        self.registryID = registryID
        self.controller = controller
    }

    /// `acio2` → 2. The registry names the Mac's Thunderbolt ports `acio0`, `acio1`, … and the
    /// USB controller paired with each `usb-drd0`, `usb-drd1`, … (read on the M1 Max, 2026-12-27).
    public static func controller(fromPortName name: String) -> UInt8? {
        guard name.hasPrefix("acio") else { return nil }
        return UInt8(name.dropFirst(4).prefix { $0.isNumber })
    }
}

public struct ThunderboltEvent: Equatable {
    public enum Kind: String { case attached, detached }
    public let kind: Kind
    public let node: ThunderboltNode
    /// True for nodes already present when the monitor started.
    public let initial: Bool

    public init(kind: Kind, node: ThunderboltNode, initial: Bool = false) {
        self.kind = kind
        self.node = node
        self.initial = initial
    }
}
