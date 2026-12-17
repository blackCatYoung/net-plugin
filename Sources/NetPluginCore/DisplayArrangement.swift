import CoreGraphics
import Foundation

/// A stable identity for a display, so a saved arrangement still matches after
/// the display IDs assigned by macOS change between launches.
public struct DisplayIdentity: Hashable, Codable, Sendable {
    public let vendorNumber: UInt32
    public let modelNumber: UInt32
    public let serialNumber: UInt32

    public init(vendorNumber: UInt32, modelNumber: UInt32, serialNumber: UInt32) {
        self.vendorNumber = vendorNumber
        self.modelNumber = modelNumber
        self.serialNumber = serialNumber
    }

    public var key: String {
        "\(vendorNumber)-\(modelNumber)-\(serialNumber)"
    }
}

public struct DisplayPoint: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    public var cgPoint: CGPoint {
        CGPoint(x: x, y: y)
    }
}

public struct DisplayPlacement: Equatable, Sendable {
    public let id: UInt32
    public let identity: DisplayIdentity
    public let isBuiltin: Bool
    public let bounds: CGRect

    public init(
        id: UInt32,
        identity: DisplayIdentity,
        isBuiltin: Bool,
        bounds: CGRect
    ) {
        self.id = id
        self.identity = identity
        self.isBuiltin = isBuiltin
        self.bounds = bounds
    }

    public var origin: CGPoint {
        bounds.origin
    }

    /// The display whose global origin is (0, 0) is the main display.
    public var isMain: Bool {
        origin == .zero
    }

    public var area: CGFloat {
        bounds.width * bounds.height
    }
}

public struct DisplayArrangementSnapshot: Codable, Equatable, Sendable {
    /// Display identity key -> global origin.
    public var origins: [String: DisplayPoint]

    public init(origins: [String: DisplayPoint]) {
        self.origins = origins
    }

    public func origin(for identity: DisplayIdentity) -> CGPoint? {
        origins[identity.key]?.cgPoint
    }
}

public enum DisplayArrangement {
    /// Picks the external display that should become main.
    ///
    /// If an external display is already main it is kept, which makes enabling
    /// home mode idempotent. Otherwise the largest external display wins.
    public static func preferredExternalID(among displays: [DisplayPlacement]) -> UInt32? {
        let externals = displays.filter { !$0.isBuiltin }
        guard !externals.isEmpty else { return nil }
        if let main = externals.first(where: \.isMain) {
            return main.id
        }
        return externals.max { $0.area < $1.area }?.id
    }

    /// Returns the origins that move `displayID` to (0, 0), keeping the
    /// current relative arrangement of every display.
    public static func originsPlacingMain(
        _ displayID: UInt32,
        among displays: [DisplayPlacement]
    ) -> [UInt32: CGPoint] {
        guard let target = displays.first(where: { $0.id == displayID }) else {
            return [:]
        }

        let dx = target.origin.x
        let dy = target.origin.y

        var result: [UInt32: CGPoint] = [:]
        for display in displays {
            result[display.id] = CGPoint(
                x: display.origin.x - dx,
                y: display.origin.y - dy
            )
        }
        return result
    }

    public static func snapshot(from displays: [DisplayPlacement]) -> DisplayArrangementSnapshot {
        var origins: [String: DisplayPoint] = [:]
        for display in displays {
            origins[display.identity.key] = DisplayPoint(
                x: Double(display.origin.x),
                y: Double(display.origin.y)
            )
        }
        return DisplayArrangementSnapshot(origins: origins)
    }

    /// Builds a restore plan from a saved snapshot.
    ///
    /// If every current display has a saved origin and the old main display is
    /// still present, the exact saved arrangement is used. If the old main
    /// display is gone (for example the laptop was undocked), the current
    /// relative arrangement is kept and `fallbackMainID` is moved to (0, 0).
    public static func restorePlan(
        snapshot: DisplayArrangementSnapshot,
        displays: [DisplayPlacement],
        fallbackMainID: UInt32
    ) -> [UInt32: CGPoint]? {
        guard !displays.isEmpty else { return nil }

        let saved = displays.compactMap { display -> (UInt32, CGPoint)? in
            guard let origin = snapshot.origin(for: display.identity) else { return nil }
            return (display.id, origin)
        }

        let oldMainIsPresent = saved.contains { $0.1 == .zero }
        if oldMainIsPresent && saved.count == displays.count {
            return Dictionary(uniqueKeysWithValues: saved)
        }

        if displays.contains(where: { $0.id == fallbackMainID }) {
            return originsPlacingMain(fallbackMainID, among: displays)
        }

        if let builtin = displays.first(where: \.isBuiltin) {
            return originsPlacingMain(builtin.id, among: displays)
        }

        return nil
    }
}
