//
//  StartupIntroQueueTests.swift
//  dimeTests
//

@testable import dime
import UIKit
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

// The restore offer's alert in the ContentView of the app these tests run in.
@MainActor
final class RestoreOfferAlertTests: XCTestCase {
    private let offerTitle = NSLocalizedString("Some of your data may be missing", comment: "")

    private var root: UIViewController? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first { $0.windowLevel == .normal && !$0.isHidden }?
            .rootViewController
    }

    private var shownAlert: UIAlertController? {
        var controller = root
        while let presented = controller?.presentedViewController {
            if let alert = presented as? UIAlertController, !alert.isBeingDismissed { return alert }
            controller = presented
        }
        return nil
    }

    private func wait(upTo seconds: TimeInterval = 10, until condition: () -> Bool) async {
        let end = Date.now.addingTimeInterval(seconds)
        while !condition(), Date.now < end {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
    }

    private func freeRoot() async throws -> UIViewController {
        await wait { root?.viewIfLoaded?.window != nil }
        let root = try XCTUnwrap(root)
        await clear()
        return root
    }

    private func clear() async {
        BackupManager.shared.suggestedRestore = nil
        DataController.shared.syncStatus.uploadAlert = nil
        await wait(upTo: 3) { shownAlert == nil }
        if let root, root.presentedViewController != nil {
            root.dismiss(animated: false)
            await wait(upTo: 3) { root.presentedViewController == nil }
        }
    }

    private func offerRestore() {
        let backup = BackupSummary(url: URL(fileURLWithPath: "/tmp/backup-1700000000-40.json"), createdAt: Date(timeIntervalSince1970: 1_700_000_000), transactionCount: 40)
        BackupManager.shared.suggestedRestore = BackupManager.SuggestedRestore(backup: backup, currentTransactionCount: 2)
    }

    // Another alert chained on the same view kept this one from ever showing (DIME-IOS-76).
    func testTheRestoreOfferIsShown() async throws {
        _ = try await freeRoot()
        offerRestore()
        await wait { shownAlert != nil }
        XCTAssertEqual(shownAlert?.title, offerTitle)
        await clear()
    }

    func testTheUploadAlertIsStillShownAfterTheOffer() async throws {
        _ = try await freeRoot()
        offerRestore()
        DataController.shared.syncStatus.uploadAlert = CloudSyncStatus.UploadAlert(pendingSince: .now, isQuotaExceeded: true)
        await wait { shownAlert != nil }
        XCTAssertEqual(shownAlert?.title, offerTitle)

        BackupManager.shared.suggestedRestore = nil
        let uploadTitle = NSLocalizedString("Your iCloud storage is full", comment: "")
        await wait { shownAlert?.title == uploadTitle }
        XCTAssertEqual(shownAlert?.title, uploadTitle)
        await clear()
    }

    // iOS drops an alert asked for over a sheet, such as a startup intro.
    func testTheRestoreOfferWaitsForASheetToClose() async throws {
        let root = try await freeRoot()
        // Offered first, as at launch from a widget's link.
        offerRestore()
        root.present(UIViewController(), animated: false)
        await wait { root.presentedViewController != nil }

        try await Task.sleep(nanoseconds: 2_500_000_000)
        XCTAssertNil(shownAlert)
        XCTAssertNotNil(BackupManager.shared.suggestedRestore)

        root.dismiss(animated: false)
        await wait { shownAlert != nil }
        XCTAssertEqual(shownAlert?.title, offerTitle)
        await clear()
    }
}
