//
//  DataIntegrityLogTests.swift
//  dimeTests
//

import CloudKit
@testable import dime
import XCTest

final class DataIntegrityLogTests: XCTestCase {
    func testPartialFailuresReportTheirDistinctRecordCodes() {
        let partial = NSError(domain: CKError.errorDomain, code: CKError.Code.partialFailure.rawValue, userInfo: [
            CKPartialErrorsByItemIDKey: [
                "a": NSError(domain: CKError.errorDomain, code: CKError.Code.zoneNotFound.rawValue),
                "b": NSError(domain: CKError.errorDomain, code: CKError.Code.serverRecordChanged.rawValue),
                "c": NSError(domain: CKError.errorDomain, code: CKError.Code.zoneNotFound.rawValue)
            ]
        ])
        let wrapped = NSError(domain: NSCocoaErrorDomain, code: 134_400, userInfo: [NSUnderlyingErrorKey: partial])

        let codes = [CKError.Code.serverRecordChanged.rawValue, CKError.Code.zoneNotFound.rawValue].sorted().map(String.init).joined(separator: "_")
        XCTAssertEqual(DataIntegrityLog.partialErrorCodes(in: wrapped), codes)
        XCTAssertEqual(DataIntegrityLog.safeToken(codes), codes)
        XCTAssertEqual(DataIntegrityLog.partialErrorCodes(in: NSError(domain: NSCocoaErrorDomain, code: 134_419)), "")
    }

    func testPartialFailuresInsideAZoneReportTheRecordCodes() {
        let zone = NSError(domain: CKError.errorDomain, code: CKError.Code.partialFailure.rawValue, userInfo: [
            CKPartialErrorsByItemIDKey: ["record": NSError(domain: CKError.errorDomain, code: CKError.Code.quotaExceeded.rawValue)]
        ])
        let partial = NSError(domain: CKError.errorDomain, code: CKError.Code.partialFailure.rawValue, userInfo: [
            CKPartialErrorsByItemIDKey: ["zone": zone]
        ])

        XCTAssertEqual(DataIntegrityLog.partialErrorCodes(in: partial), String(CKError.Code.quotaExceeded.rawValue))

        // Only CloudKit's own code 2 is left out.
        let posix = NSError(domain: CKError.errorDomain, code: CKError.Code.partialFailure.rawValue, userInfo: [
            CKPartialErrorsByItemIDKey: ["record": NSError(domain: NSPOSIXErrorDomain, code: 2)]
        ])
        XCTAssertEqual(DataIntegrityLog.partialErrorCodes(in: posix), "2")
    }

    func testFailedReadsAreCapturedOnceThenThinnedToBreadcrumbs() {
        XCTAssertEqual(DataIntegrityLog.readFailureReport(occurrence: 1, capturedSoFar: 0), .capture)
        XCTAssertEqual(DataIntegrityLog.readFailureReport(occurrence: 2, capturedSoFar: 1), .breadcrumb(occurrence: 2))
        XCTAssertEqual(DataIntegrityLog.readFailureReport(occurrence: 3, capturedSoFar: 1), .skip)
        XCTAssertEqual(DataIntegrityLog.readFailureReport(occurrence: 9, capturedSoFar: 1), .skip)
        XCTAssertEqual(DataIntegrityLog.readFailureReport(occurrence: 10, capturedSoFar: 1), .breadcrumb(occurrence: 10))
        XCTAssertEqual(DataIntegrityLog.readFailureReport(occurrence: 20, capturedSoFar: 1), .skip)
        XCTAssertEqual(DataIntegrityLog.readFailureReport(occurrence: 100, capturedSoFar: 1), .breadcrumb(occurrence: 100))
        XCTAssertEqual(DataIntegrityLog.readFailureReport(occurrence: 1000, capturedSoFar: 1), .breadcrumb(occurrence: 1000))
    }

