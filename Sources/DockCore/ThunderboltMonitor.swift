// Created: 2026-12-27 11:25 -06:00 · Edited: 2026-12-27 11:50 -06:00
// F1b-T3 — Thunderbolt switches arriving and leaving, straight from IOKit, no polling (FR2 as
// amended by D43, NFR1, NFR2). The twin of USBMonitor.

import Foundation
import IOKit

public enum ThunderboltMonitorError: Error, Equatable {
    case notificationPort
    case matching(kern_return_t)
}

/// Delivers a `ThunderboltEvent` for every `IOThunderboltSwitch` that appears or terminates:
/// the dock, and the Mac's own ports, which the tracker ignores. On `start()` it delivers one
/// `.attached` with `initial` set per switch already present. Events arrive on the run loop
/// given at init (main by default).
public final class ThunderboltMonitor {
    public typealias Handler = (ThunderboltEvent) -> Void

    private let handler: Handler
    private let runLoop: CFRunLoop
    private var port: IONotificationPortRef?
    private var addedIterator: io_iterator_t = 0
    private var removedIterator: io_iterator_t = 0
    /// Nodes by registry entry ID: a terminating switch may already have lost its properties.
    private var known: [UInt64: ThunderboltNode] = [:]

    public init(runLoop: CFRunLoop = CFRunLoopGetMain(), handler: @escaping Handler) {
        self.runLoop = runLoop
        self.handler = handler
    }

    deinit { stop() }

    public func start() throws {
        guard port == nil else { return }
        guard let port = IONotificationPortCreate(kIOMainPortDefault) else {
            throw ThunderboltMonitorError.notificationPort
        }
        self.port = port
        let source = IONotificationPortGetRunLoopSource(port).takeUnretainedValue()
        CFRunLoopAddSource(runLoop, source, .commonModes)   // as USBMonitor: serviced under an open menu

        let refcon = Unmanaged.passUnretained(self).toOpaque()
        // The class is matched by its base name; the dock's own is a subclass (IOThunderboltSwitchIntelJHL8440).
        var kr = IOServiceAddMatchingNotification(
            port, kIOFirstMatchNotification, IOServiceMatching("IOThunderboltSwitch"),
            { refcon, iterator in
                guard let refcon else { return }
                Unmanaged<ThunderboltMonitor>.fromOpaque(refcon).takeUnretainedValue().drain(iterator, kind: .attached)
            }, refcon, &addedIterator)
        guard kr == KERN_SUCCESS else { stop(); throw ThunderboltMonitorError.matching(kr) }
        drain(addedIterator, kind: .attached, initial: true)

        kr = IOServiceAddMatchingNotification(
            port, kIOTerminatedNotification, IOServiceMatching("IOThunderboltSwitch"),
            { refcon, iterator in
                guard let refcon else { return }
                Unmanaged<ThunderboltMonitor>.fromOpaque(refcon).takeUnretainedValue().drain(iterator, kind: .detached)
            }, refcon, &removedIterator)
        guard kr == KERN_SUCCESS else { stop(); throw ThunderboltMonitorError.matching(kr) }
        drain(removedIterator, kind: .detached)
    }

    public func stop() {
        if addedIterator != 0 { IOObjectRelease(addedIterator); addedIterator = 0 }
        if removedIterator != 0 { IOObjectRelease(removedIterator); removedIterator = 0 }
        if let port {
            let source = IONotificationPortGetRunLoopSource(port).takeUnretainedValue()
            CFRunLoopRemoveSource(runLoop, source, .commonModes)
            IONotificationPortDestroy(port)
            self.port = nil
        }
    }

    private func drain(_ iterator: io_iterator_t, kind: ThunderboltEvent.Kind, initial: Bool = false) {
        var service = IOIteratorNext(iterator)
        while service != 0 {
            defer { IOObjectRelease(service); service = IOIteratorNext(iterator) }
            var entryID: UInt64 = 0
            IORegistryEntryGetRegistryEntryID(service, &entryID)
            switch kind {
            case .attached:
                let node = Self.describe(service, registryID: entryID)
                known[entryID] = node
                handler(ThunderboltEvent(kind: .attached, node: node, initial: initial))
            case .detached:
                let node = known.removeValue(forKey: entryID) ?? Self.describe(service, registryID: entryID)
                handler(ThunderboltEvent(kind: .detached, node: node))
            }
        }
    }

    private static func describe(_ service: io_service_t, registryID: UInt64) -> ThunderboltNode {
        func property(_ key: String) -> AnyObject? {
            IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
        }
        func number(_ key: String) -> NSNumber? { property(key) as? NSNumber }
        return ThunderboltNode(
            vendorID: number("Device Vendor ID")?.intValue ?? 0,
            modelID: number("Device Model ID")?.intValue ?? 0,
            name: property("Device Model Name") as? String,
            uid: number("UID")?.uint64Value ?? 0,
            registryID: registryID,
            controller: controller(of: service))
    }

    /// Walks the parents in the service plane to the Mac port the switch hangs off (`acio2`).
    private static func controller(of service: io_service_t) -> UInt8? {
        var current = service
        IOObjectRetain(current)
        for _ in 0..<32 {   // the dock's switch is eight entries below its port
            var parent: io_registry_entry_t = 0
            let kr = IORegistryEntryGetParentEntry(current, kIOServicePlane, &parent)
            IOObjectRelease(current)
            guard kr == KERN_SUCCESS else { return nil }
            var name = [CChar](repeating: 0, count: 128)
            IORegistryEntryGetName(parent, &name)
            if let c = ThunderboltNode.controller(fromPortName: String(cString: name)) {
                IOObjectRelease(parent)
                return c
            }
            current = parent
        }
        IOObjectRelease(current)
        return nil
    }
}
