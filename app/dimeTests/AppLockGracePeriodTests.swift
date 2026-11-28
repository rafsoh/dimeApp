//
//  AppLockGracePeriodTests.swift
//  dimeTests
//

@testable import dime
import XCTest

final class AppLockGracePeriodTests: XCTestCase {
    private let suiteName = "AppLockGracePeriodTests.\(UUID().uuidString)"

    override func tearDown() {
        UserDefaults.standard.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    @MainActor
    func testExistingSettingsLockImmediately() throws {
        let defaults = try makeDefaults()
        let lock = AppLockViewModel(defaults: defaults, now: { 100 })

        XCTAssertTrue(lock.isAppLockEnabled)
        XCTAssertEqual(lock.gracePeriod, .immediately)
        XCTAssertFalse(lock.isAppUnLocked)

        lock.sceneWillResignActive()
        lock.unlockAfterAuthentication()
        lock.sceneDidBecomeActive()
        XCTAssertTrue(lock.isAppUnLocked)

        lock.sceneWillResignActive()
        XCTAssertFalse(lock.isAppUnLocked)
    }

    @MainActor
    func testSwitchingAppsDoesNotExtendGracePeriod() throws {
        let defaults = try makeDefaults()
        var time: TimeInterval = 100
        let lock = AppLockViewModel(defaults: defaults, now: { time })
        lock.gracePeriod = .fiveMinutes
        lock.unlockAfterAuthentication()

        time = 200
        lock.sceneWillResignActive()
        lock.sceneDidEnterBackground()
        time = 399
        lock.sceneDidBecomeActive()
        XCTAssertTrue(lock.isAppUnLocked)

        lock.sceneWillResignActive()
        lock.sceneDidEnterBackground()
        time = 400
        lock.sceneDidBecomeActive()
        XCTAssertFalse(lock.isAppUnLocked)
    }

    @MainActor
    func testAuthenticatingAgainStartsANewPeriod() throws {
        let defaults = try makeDefaults()
        var time: TimeInterval = 100
        let lock = AppLockViewModel(defaults: defaults, now: { time })
        lock.gracePeriod = .oneMinute
        lock.unlockAfterAuthentication()

        time = 160
        lock.sceneWillResignActive()
        XCTAssertFalse(lock.isAppUnLocked)

        lock.unlockAfterAuthentication()
        lock.sceneDidBecomeActive()
        time = 219
        lock.sceneWillResignActive()
        lock.sceneDidBecomeActive()
        XCTAssertTrue(lock.isAppUnLocked)
    }

    @MainActor
    func testPeriodEndingInTheBackgroundLocksBeforeForeground() throws {
        let defaults = try makeDefaults()
        var time: TimeInterval = 100
        let lock = AppLockViewModel(defaults: defaults, now: { time })
        lock.gracePeriod = .oneMinute
        lock.unlockAfterAuthentication()

        time = 110
        lock.sceneWillResignActive()
        lock.sceneDidEnterBackground()
        XCTAssertTrue(lock.isAppUnLocked)

        time = 160
        lock.sceneWillEnterForeground()
        XCTAssertFalse(lock.isAppUnLocked)
    }

    @MainActor
    func testOnlyThePreferenceSurvivesRelaunch() throws {
        let defaults = try makeDefaults()
        let lock = AppLockViewModel(defaults: defaults, now: { 100 })
        lock.gracePeriod = .fifteenMinutes
        lock.unlockAfterAuthentication()

        let relaunched = AppLockViewModel(defaults: defaults, now: { 101 })
        relaunched.sceneDidBecomeActive()
        XCTAssertEqual(relaunched.gracePeriod, .fifteenMinutes)
        XCTAssertFalse(relaunched.isAppUnLocked)
    }

    private func makeDefaults() throws -> UserDefaults {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.set(true, forKey: "appLockEnabled")
        return defaults
    }
}