    func testFailedReadsStopCapturingAtTheLaunchCap() {
        let cap = DataIntegrityLog.maximumCapturedReadFailuresPerLaunch
        XCTAssertEqual(DataIntegrityLog.readFailureReport(occurrence: 1, capturedSoFar: cap - 1), .capture)
        XCTAssertEqual(DataIntegrityLog.readFailureReport(occurrence: 1, capturedSoFar: cap), .breadcrumb(occurrence: 1))
    }

    func testReadFailureSiteNamesTheTypeAndFunction() {
        XCTAssertEqual(DataIntegrityLog.siteToken(file: "dime/DataController.swift", function: "results(for:in:file:function:)"), "DataController.results")
        XCTAssertEqual(DataIntegrityLog.siteToken(file: "ExpenditureWidget/BudgetWidget.swift", function: "transferCounterpart"), "BudgetWidget.transferCounterpart")
        XCTAssertEqual(DataIntegrityLog.siteToken(file: "Accounts.swift", function: "accountKeys(in:)"), "Accounts.accountKeys")
    }

    // MARK: Upload backlog

    func testAFullICloudNeedsAttentionAtOnce() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var backlog = UploadBacklog()
        backlog.changeSaved(at: start)
        backlog.exportFailed(at: start.addingTimeInterval(5), failure: "CKErrorDomain:2", quotaExceeded: true, network: false)

