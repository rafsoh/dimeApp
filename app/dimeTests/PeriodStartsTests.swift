//
//  PeriodStartsTests.swift
//  dimeTests
//
//  Which start of week and month wins when two devices disagree.
//

@testable import dime
import XCTest

final class PeriodStartsTests: XCTestCase {
    private typealias Choice = PeriodStarts.Choice
    private let suite = "PeriodStartsTests"
    private var defaults: UserDefaults!

    override func setUpWithError() throws {
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
    }

    func testAnUntouchedDeviceSendsNothingAndTakesTheOthersChoice() {
        for value in [nil, 0, 1] as [Int?] {
            defaults.set(value, forKey: "firstDayOfMonth")
            let here = PeriodStarts.choice(.month, in: defaults)
            XCTAssertNil(here)
            XCTAssertEqual(PeriodStarts.step(here: here, iCloud: nil), .nothing)
            XCTAssertEqual(PeriodStarts.step(here: here, iCloud: Choice(value: 25, chosenAt: 2)), .adopt(Choice(value: 25, chosenAt: 2)))
        }
    }

    func testAChoiceMadeBeforeSyncingIsSentButLosesToADatedOne() {
        defaults.set(25, forKey: "firstDayOfMonth")
        let here = PeriodStarts.choice(.month, in: defaults)
        XCTAssertEqual(here, Choice(value: 25, chosenAt: PeriodStarts.undated))
        XCTAssertEqual(PeriodStarts.step(here: here, iCloud: nil), .publish(Choice(value: 25, chosenAt: PeriodStarts.undated)))
        // The Mac's undated choice is older than the iPhone's.
        XCTAssertEqual(PeriodStarts.step(here: here, iCloud: Choice(value: 10, chosenAt: 1)), .publish(Choice(value: 25, chosenAt: PeriodStarts.undated)))
        XCTAssertEqual(PeriodStarts.step(here: here, iCloud: Choice(value: 10, chosenAt: 1000)), .adopt(Choice(value: 10, chosenAt: 1000)))
    }

    func testNothingInICloudNeverClearsAChoice() {
        let here = Choice(value: 7, chosenAt: 50)
        XCTAssertEqual(PeriodStarts.step(here: here, iCloud: nil), .publish(here))
    }

    func testTheLatestChoiceWinsAndDevicesAgreeAfterwards() {
        let older = Choice(value: 5, chosenAt: 100), newer = Choice(value: 20, chosenAt: 200)
        XCTAssertEqual(PeriodStarts.step(here: older, iCloud: newer), .adopt(newer))
        XCTAssertEqual(PeriodStarts.step(here: newer, iCloud: older), .publish(newer))
        XCTAssertEqual(PeriodStarts.step(here: newer, iCloud: newer), .nothing)
        // Same date: both keep what iCloud has.
        let same = Choice(value: 6, chosenAt: 100)
        XCTAssertEqual(PeriodStarts.step(here: older, iCloud: same), .adopt(same))

        PeriodStarts.keep(newer, for: .month, in: defaults)
        XCTAssertEqual(PeriodStarts.choice(.month, in: defaults), newer)
    }

    func testChoosingTheFirstIsAChoice() {
        XCTAssertEqual(PeriodStarts.store(1, for: .month, in: defaults, now: Date(timeIntervalSince1970: 500)), Choice(value: 1, chosenAt: 500))
        XCTAssertEqual(PeriodStarts.choice(.month, in: defaults), Choice(value: 1, chosenAt: 500))
    }

    func testAChoiceIsNewerThanTheLastEvenWithASlowClock() {
        PeriodStarts.keep(Choice(value: 3, chosenAt: 1000), for: .week, in: defaults)
        XCTAssertEqual(PeriodStarts.store(4, for: .week, in: defaults, now: Date(timeIntervalSince1970: 900)), Choice(value: 4, chosenAt: 1001))
    }

    func testBadValuesAreIgnored() {
        XCTAssertNil(PeriodStarts.store(29, for: .month, in: defaults))
        XCTAssertNil(PeriodStarts.store(8, for: .week, in: defaults))
        XCTAssertNil(defaults.object(forKey: "firstDayOfMonth"))
        XCTAssertNil(PeriodStarts.decode(5, for: .month))
        let bad: [[String: Any]?] = [nil, ["value": 0, "at": 10.0], ["value": 30, "at": 10.0], ["value": 5], ["value": 5, "at": -1.0]]
        for stored in bad {
            XCTAssertNil(PeriodStarts.decode(stored, for: .month))
        }
        let lastDay = Choice(value: 31, chosenAt: 10)
        XCTAssertEqual(PeriodStarts.decode(PeriodStarts.encode(lastDay), for: .month), lastDay)
        XCTAssertNil(PeriodStarts.decode(PeriodStarts.encode(lastDay), for: .week))
    }
}
