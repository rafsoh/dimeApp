//
//  GlassPopoverMenuTests.swift
//  dimeTests
//

@testable import dime
import SwiftUI
import XCTest

/// The popover library places a menu from the first size it reports, so that has to be the final one.
@MainActor
final class GlassPopoverMenuTests: XCTestCase {
    private func firstSize(rows count: Int) -> CGSize {
        let menu = GlassPopoverMenu {
            ForEach(0 ..< count, id: \.self) { index in
                GlassPopoverRow(verbatim: "Account \(index)") {}
            }
        }
        return UIHostingController(rootView: menu).sizeThatFits(in: UIScreen.main.bounds.size)
    }

    func testALongMenuIsCappedFromTheFirstLayout() {
        XCTAssertEqual(firstSize(rows: 40).height, GlassPopoverMenu<EmptyView>.maximumHeight, accuracy: 1)
    }

    func testAShortMenuIsAsTallAsItsRows() {
        let two = firstSize(rows: 2)
        let three = firstSize(rows: 3)
        XCTAssertGreaterThanOrEqual(three.height - two.height, 44)
        XCTAssertLessThan(three.height, GlassPopoverMenu<EmptyView>.maximumHeight)
    }

    func testALongMenuIsAsWideAsAShortOne() {
        XCTAssertEqual(firstSize(rows: 9).width, firstSize(rows: 40).width, accuracy: 20)
    }
}
