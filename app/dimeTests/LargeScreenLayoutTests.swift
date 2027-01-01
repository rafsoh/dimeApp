//
//  LargeScreenLayoutTests.swift
//  dimeTests
//
//  Which windows get the wide layout: the iPad either way up, the unfolded Duo only on its side.
//

@testable import dime
import XCTest

final class LargeScreenLayoutTests: XCTestCase {
    func testTheUnfoldedDuoUprightKeepsTheIPhoneLayout() {
        let layout = LargeScreenLayout(windowWidth: 760, windowHeight: 1000, isRegularWidth: true, isPhone: true, usesVerticalBar: false)

        XCTAssertFalse(layout.isLarge)
        XCTAssertNil(layout.detailPaneWidth)
    }

    func testTheUnfoldedDuoOnItsSideGetsTheWideLayout() {
        let layout = LargeScreenLayout(windowWidth: 1000, windowHeight: 760, isRegularWidth: true, isPhone: true, usesVerticalBar: true)

        XCTAssertTrue(layout.isLarge)
        XCTAssertNil(layout.sidebar)
    }

    func testTheIPadGetsTheWideLayoutEitherWayUp() {
        let portrait = LargeScreenLayout(windowWidth: 834, windowHeight: 1210, isRegularWidth: true, isPhone: false, usesVerticalBar: false)
        let landscape = LargeScreenLayout(windowWidth: 1210, windowHeight: 834, isRegularWidth: true, isPhone: false, usesVerticalBar: false)

        XCTAssertTrue(portrait.isLarge)
        XCTAssertEqual(portrait.sidebar, .rail)
        XCTAssertTrue(landscape.isLarge)
        XCTAssertEqual(landscape.sidebar, .full)
    }
}