        XCTAssertTrue(backlog.needsAttention(now: start.addingTimeInterval(10)))
        XCTAssertTrue(backlog.shouldAlert(now: start.addingTimeInterval(10)))
    }

    func testCloudKitRetryingAtLaunchCountsAsWaiting() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var backlog = UploadBacklog()
        backlog.exportFailed(at: start, failure: "CKErrorDomain:25", quotaExceeded: true, network: false)

        XCTAssertEqual(backlog.pendingSince, start)
    }

    func testFailingExportsWaitADayAndSilenceWaitsThree() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var silent = UploadBacklog()
        silent.changeSaved(at: start)
        XCTAssertFalse(silent.needsAttention(now: start.addingTimeInterval(UploadBacklog.failingDelay + 60)))
        XCTAssertTrue(silent.needsAttention(now: start.addingTimeInterval(UploadBacklog.silentDelay)))

        var failing = silent
        failing.exportFailed(at: start.addingTimeInterval(60), failure: "NSCocoaErrorDomain:134407", quotaExceeded: false, network: false)
        XCTAssertFalse(failing.needsAttention(now: start.addingTimeInterval(3600)))
        XCTAssertTrue(failing.needsAttention(now: start.addingTimeInterval(UploadBacklog.failingDelay)))
    }

    func testBeingOfflineIsNotAStall() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var backlog = UploadBacklog()
        backlog.changeSaved(at: start)
        backlog.exportFailed(at: start, failure: "CKErrorDomain:3", quotaExceeded: false, network: true)

        XCTAssertFalse(backlog.needsAttention(now: start.addingTimeInterval(UploadBacklog.silentDelay * 2)))

        // Full iCloud wins over a network error in the same partial failure.
        backlog.exportFailed(at: start, failure: "CKErrorDomain:2", quotaExceeded: true, network: true)
        XCTAssertTrue(backlog.needsAttention(now: start))
    }

    func testASuccessfulExportClearsOnlyWhatItCovered() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var backlog = UploadBacklog()
        backlog.changeSaved(at: start)
        backlog.exportFailed(at: start.addingTimeInterval(1), failure: "CKErrorDomain:2", quotaExceeded: true, network: false)

        // A change saved while the export ran may not be in it.
        backlog.changeSaved(at: start.addingTimeInterval(20))
        backlog.exportSucceeded(startedAt: start.addingTimeInterval(10))
        XCTAssertEqual(backlog.pendingSince, start.addingTimeInterval(10))
        XCTAssertFalse(backlog.isQuotaExceeded)
        XCTAssertNil(backlog.lastFailure)

        backlog.exportSucceeded(startedAt: start.addingTimeInterval(30))
        XCTAssertNil(backlog.pendingSince)
        XCTAssertFalse(backlog.needsAttention(now: start.addingTimeInterval(UploadBacklog.silentDelay * 2)))
    }

    func testTheAlertComesBackWeeklyWhileItLasts() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var backlog = UploadBacklog()
        backlog.exportFailed(at: start, failure: "CKErrorDomain:25", quotaExceeded: true, network: false)
        backlog.lastAlerted = start

        XCTAssertTrue(backlog.needsAttention(now: start.addingTimeInterval(86_400)))
        XCTAssertFalse(backlog.shouldAlert(now: start.addingTimeInterval(86_400)))
        XCTAssertTrue(backlog.shouldAlert(now: start.addingTimeInterval(UploadBacklog.reminderInterval)))
    }

    func testABacklogFromAnOlderBuildStillDecodes() throws {
        var backlog = UploadBacklog()
        backlog.changeSaved(at: Date(timeIntervalSince1970: 1_800_000_000))
        let data = try JSONEncoder().encode(backlog)
        XCTAssertEqual(try JSONDecoder().decode(UploadBacklog.self, from: data), backlog)
    }

    // Without its own fingerprint, every integrity event shared one stack-based group (DIME-IOS-2J).
    func testEventsWithoutAFingerprintAreGroupedByMessage() {
        let loss = DataIntegrityLog.defaultFingerprint(message: "Store emptied unexpectedly", domain: nil, code: nil)
        let stall = DataIntegrityLog.defaultFingerprint(message: "iCloud uploads stalled", domain: nil, code: nil)
        XCTAssertNotEqual(loss, stall)
        XCTAssertEqual(
            DataIntegrityLog.defaultFingerprint(message: "Backup failed", domain: "NSCocoaErrorDomain", code: 640),
            ["data-integrity", "Backup failed", "NSCocoaErrorDomain", "640"]
        )
    }

    func testWidgetsRefreshJustAfterTheNextMidnight() {
        let calendar = Calendar.current
        let evening = calendar.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 23, minute: 50))!
        let refresh = DataController.nextWidgetRefresh(after: evening)
        XCTAssertEqual(calendar.component(.day, from: refresh), 1)
        XCTAssertEqual(calendar.component(.month, from: refresh), 12)
        XCTAssertEqual(calendar.component(.hour, from: refresh), 0)
        XCTAssertLessThan(refresh.timeIntervalSince(evening), 15 * 60)
    }

    func testEventContextDoesNotUseSentrysTypeKey() {
        XCTAssertEqual(DataIntegrityLog.eventContextKey("type"), "eventType")
        XCTAssertEqual(DataIntegrityLog.eventContextKey("domain"), "domain")
    }

    func testNoICloudAccountAtTheLastCheckPausesMirroring() {
        let defaults = UserDefaults(suiteName: "group.com.rafaelsoh.dime")
        let key = DataController.lastICloudAccountStatusKey
        let saved = defaults?.object(forKey: key)
        defer { defaults?.set(saved, forKey: key) }

        defaults?.removeObject(forKey: key)
        XCTAssertFalse(DataController.lastKnownICloudAccountIsUnavailable, "Never asked: mirror as before")

        for status in [CKAccountStatus.noAccount, .restricted] {
            defaults?.set(status.rawValue, forKey: key)
            XCTAssertTrue(DataController.lastKnownICloudAccountIsUnavailable)
        }

        for status in [CKAccountStatus.available, .couldNotDetermine, .temporarilyUnavailable] {
            defaults?.set(status.rawValue, forKey: key)
            XCTAssertFalse(DataController.lastKnownICloudAccountIsUnavailable)
        }
    }

    func testOutOfSpaceIsFoundAnywhereInTheErrorChain() {
        // DIME-IOS-J arrived as SQLite's own error; Core Data saves usually wrap it.
        XCTAssertTrue(DataIntegrityLog.isOutOfSpace(NSError(domain: "NSSQLiteErrorDomain", code: 13)))

        let wrapped = NSError(domain: NSCocoaErrorDomain, code: 134_030, userInfo: [
            NSUnderlyingErrorKey: NSError(domain: "NSSQLiteErrorDomain", code: 13)
        ])
        XCTAssertTrue(DataIntegrityLog.isOutOfSpace(wrapped))

        let codeInUserInfo = NSError(domain: NSCocoaErrorDomain, code: 134_030, userInfo: ["NSSQLiteErrorDomain": NSNumber(value: 13)])
        XCTAssertTrue(DataIntegrityLog.isOutOfSpace(codeInUserInfo))

        XCTAssertTrue(DataIntegrityLog.isOutOfSpace(NSError(domain: NSCocoaErrorDomain, code: NSFileWriteOutOfSpaceError)))
        XCTAssertTrue(DataIntegrityLog.isOutOfSpace(NSError(domain: NSCocoaErrorDomain, code: 512, userInfo: [
            NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC))
        ])))

        XCTAssertFalse(DataIntegrityLog.isOutOfSpace(NSError(domain: "NSSQLiteErrorDomain", code: 5)))
        XCTAssertFalse(DataIntegrityLog.isOutOfSpace(NSError(domain: NSCocoaErrorDomain, code: 134_110)))
    }

    // DIME-IOS-8Y, 8Z, 90 and 91: every read failed with Core Data's unknown read error for two seconds as a Mac woke.
    func testTransientReadFailuresAreToldApartFromLastingOnes() {
        XCTAssertTrue(DataIntegrityLog.isTransientReadFailure(NSError(domain: NSCocoaErrorDomain, code: NSFileReadUnknownError)))
        XCTAssertTrue(DataIntegrityLog.isTransientReadFailure(NSError(domain: "NSSQLiteErrorDomain", code: 5)))
        // SQLITE_IOERR_READ is an extended code of SQLITE_IOERR.
        XCTAssertTrue(DataIntegrityLog.isTransientReadFailure(NSError(domain: "NSSQLiteErrorDomain", code: 266)))
        XCTAssertTrue(DataIntegrityLog.isTransientReadFailure(NSError(domain: NSCocoaErrorDomain, code: 134_060, userInfo: ["NSSQLiteErrorDomain": NSNumber(value: 23)])))
        XCTAssertTrue(DataIntegrityLog.isTransientReadFailure(NSError(domain: NSCocoaErrorDomain, code: 134_060, userInfo: [
            NSUnderlyingErrorKey: NSError(domain: NSCocoaErrorDomain, code: NSFileReadUnknownError)
        ])))

        XCTAssertFalse(DataIntegrityLog.isTransientReadFailure(NSError(domain: "NSSQLiteErrorDomain", code: 11)))
        XCTAssertFalse(DataIntegrityLog.isTransientReadFailure(NSError(domain: NSCocoaErrorDomain, code: 134_110)))
        // Full storage isn't fixed by trying again a moment later.
        XCTAssertFalse(DataIntegrityLog.isTransientReadFailure(NSError(domain: NSCocoaErrorDomain, code: NSFileReadUnknownError, userInfo: [
            NSUnderlyingErrorKey: NSError(domain: "NSSQLiteErrorDomain", code: 13)
        ])))
    }

    func testATransientReadFailureIsTriedOnceMore() throws {
        let context = DataController.shared.container.viewContext
        var attempts = 0

        let value = try context.retryingTransientReadFailure(entity: "Transaction", operation: "fetch") { () throws -> Int in
            attempts += 1
            if attempts == 1 {
                throw NSError(domain: NSCocoaErrorDomain, code: NSFileReadUnknownError)
            }
            return 7
        }

        XCTAssertEqual(value, 7)
        XCTAssertEqual(attempts, 2)

        attempts = 0
        XCTAssertThrowsError(try context.retryingTransientReadFailure(entity: "Transaction", operation: "fetch") { () throws -> Int in
            attempts += 1
            throw NSError(domain: NSCocoaErrorDomain, code: 134_110)
        })
        XCTAssertEqual(attempts, 1, "A lasting failure isn't tried again")
    }

    func testExceptionReasonsLoseTheRecordTheyDescribe() {
        // The shape of a reason Sentry received, cut off partway through the note as Sentry cuts it.
        let reason = """
        Illegal attempt to establish a relationship 'category' between objects in different contexts (source = <Transaction: 0x13b6f53b0> (entity: Transaction; id: 0xbdaf0d9217c9db13 <x-coredata://0472793F-6BEC-42E7-B004-43A646564D0F/Transaction/p5>; data: {
            amount = 40;
            currencyCode = CHF;
            note = "Sta
        """

        let redacted = DataIntegrityLog.redactedExceptionReason(reason)

        XCTAssertTrue(redacted.hasPrefix("Illegal attempt to establish a relationship 'category' between objects in different contexts"))
        XCTAssertFalse(redacted.contains("40"))
        XCTAssertFalse(redacted.contains("CHF"))
        XCTAssertFalse(redacted.contains("Sta"))
        XCTAssertFalse(redacted.contains("0472793F"))

        let quoted = DataIntegrityLog.redactedExceptionReason(#"Unacceptable value "Rent for March" for key note"#)
        XCTAssertFalse(quoted.contains("Rent"))
        XCTAssertTrue(quoted.contains("for key note"))

        XCTAssertEqual(
            DataIntegrityLog.redactedExceptionReason("*** -[__NSArray0 objectAtIndex:]: index 0 beyond bounds for empty array"),
            "*** -[__NSArray0 objectAtIndex:]: index 0 beyond bounds for empty array"
        )
    }

    func testFailureSummaryKeepsDomainsAndCodesOnly() {
        let underlying = NSError(
            domain: CKError.errorDomain,
            code: CKError.Code.quotaExceeded.rawValue,
            userInfo: [NSLocalizedDescriptionKey: "Coffee 4.50"]
        )
        let error = NSError(
            domain: NSCocoaErrorDomain,
            code: 134_100,
            userInfo: [
                NSLocalizedDescriptionKey: "Rent note for March",
                NSUnderlyingErrorKey: underlying,
                CKPartialErrorsByItemIDKey: [
                    "record": NSError(domain: "PartialDomain", code: 99, userInfo: [
                        NSLocalizedDescriptionKey: "Groceries 12.40"
                    ])
                ]
            ]
        )

        let summary = DataIntegrityLog.failureSummary(for: error)

        XCTAssertEqual(summary.domain, NSCocoaErrorDomain)
        XCTAssertEqual(summary.code, 134_100)
        XCTAssertTrue(summary.chain.contains("\(NSCocoaErrorDomain):134100"))
        XCTAssertTrue(summary.chain.contains("\(CKError.errorDomain):\(CKError.Code.quotaExceeded.rawValue)"))
        XCTAssertTrue(summary.chain.contains("PartialDomain:99"))
        XCTAssertFalse(summary.chain.contains("Coffee"))
        XCTAssertFalse(summary.chain.contains("4.50"))
        XCTAssertFalse(summary.chain.contains("Rent"))
        XCTAssertFalse(summary.chain.contains("March"))
        XCTAssertFalse(summary.chain.contains("Groceries"))
        XCTAssertFalse(summary.chain.contains("12.40"))
    }

    func testFailureSummaryRedactsDomainsThatLookLikeUserText() {
        let error = NSError(domain: "Spent 12.50 on coffee", code: 3, userInfo: nil)
        let summary = DataIntegrityLog.failureSummary(for: error)

        XCTAssertEqual(summary.domain, "redacted")
        XCTAssertEqual(summary.chain, "redacted:3")
        XCTAssertFalse(summary.chain.contains("coffee"))
        XCTAssertFalse(summary.chain.contains("12.50"))
    }

    // MARK: Main-thread activity

    func testMainThreadActivityNotesWorkWhileItRunsAndPutsBackWhatItInterrupted() {
        XCTAssertTrue(Thread.isMainThread)
        let before = MainThreadActivity.snapshot()

        MainThreadActivity.run("fetch", entity: "Transaction", file: "dime/LogView.swift", function: "body") {
            let outer = MainThreadActivity.snapshot()
            XCTAssertEqual(outer.operation, "fetch")
            XCTAssertEqual(outer.entity, "Transaction")
            XCTAssertEqual(outer.function, "body")
            XCTAssertNotNil(outer.since)

            MainThreadActivity.run("count", entity: "Category", file: "dime/BudgetView.swift", function: "load()") {
                XCTAssertEqual(MainThreadActivity.snapshot().operation, "count")
                XCTAssertEqual(MainThreadActivity.snapshot().entity, "Category")
            }

            XCTAssertEqual(MainThreadActivity.snapshot().operation, "fetch")
            XCTAssertEqual(MainThreadActivity.snapshot().entity, "Transaction")
        }

        XCTAssertEqual(MainThreadActivity.snapshot().operation, before.operation)
        XCTAssertEqual(MainThreadActivity.snapshot().entity, before.entity)
    }

    // Opening the store reports a slow open only if nothing paused it or sent the app away meanwhile (DIME-IOS-6H).
    func testMainThreadActivityTellsAnInterruptedSpanFromAnUnbrokenOne() {
        MainThreadActivity.setInBackground(false)
        let start = ProcessInfo.processInfo.systemUptime + 0.001
        Thread.sleep(forTimeInterval: 0.01)
        XCTAssertFalse(MainThreadActivity.wasInterrupted(since: start))

        MainThreadActivity.processPaused()
        XCTAssertTrue(MainThreadActivity.wasInterrupted(since: start))

        MainThreadActivity.setInBackground(true)
        XCTAssertTrue(MainThreadActivity.wasInterrupted(since: ProcessInfo.processInfo.systemUptime + 60), "still in the background")

        MainThreadActivity.setInBackground(false)
        XCTAssertTrue(MainThreadActivity.wasInterrupted(since: start), "came back during the span")
        XCTAssertFalse(MainThreadActivity.wasInterrupted(since: ProcessInfo.processInfo.systemUptime + 60))
    }

    func testMainThreadActivityLeavesWorkOffTheMainThreadOut() {
        let done = expectation(description: "background work ran")
        DispatchQueue.global().async {
            let result = MainThreadActivity.run("save", entity: nil, file: "dime/DataController.swift", function: "save()") {
                MainThreadActivity.snapshot().operation
            }
            XCTAssertNotEqual(result, "save")
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
    }

    func testMainThreadActivityRethrows() {
        struct Failure: Error {}
        XCTAssertThrowsError(try MainThreadActivity.run("save", entity: nil, file: "f", function: "g") { throw Failure() })
        XCTAssertNotEqual(MainThreadActivity.snapshot().operation, "save")
    }

    func testMainThreadActivityTracksCloudKitEventsInFlight() {
        let importID = UUID()
        let exportID = UUID()
        MainThreadActivity.cloudKitEventStarted(importID, type: "import")
        MainThreadActivity.cloudKitEventStarted(exportID, type: "export")
        XCTAssertEqual(MainThreadActivity.snapshot().cloudKit, ["export", "import"])

        MainThreadActivity.cloudKitEventFinished(importID)
        XCTAssertEqual(MainThreadActivity.snapshot().cloudKit, ["export"])
        MainThreadActivity.cloudKitEventFinished(exportID)
        XCTAssertEqual(MainThreadActivity.snapshot().cloudKit, [])
    }

    func testHangTagsFallBackWhenTheReportLacksAField() {
        let tags = HangWatchdog.tags(from: ["runLoop": "asleep", "paused": "false", "operation": "fetch:Transaction"])
        XCTAssertEqual(tags["hang.runloop"], "asleep")
        XCTAssertEqual(tags["hang.paused"], "false")
        XCTAssertEqual(tags["hang.operation"], "fetch:Transaction")
        XCTAssertEqual(tags["hang.cloudkit"], "none")
        XCTAssertEqual(tags["hang.screen"], "unknown")
        XCTAssertEqual(Set(tags.keys), Set(HangWatchdog.tagKeys))
    }
}
