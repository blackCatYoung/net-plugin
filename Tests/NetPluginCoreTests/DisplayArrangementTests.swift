import CoreGraphics
import XCTest
@testable import NetPluginCore

final class DisplayArrangementTests: XCTestCase {
    private func display(
        id: UInt32,
        builtin: Bool = false,
        serial: UInt32,
        origin: CGPoint,
        size: CGSize
    ) -> DisplayPlacement {
        DisplayPlacement(
            id: id,
            identity: DisplayIdentity(
                vendorNumber: builtin ? 1552 : 23139,
                modelNumber: builtin ? 41059 : 49974,
                serialNumber: serial
            ),
            isBuiltin: builtin,
            bounds: CGRect(origin: origin, size: size)
        )
    }

    private var builtin: DisplayPlacement {
        display(
            id: 1,
            builtin: true,
            serial: 100,
            origin: CGPoint(x: 0, y: 0),
            size: CGSize(width: 1470, height: 956)
        )
    }

    private var external: DisplayPlacement {
        display(
            id: 2,
            serial: 200,
            origin: CGPoint(x: -1470, y: 0),
            size: CGSize(width: 2560, height: 1440)
        )
    }

    func testPrefersExternalDisplayWhenBuiltinIsMain() {
        XCTAssertEqual(
            DisplayArrangement.preferredExternalID(among: [builtin, external]),
            2
        )
    }

    func testKeepsExternalDisplayThatIsAlreadyMain() {
        let mainExternal = display(
            id: 2,
            serial: 200,
            origin: .zero,
            size: CGSize(width: 2560, height: 1440)
        )
        let builtin = display(
            id: 1,
            builtin: true,
            serial: 100,
            origin: CGPoint(x: 2560, y: 0),
            size: CGSize(width: 1470, height: 956)
        )
        XCTAssertEqual(
            DisplayArrangement.preferredExternalID(among: [mainExternal, builtin]),
            2
        )
    }

    func testReturnsNilWhenOnlyBuiltinDisplayExists() {
        XCTAssertNil(DisplayArrangement.preferredExternalID(among: [builtin]))
    }

    func testOriginsPlaceTargetAtZeroAndKeepRelativeArrangement() {
        let origins = DisplayArrangement.originsPlacingMain(2, among: [builtin, external])

        XCTAssertEqual(origins[2], .zero)
        XCTAssertEqual(origins[1], CGPoint(x: 1470, y: 0))
    }

    func testSnapshotRoundTripsThroughJSON() throws {
        let snapshot = DisplayArrangement.snapshot(from: [builtin, external])
        let data = try JSONEncoder().encode(snapshot)
        let decoded = try JSONDecoder().decode(DisplayArrangementSnapshot.self, from: data)

        XCTAssertEqual(decoded, snapshot)
        XCTAssertEqual(decoded.origin(for: builtin.identity), .zero)
        XCTAssertEqual(decoded.origin(for: external.identity), CGPoint(x: -1470, y: 0))
    }

    func testRestoreUsesSavedOriginsWhenAllDisplaysArePresent() {
        let snapshot = DisplayArrangement.snapshot(from: [builtin, external])
        let movedExternal = display(
            id: 2,
            serial: 200,
            origin: .zero,
            size: CGSize(width: 2560, height: 1440)
        )
        let movedBuiltin = display(
            id: 1,
            builtin: true,
            serial: 100,
            origin: CGPoint(x: 2560, y: 0),
            size: CGSize(width: 1470, height: 956)
        )

        let plan = DisplayArrangement.restorePlan(
            snapshot: snapshot,
            displays: [movedBuiltin, movedExternal],
            fallbackMainID: 1
        )

        XCTAssertEqual(plan?[1], .zero)
        XCTAssertEqual(plan?[2], CGPoint(x: -1470, y: 0))
    }

    func testRestoreFallsBackToBuiltinWhenOldMainIsGone() {
        let snapshot = DisplayArrangement.snapshot(from: [builtin, external])
        let detachedBuiltin = display(
            id: 1,
            builtin: true,
            serial: 100,
            origin: CGPoint(x: 2560, y: 0),
            size: CGSize(width: 1470, height: 956)
        )

        let plan = DisplayArrangement.restorePlan(
            snapshot: snapshot,
            displays: [detachedBuiltin],
            fallbackMainID: 1
        )

        XCTAssertEqual(plan?[1], .zero)
    }

    func testRestoreReturnsNilWithoutDisplays() {
        let snapshot = DisplayArrangement.snapshot(from: [builtin, external])
        XCTAssertNil(
            DisplayArrangement.restorePlan(
                snapshot: snapshot,
                displays: [],
                fallbackMainID: 1
            )
        )
    }
}
