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
}
