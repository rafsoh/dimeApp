//
//  TabPagerTests.swift
//  dimeTests
//
//  Swiping between the iPhone's tabs: where a swipe lands, and that every way it can be interrupted leaves one page on
//  screen, the same one the tab bar shows.
//

@testable import dime
import XCTest

@MainActor
final class TabPagerTests: XCTestCase {
    private var window: UIWindow!
    private var pager: TabPagerController!
    private var contents: [UIViewController] = []
    private var opened: [String] = []
    private let width: CGFloat = 400

    override func setUp() async throws {
        try await super.setUp()
        try XCTSkipIf(UIAccessibility.isReduceMotionEnabled)
        contents = (0 ..< 4).map { _ in UIViewController() }
        let pages = zip(["Log", "Insights", "Budget", "Settings"], contents).map {
            TabPagerController.Page(id: $0, title: $0, image: nil, hasAddButton: $0 != "Settings", content: $1)
        }
        pager = TabPagerController(pages: pages, selected: "Log")
        opened = []
        pager.onSelect = { [weak self] in self?.opened.append($0) }
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        window = try UIWindow(windowScene: XCTUnwrap(scene))
        window.frame = CGRect(x: 0, y: 0, width: width, height: 800)
        window.rootViewController = pager
        window.isHidden = false
        window.layoutIfNeeded()
    }

    override func tearDown() async throws {
        window?.isHidden = true
        window = nil
        pager = nil
        try await super.tearDown()
    }

    /// A finger dragging by `pages` (1 is to the next tab) and letting go at `speed` points a second.
    private func swipe(_ pages: CGFloat, speed: CGFloat = 0, letsGo: Bool = true) {
        pager.handlePan(state: .began, translation: 0, velocity: 0)
        for step in 1 ... 5 {
            pager.handlePan(state: .changed, translation: -pages * width * CGFloat(step) / 5, velocity: 0)
        }
        if letsGo { pager.handlePan(state: .ended, translation: -pages * width, velocity: -speed) }
    }

