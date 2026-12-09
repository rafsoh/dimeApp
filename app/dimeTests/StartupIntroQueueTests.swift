//
//  StartupIntroQueueTests.swift
//  dimeTests
//

@testable import dime
import XCTest

final class StartupIntroQueueTests: XCTestCase {
    private let releases = [WhatsNewRelease(version: "3.0.1", features: [])]

    @MainActor
    func testOnlyOneIntroIsTakenPerLaunch() {
        let firstLaunch = StartupIntroQueue()
        XCTAssertEqual(next(firstLaunch)?.id, "accounts")
        XCTAssertNil(next(firstLaunch, accountsSeen: true))

        let secondLaunch = StartupIntroQueue()
        XCTAssertEqual(next(secondLaunch, accountsSeen: true)?.id, "autoCategorise")
        XCTAssertNil(next(secondLaunch, accountsSeen: true, autoCategoriseSeen: true))

        let thirdLaunch = StartupIntroQueue()
        guard case .whatsNew(let selectedReleases)? = next(thirdLaunch, accountsSeen: true, autoCategoriseSeen: true) else {
            return XCTFail("Expected release notes after both feature intros.")
        }
        XCTAssertEqual(selectedReleases, releases)
    }

    @MainActor
    func testAccountsStartsWith31AndRemainsEligibleLater() {
        XCTAssertEqual(next(StartupIntroQueue(), appVersion: "3.0.10")?.id, "whatsNew")
        XCTAssertEqual(next(StartupIntroQueue(), appVersion: "3.1")?.id, "accounts")
        XCTAssertEqual(next(StartupIntroQueue(), appVersion: "3.10")?.id, "accounts")
    }

    @MainActor
    func testAutoCategoriseRequires311AndSupportedDevice() {
        XCTAssertEqual(next(StartupIntroQueue(), appVersion: "3.1", accountsSeen: true)?.id, "whatsNew")
        XCTAssertEqual(next(StartupIntroQueue(), appVersion: "3.1.2", accountsSeen: true)?.id, "whatsNew")
        XCTAssertEqual(next(StartupIntroQueue(), accountsSeen: true, supportsAutoCategorise: false)?.id, "whatsNew")
    }

    @MainActor
    func testOnboardingUsesTheLaunchSlot() {
        let queue = StartupIntroQueue()
        queue.skipForOnboarding()
        XCTAssertNil(next(queue, accountsSeen: true))
    }

    @MainActor
    func testEmptyQueueLeavesTheSlotAvailable() {
        let queue = StartupIntroQueue()
        XCTAssertNil(queue.takeNext(
            appVersion: "3.1.1", accountsSeen: true, autoCategoriseSeen: true,
            supportsAutoCategorise: true, savingsSeen: true, unseenReleases: []
        ))
        XCTAssertEqual(next(queue, accountsSeen: true)?.id, "autoCategorise")
    }

    @MainActor
    func testSavingsStartsWith32AfterAccounts() {
        XCTAssertEqual(next(StartupIntroQueue(), appVersion: "3.1.4", accountsSeen: true)?.id, "whatsNew")
        XCTAssertEqual(next(StartupIntroQueue(), appVersion: "3.2", accountsSeen: true)?.id, "savings")
        XCTAssertEqual(next(StartupIntroQueue(), appVersion: "3.2.1", accountsSeen: true)?.id, "savings")
        XCTAssertEqual(next(StartupIntroQueue(), appVersion: "3.2")?.id, "accounts")
        XCTAssertEqual(next(StartupIntroQueue(), appVersion: "3.2", accountsSeen: true, savingsSeen: true)?.id, "whatsNew")
    }

    @MainActor
    private func next(
        _ queue: StartupIntroQueue,
        appVersion: String = "3.1.1",
        accountsSeen: Bool = false,
        autoCategoriseSeen: Bool = false,
        supportsAutoCategorise: Bool = true,
        savingsSeen: Bool = false
    ) -> StartupIntro? {
        queue.takeNext(
            appVersion: appVersion,
            accountsSeen: accountsSeen,
            autoCategoriseSeen: autoCategoriseSeen,
            supportsAutoCategorise: supportsAutoCategorise,
            savingsSeen: savingsSeen,
            unseenReleases: releases
        )
    }
}
