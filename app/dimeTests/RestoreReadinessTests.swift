//
//  RestoreReadinessTests.swift
//  dimeTests
//

@testable import dime
import XCTest

// A restore matches rows by id against this store alone, so it must wait until iCloud has brought everything in.
final class RestoreReadinessTests: XCTestCase {
    /// Signed in, set up and quiet, with a store that an earlier launch already filled.
    private var settled: RestoreReadiness {
        RestoreReadiness(isSyncEnabled: true, isMirroring: true, importState: .imported, hasSetUpThisLaunch: true, isGateOpen: true)
    }

    func testRestoringIsAllowedOnceSyncHasSettled() {
        XCTAssertEqual(settled.answer, .ready, "CloudKit often runs no import when nothing changed")

        var fresh = RestoreReadiness(isSyncEnabled: true, isMirroring: true, importState: .incomplete, hasSetUpThisLaunch: true)
        XCTAssertEqual(fresh.answer, .waiting)
        fresh.hasImportedThisLaunch = true
        XCTAssertEqual(fresh.answer, .ready)
    }

    // Turning sync off doesn't make a half-filled store whole.
    func testTurningSyncOffDoesNotHideAnIncompleteStore() {
        func answer(_ state: RestoreReadiness.ImportState, syncEnabled: Bool) -> RestoreReadiness.Answer {
            RestoreReadiness(isSyncEnabled: syncEnabled, isMirroring: false, importState: state, isGateOpen: true).answer
        }
        XCTAssertEqual(answer(.incomplete, syncEnabled: false), .mayDuplicate)
        XCTAssertEqual(answer(.imported, syncEnabled: false), .ready)
        XCTAssertEqual(answer(.never, syncEnabled: false), .ready)

        // Sync on but paused, as when a different account is signed in. One that never synced has nothing on its way.
        XCTAssertEqual(answer(.incomplete, syncEnabled: true), .waiting)
        XCTAssertEqual(answer(.imported, syncEnabled: true), .waiting)
        XCTAssertEqual(answer(.never, syncEnabled: true), .ready)
    }

    // No import can come without an account, so waiting for one would never end.
    func testRestoringWarnsInsteadOfWaitingWhenSignedOut() {
        func answer(_ state: RestoreReadiness.ImportState) -> RestoreReadiness.Answer {
            RestoreReadiness(isSyncEnabled: true, isMirroring: false, hasNoAccount: true, importState: state, isGateOpen: true).answer
        }
        XCTAssertEqual(answer(.incomplete), .mayDuplicate)
        XCTAssertEqual(answer(.imported), .mayDuplicate)
        XCTAssertEqual(answer(.never), .ready)
    }

    // 3.2.4 and earlier kept only the last sync's date, and may see no import for weeks after updating.
    func testADeviceThatSyncedBeforeUpdatingCanRestore() {
        XCTAssertEqual(RestoreReadiness.ImportState.atLaunch(stored: nil, lastSynced: .now), .imported)
        XCTAssertEqual(RestoreReadiness.ImportState.atLaunch(stored: nil, lastSynced: nil), .never)
        XCTAssertEqual(RestoreReadiness.ImportState.atLaunch(stored: "incomplete", lastSynced: .now), .incomplete, "An account that went away still needs an import")
    }

    func testRestoringWaitsWhileTheStoreMayBeIncomplete() {
        func answer(_ change: (inout RestoreReadiness) -> Void) -> RestoreReadiness.Answer {
            var readiness = settled
            change(&readiness)
            return readiness.answer
        }
        XCTAssertEqual(answer { $0.hasImportedThisLaunch = true; $0.hasIncomingProblem = true }, .waiting)
        XCTAssertEqual(answer { $0.hasImportedThisLaunch = true; $0.isReceiving = true }, .waiting)
        XCTAssertEqual(answer { $0.importState = .incomplete }, .waiting, "The minute ran out on a store this account never filled")
        XCTAssertEqual(answer { $0.isGateOpen = false }, .waiting)
        XCTAssertEqual(answer { $0.hasSetUpThisLaunch = false }, .waiting)
    }
}