    private func settle() async throws {
        for _ in 0 ..< 40 where pager.isMoving { try await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertFalse(pager.isMoving, "The swipe never ended")
    }

    private func assertShows(_ id: String, _ index: Int, line: UInt = #line) {
        XCTAssertEqual(pager.selectedPage, id, line: line)
        XCTAssertEqual(pager.selectedIndex, index, line: line)
        XCTAssertEqual(pager.offset, CGFloat(index), line: line)
        for (other, page) in contents.enumerated() {
            guard let view = page.viewIfLoaded, view.window != nil else {
                XCTAssertNotEqual(other, index, "The open tab isn't there", line: line)
                continue
            }
            let x = view.convert(view.bounds, to: window).minX
            if other == index {
                XCTAssertEqual(view.superview?.isHidden, false, "The open tab is hidden", line: line)
                XCTAssertEqual(x, 0, accuracy: 0.5, line: line)
            } else {
                // A page being made ready is drawn off screen for a moment.
                XCTAssertTrue(view.superview?.isHidden == true || abs(x) >= width - 0.5, "Page \(other) is on screen", line: line)
            }
        }
        let middle = CGPoint(x: width / 2, y: 400)
        XCTAssertTrue(window.hitTest(middle, with: nil)?.isDescendant(of: contents[index].view) == true, "Another tab gets the touches", line: line)
    }

    func testALongSwipeOpensTheNextTab() async throws {
        swipe(0.6)
        try await settle()
        assertShows("Insights", 1)
        XCTAssertEqual(opened, ["Insights"])
    }

    func testAShortSwipeGoesBack() async throws {
        swipe(0.2)
        try await settle()
        assertShows("Log", 0)
        XCTAssertEqual(opened, [])
    }

    func testAFlickOpensTheNextTabAndBack() async throws {
        swipe(0.1, speed: 900)
        try await settle()
        assertShows("Insights", 1)
        swipe(-0.1, speed: -900)
        try await settle()
        assertShows("Log", 0)
    }

    func testTheFirstAndLastTabsGoNoFurther() async throws {
        swipe(-0.5, speed: -900)
        try await settle()
        assertShows("Log", 0)
        pager.select("Settings")
        swipe(0.5, speed: 900)
        try await settle()
        assertShows("Settings", 3)
    }

    func testTwoQuickFlicksGoTwoTabsOn() async throws {
        swipe(0.1, speed: 900)
        XCTAssertTrue(pager.isMoving)
        swipe(0.1, speed: 900)
        for _ in 0 ..< 40 where pager.isMoving { try await Task.sleep(nanoseconds: 50_000_000) }
        assertShows("Budget", 2)
        XCTAssertEqual(opened, ["Insights", "Budget"])
    }

    func testAFingerCanTurnBackPastThePageItLeft() async throws {
        pager.select("Insights")
        pager.handlePan(state: .began, translation: 0, velocity: 0)
        pager.handlePan(state: .changed, translation: -100, velocity: 0)
        XCTAssertEqual(pager.offset, 1.25, accuracy: 0.01)
        pager.handlePan(state: .changed, translation: 300, velocity: 0)
        XCTAssertEqual(pager.offset, 0.25, accuracy: 0.01)
        pager.handlePan(state: .ended, translation: 300, velocity: 0)
        try await settle()
        assertShows("Log", 0)
    }

    func testTappingATabMidSwipeWins() async throws {
        swipe(0.5, letsGo: false)
        pager.select("Settings")
        assertShows("Settings", 3)
        pager.handlePan(state: .ended, translation: -200, velocity: -900)
        try await settle()
        assertShows("Settings", 3)
    }

    func testTurningTheScreenMidSwipeKeepsThePage() async throws {
        swipe(0.5, letsGo: false)
        window.frame.size = CGSize(width: 800, height: 500)
        window.layoutIfNeeded()
        XCTAssertFalse(pager.isMoving)
        XCTAssertEqual(pager.offset, 0)
        assertShows("Log", 0)
        XCTAssertEqual(contents[0].view.bounds.width, 800)
        pager.handlePan(state: .began, translation: 0, velocity: 0)
        pager.handlePan(state: .changed, translation: -200, velocity: 0)
        XCTAssertEqual(contents[1].view.convert(CGPoint.zero, to: window).x, 600, accuracy: 0.5)
    }

    func testACancelledTouchGoesBack() async throws {
        swipe(0.4, letsGo: false)
        pager.handlePan(state: .cancelled, translation: -0.4 * width, velocity: -900)
        try await settle()
        assertShows("Log", 0)
    }

    func testManySwipesInARow() async throws {
        for _ in 0 ..< 5 {
            swipe(0.6)
            try await settle()
            assertShows("Insights", 1)
            swipe(-0.6)
            try await settle()
            assertShows("Log", 0)
        }
    }

    func testAPageHearsItOpenedOnceItIsStill() async throws {
        let heard = NSMutableArray()
        let token = NotificationCenter.default.addObserver(forName: .tabOpened, object: nil, queue: nil) { heard.add($0.object as? String ?? "") }
        defer { NotificationCenter.default.removeObserver(token) }
        swipe(0.6)
        XCTAssertEqual(heard as? [String], [])
        try await settle()
        XCTAssertEqual(heard as? [String], ["Insights"])
        swipe(0.1)
        try await settle()
        pager.select("Log")
        XCTAssertEqual(heard as? [String], ["Insights", "Log"])
    }

    func testTheSpringNeverRunsPastItsPage() {
        let spring = PagerSpring(start: 0.4, target: 1, velocity: 50, startTime: 0)
        for step in 0 ... 120 {
            XCTAssertLessThanOrEqual(spring.position(at: Double(step) / 120), 1.0001)
        }
        XCTAssertLessThan(spring.duration(within: 0.001), 0.5)
    }

    func testFlickingBackTheOtherWayStays() {
        XCTAssertEqual(PagerLanding.page(home: 1, from: 1, to: 1.4, velocity: -3, isFlick: true, count: 4, width: 400), 1)
        XCTAssertEqual(PagerLanding.page(home: 1, from: 1, to: 1.4, velocity: 3, isFlick: true, count: 4, width: 400), 2)
        XCTAssertEqual(PagerLanding.page(home: 3, from: 3, to: 3, velocity: 3, isFlick: true, count: 4, width: 400), 3)
    }

    func testASlowSwipeOnAWidePageNeedsLessDistance() {
        let width: CGFloat = 951
        XCTAssertEqual(PagerLanding.page(home: 0, from: 0, to: 210 / width, velocity: 0, isFlick: false, count: 4, width: width), 1)
        XCTAssertEqual(PagerLanding.page(home: 0, from: 0, to: 150 / width, velocity: 0, isFlick: false, count: 4, width: width), 0)
        XCTAssertEqual(PagerLanding.page(home: 1, from: 1, to: 1 - 210 / width, velocity: 0, isFlick: false, count: 4, width: width), 0)
        XCTAssertEqual(PagerLanding.page(home: 1, from: 1, to: 1 - 150 / width, velocity: 0, isFlick: false, count: 4, width: width), 1)
    }

    func testAPullOnATransactionIsItsOwn() {
        for speed: CGFloat in [40, 150, 350] {
            XCTAssertFalse(RowSwipeIntent.isForTabs(speed: speed, room: 300, width: 400))
        }
    }

    func testAFlickOrAnEdgeSwipeOnATransactionIsForTheTabs() {
        XCTAssertTrue(RowSwipeIntent.isForTabs(speed: 700, room: 300, width: 400))
        // In from the edge, however slowly.
        XCTAssertTrue(RowSwipeIntent.isForTabs(speed: 100, room: 392, width: 400))
        // With no room left to pull the row.
        XCTAssertTrue(RowSwipeIntent.isForTabs(speed: 250, room: 100, width: 400))
    }

    func testAFlickThatStartedSlowlyStillIsForTheTabs() {
        XCTAssertTrue(RowSwipeIntent.wasForTabs(speed: 1200, lasted: 0.12))
        XCTAssertFalse(RowSwipeIntent.wasForTabs(speed: 1200, lasted: 0.6), "A long pull that ends quickly is a delete")
        XCTAssertFalse(RowSwipeIntent.wasForTabs(speed: 200, lasted: 0.12))
    }
}
