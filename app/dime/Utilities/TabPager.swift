//
//  TabPager.swift
//  dime
//
//  The iPhone's tabs, switched by tapping them or by swiping sideways anywhere on the page.
//
//  Every page is kept ready, and a swipe lines them up on one long track and moves only the track's layer. No page is
//  opened, laid out or put away while the finger is down, so there's nothing to drop a frame over, and the glide once
//  it lets go runs in the render server, where a busy main thread can't make it stutter.
//

import Combine
import SwiftUI
import UIKit

// MARK: - The settle

/// The rest of a swipe once the finger lets go: a critically damped spring, in pages, that starts at the finger's
/// speed and never runs past its page. Core Animation plays the same curve, so this says where the pages are on
/// screen when a finger catches them on the way.
struct PagerSpring: Equatable {
    /// Within 1% of the page in about 0.3 seconds.
    static let omega: Double = 22

    let start: CGFloat
    let target: CGFloat
    /// Pages per second at the start.
    let velocity: CGFloat
    let startTime: CFTimeInterval

    init(start: CGFloat, target: CGFloat, velocity: CGFloat, startTime: CFTimeInterval) {
        self.start = start
        self.target = target
        self.startTime = startTime
        // Any faster towards the page and it would run past it.
        let limit = CGFloat(Self.omega) * abs(target - start)
        self.velocity = target >= start ? min(velocity, limit) : max(velocity, -limit)
    }

    func position(at time: CFTimeInterval) -> CGFloat {
        guard time > startTime else { return start }
        let elapsed = time - startTime
        let distance = Double(start - target)
        return target + CGFloat((distance + (Double(velocity) + Self.omega * distance) * elapsed) * exp(-Self.omega * elapsed))
    }

    /// How long until it's within `tolerance` pages for good, to the nearest 120th of a second.
    func duration(within tolerance: CGFloat) -> CFTimeInterval {
        let step = 1.0 / 120
        var elapsed = step
        while elapsed < 1, abs(position(at: startTime + elapsed) - target) > tolerance { elapsed += step }
        return elapsed
    }
}

enum PagerLanding {
    /// Where a swipe lands. Offsets are in pages and `velocity` in pages per second. `home` is the page it left, or was
    /// on its way to when the finger caught it.
    static func page(home: Int, from start: CGFloat, to offset: CGFloat, velocity: CGFloat, isFlick: Bool, count: Int, width: CGFloat) -> Int {
        let landing: Int
        if isFlick {
            let direction = velocity > 0 ? 1 : -1
            // Pulled one way and flicked back the other: stay.
            landing = (offset - start) * CGFloat(direction) >= 0 ? home + direction : home
        } else {
            let pulled = offset + velocity * 0.12 - CGFloat(home)
            let needed = min(0.45, 200 / width)
            landing = pulled > needed ? home + 1 : pulled < -needed ? home - 1 : home
        }
        return min(max(landing, 0), count - 1)
    }
}

/// Whether a swipe that began on a transaction is meant for the transaction, to delete it, or for the tabs.
///
/// A delete is pulled: slowly, from where there's room to pull. A tab is flicked, or dragged in from the screen's edge.
/// A swipe is judged twice, as it begins and again when the finger lets go, because a flick can start slowly. Changing
/// the tab by mistake costs nothing and deleting by mistake does, so a flick never deletes.
enum RowSwipeIntent {
    /// From this close to the edge the finger comes from, it's the tabs'.
    static let edge: CGFloat = 20
    /// Points a second. Dragging a row open starts at 50 to 300, and a flick at 600 or more.
    static let flick: CGFloat = 500
    /// Enough where a pull has no room left to reveal the delete button: the far third of the screen.
    static let flickWithoutRoom: CGFloat = 200
    /// A flick that started slowly: over this quickly, and still this fast at the end.
    static let quick: CFTimeInterval = 0.22
    static let release: CGFloat = 800

    /// `room` is how far the finger could go before it ran off the screen.
    static func isForTabs(speed: CGFloat, room: CGFloat, width: CGFloat) -> Bool {
        if width - room <= edge { return true }
        return speed >= (room < width / 3 ? flickWithoutRoom : flick)
    }

    static func wasForTabs(speed: CGFloat, lasted: CFTimeInterval) -> Bool {
        lasted <= quick && speed >= release
    }
}

// MARK: - The gesture

/// A pan that only begins sideways, judged by the finger's first few points, so a page scrolls up and down as ever.
final class SidewaysPanGestureRecognizer: UIPanGestureRecognizer {
    /// Under the 10 points at which a scroll view's own pan begins, so the direction is settled first.
    private static let decisionDistance: CGFloat = 8
    /// How much further sideways than up or down counts as sideways.
    static let dominance: CGFloat = 1.2

    private var start: CGPoint?
    private var isDecided = false

    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        maximumNumberOfTouches = 1
    }

    override func reset() {
        super.reset()
        start = nil
        isDecided = false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        if start == nil { start = touches.first?.location(in: nil) }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesMoved(touches, with: event)
        guard !isDecided, state == .possible || state == .began, let start, let location = touches.first?.location(in: nil) else { return }
        let across = abs(location.x - start.x), along = abs(location.y - start.y)
        guard hypot(across, along) >= Self.decisionDistance else { return }
        isDecided = true
        if across < along * Self.dominance { state = state == .began ? .cancelled : .failed }
    }
}

// MARK: - The controller

extension Notification.Name {
    /// A tab came to rest on screen after another. Its page was there all along, so it isn't told by `onAppear`.
    static let tabOpened = Notification.Name("dime.tabOpened")
}

final class TabPagerController: UIViewController, UIGestureRecognizerDelegate {
    struct Page {
        let id: String
        let title: String
        let image: UIImage?
        /// Whether the Duo's side bar has the + button on it.
        let hasAddButton: Bool
        let content: UIViewController
    }

    /// Called when a tap in the Duo's side bar or a swipe opens a tab.
    var onSelect: (String) -> Void = { _ in }
    var onAdd: () -> Void = {}
    /// From the camera button in the Duo's side bar, with where that is in the window.
    var onScan: (CGRect) -> Void = { _ in }
    /// Off while something has the tab bar's place, such as the Log's filters or a page of Settings.
    var canSwipe = true
    /// The filters that are open, whose buttons take the place of the + in the Duo's side bar.
    var openFilters: LogFilterModel? {
        didSet { if openFilters !== oldValue { sideBar?.openFilters = openFilters } }
    }

    fileprivate let pages: [Page]
    /// The tab on screen, or the one it's on its way to.
    private(set) var selectedIndex: Int
    var selectedPage: String { pages[selectedIndex].id }
    /// Where the track is: 0 is the first tab, and 1.5 halfway between the second and the third.
    private(set) var offset: CGFloat

    /// Holds the pages. UIKit has every one of them filling the screen, and only the layers put them side by side, for
    /// as long as a swipe lasts: a page UIKit saw moving would get a new safe area, and be laid out again, at every
    /// frame. At rest nothing is moved and all but the open page are hidden, so touches, VoiceOver and the places
    /// SwiftUI works out for its views are all right.
    private let track = UIView()
    private var slots: [UIView] = []
    private var mounted: Set<Int> = []
    private var laidOutSize = CGSize.zero
    /// The tab `tabOpened` was last posted for.
    private var toldIndex: Int

    /// Where a finger took hold of the track, and the tab it left or was on its way to.
    private var drag: (home: Int, start: CGFloat)?
    /// The glide to a tab once the finger has let go.
    private var spring: PagerSpring?
    private var glides = 0

    private static let glideKey = "dime.tabGlide"
    private static let glidePath = "sublayerTransform.translation.x"

    private(set) lazy var pan: SidewaysPanGestureRecognizer = {
        let pan = SidewaysPanGestureRecognizer(target: self, action: #selector(panned(_:)))
        pan.delegate = self
        return pan
    }()

    init(pages: [Page], selected: String) {
        self.pages = pages
        selectedIndex = pages.firstIndex { $0.id == selected } ?? 0
        offset = CGFloat(selectedIndex)
        toldIndex = selectedIndex
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        track.frame = view.bounds
        track.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(track)
        for _ in pages {
            let slot = UIView(frame: track.bounds)
            slot.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            slot.isHidden = true
            track.addSubview(slot)
            slots.append(slot)
        }
        mount(selectedIndex)
        arrange()
        updateSideBar()
        view.addGestureRecognizer(pan)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        mountNextWhenIdle()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // Turned or unfolded, maybe mid-swipe: the distances were for the old width.
        guard laidOutSize != view.bounds.size else { return }
        laidOutSize = view.bounds.size
        dropTheFinger()
        rest()
        tellIfOpened()
    }

    // MARK: Pages

    private func mount(_ index: Int) {
        guard pages.indices.contains(index), mounted.insert(index).inserted else { return }
        let content = pages[index].content
        // Laid out where UIKit has it, even in the middle of a swipe: SwiftUI only works out once where its views are.
        let moved = track.layer.sublayerTransform
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        track.layer.sublayerTransform = CATransform3DIdentity
        slots[index].layer.sublayerTransform = CATransform3DIdentity
        addChild(content)
        content.additionalSafeAreaInsets = sideBarInsets
        content.view.frame = slots[index].bounds
        content.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        slots[index].addSubview(content.view)
        content.didMove(toParent: self)
        if view.window != nil { slots[index].layoutIfNeeded() }
        track.layer.sublayerTransform = moved
        CATransaction.commit()
        arrange()
    }

    /// The other tabs are made ready one at a time once the first has settled, nearest first, so launching costs no
    /// more than it did and a first swipe finds its page there.
    private func mountNextWhenIdle() {
        guard mounted.count < pages.count else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self, self.viewIfLoaded?.window != nil else { return }
            // Never in the middle of something the user is doing. In tracking mode a scroll or a swipe is under way.
            if self.drag == nil, self.spring == nil, RunLoop.main.currentMode != .tracking,
               let next = self.pages.indices.filter({ !self.mounted.contains($0) }).min(by: { abs($0 - self.selectedIndex) < abs($1 - self.selectedIndex) }) {
                self.mount(next)
                self.drawOffScreen(next)
            }
            self.mountNextWhenIdle()
        }
    }

    /// A hidden page isn't drawn until it's shown, which would be at a first swipe's first frame. So it's shown off
    /// screen for a moment.
    private func drawOffScreen(_ index: Int) {
        slots[index].layer.sublayerTransform = CATransform3DMakeTranslation(x(of: CGFloat(index - selectedIndex)), 0, 0)
        slots[index].isHidden = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            guard let self, !self.isMoving else { return }
            self.arrange()
        }
    }

    /// Lines the pages up around the open one while they're moving, and otherwise shows only that one. Only the open
    /// page can be touched or read out.
    private func arrange() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (index, slot) in slots.enumerated() {
            let isOpen = index == selectedIndex
            slot.isUserInteractionEnabled = isOpen
            slot.accessibilityElementsHidden = !isOpen
            slot.isHidden = !isOpen && !(isMoving && mounted.contains(index))
            slot.layer.sublayerTransform = isOpen || slot.isHidden
                ? CATransform3DIdentity : CATransform3DMakeTranslation(x(of: CGFloat(index - selectedIndex)), 0, 0)
        }
        CATransaction.commit()
    }

    // MARK: Moving the track

    private var isRightToLeft: Bool {
        view.effectiveUserInterfaceLayoutDirection == .rightToLeft
    }

    /// How far across the track a page is.
    private func x(of page: CGFloat) -> CGFloat {
        page * view.bounds.width * (isRightToLeft ? -1 : 1)
    }

    /// The open page is where the track starts from.
    private func trackX(at offset: CGFloat) -> CGFloat {
        -x(of: offset - CGFloat(selectedIndex))
    }

    private func place(_ offset: CGFloat) {
        self.offset = offset
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        track.layer.sublayerTransform = CATransform3DMakeTranslation(trackX(at: offset), 0, 0)
        CATransaction.commit()
    }

    var isMoving: Bool { drag != nil || spring != nil }

    /// Stops a glide with the pages where they are on screen.
    private func catchTrack() {
        guard let spring else { return }
        self.spring = nil
        track.layer.removeAnimation(forKey: Self.glideKey)
        place(spring.position(at: CACurrentMediaTime()))
    }

    /// Puts the open tab on screen at once.
    private func rest() {
        spring = nil
        track.layer.removeAnimation(forKey: Self.glideKey)
        place(CGFloat(selectedIndex))
        arrange()
    }

    private func glide(velocity: CGFloat) {
        catchTrack()
        let target = CGFloat(selectedIndex)
        guard offset != target, view.bounds.width > 0, !UIAccessibility.isReduceMotionEnabled else {
            rest()
            return
        }

        let spring = PagerSpring(start: offset, target: target, velocity: velocity, startTime: CACurrentMediaTime())
        let animation = CASpringAnimation(keyPath: Self.glidePath)
        animation.fromValue = trackX(at: offset)
        animation.toValue = 0
        animation.mass = 1
        animation.stiffness = PagerSpring.omega * PagerSpring.omega
        animation.damping = 2 * PagerSpring.omega
        animation.initialVelocity = spring.velocity / (target - offset)
        animation.duration = spring.duration(within: 0.25 / view.bounds.width)
        animation.beginTime = track.layer.convertTime(spring.startTime, from: nil)
        animation.fillMode = .backwards
        animation.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)

        glides += 1
        let glide = glides
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            // Not when a finger caught it on the way.
            guard let self, self.glides == glide, self.spring != nil else { return }
            self.spring = nil
            self.arrange()
            self.tellIfOpened()
        }
        self.spring = spring
        place(target)
        arrange()
        track.layer.add(animation, forKey: Self.glideKey)
        CATransaction.commit()
    }

    // MARK: Tapping

    /// Shows the tab the app asks for, as when its own tab bar is tapped or a link is opened.
    func select(_ id: String) {
        guard let index = pages.firstIndex(where: { $0.id == id }), index != selectedIndex else { return }
        loadViewIfNeeded()
        dropTheFinger()
        mount(index)
        spring = nil
        selectedIndex = index
        rest()
        sideBar?.selectedIndex = index
        tellIfOpened()
    }

    /// A finger that's still down has lost the pages.
    private func dropTheFinger() {
        guard drag != nil else { return }
        drag = nil
        pan.isEnabled = false
        pan.isEnabled = true
    }

    /// Once the page is still: what it then brings up to date would take frames from the swipe.
    private func tellIfOpened() {
        guard !isMoving, toldIndex != selectedIndex else { return }
        toldIndex = selectedIndex
        NotificationCenter.default.post(name: .tabOpened, object: selectedPage)
    }

    // MARK: Swiping

    @objc private func panned(_ pan: UIPanGestureRecognizer) {
        handlePan(state: pan.state, translation: pan.translation(in: view).x, velocity: pan.velocity(in: view).x)
    }

    func handlePan(state: UIGestureRecognizer.State, translation: CGFloat, velocity: CGFloat) {
        let width = max(view.bounds.width, 1)
        // To the next tab is to the left, or to the right where the app reads that way.
        let forward: CGFloat = isRightToLeft ? 1 : -1

        switch state {
        case .began:
            view.endEditing(true)
            catchTrack()
            drag = (selectedIndex, offset)
            arrange()
            pull(to: offset + forward * translation / width)

        case .changed:
            guard let drag else { return }
            pull(to: drag.start + forward * translation / width)

        case .ended, .cancelled, .failed:
            guard let drag else { return }
            self.drag = nil
            let speed = state == .ended ? forward * velocity / width : 0
            let landing = PagerLanding.page(
                home: drag.home, from: drag.start, to: offset, velocity: speed,
                isFlick: state == .ended && abs(velocity) > 350, count: pages.count, width: width
            )
            let changes = landing != selectedIndex
            mount(landing)
            catchTrack()
            selectedIndex = landing
            glide(velocity: speed)
            // On its way to the render server before the app hears of it, so what the app then does can't hold it up.
            CATransaction.flush()
            if changes {
                sideBar?.selectedIndex = landing
                onSelect(selectedPage)
            }
            tellIfOpened()

        default:
            break
        }
    }

    private func pull(to wanted: CGFloat) {
        // No further than one tab from the one the finger left, nor past the first or the last.
        let home = CGFloat(drag?.home ?? selectedIndex)
        let offset = min(max(wanted, home - 1, 0), home + 1, CGFloat(pages.count - 1))
        mount(Int(offset.rounded(.down)))
        mount(Int(offset.rounded(.up)))
        if offset != self.offset { place(offset) }
    }

    // MARK: Swipes that begin on a transaction

    /// Nil on iPad, and in a sheet, where a transaction's swipes are all its own.
    static func around(_ view: UIView?) -> TabPagerController? {
        var responder: UIResponder? = view
        while let current = responder {
            if let pager = current as? TabPagerController { return pager }
            responder = current.next
        }
        return nil
    }

    /// Whether there's a tab to swipe to the left for.
    private var opensLeftward: Bool {
        canSwipe && pages.indices.contains(selectedIndex + (isRightToLeft ? -1 : 1))
    }

    /// Whether a leftward swipe just beginning on a transaction is meant for the tabs instead.
    func takesRowSwipe(_ pan: UIPanGestureRecognizer) -> Bool {
        guard opensLeftward else { return false }
        if isMoving { return true }
        let room = pan.location(in: view).x - pan.translation(in: view).x
        return RowSwipeIntent.isForTabs(speed: abs(pan.velocity(in: view).x), room: room, width: view.bounds.width)
    }

    /// Opens the next tab if a swipe a transaction took turned out to be a flick. Returns whether it did.
    func takesFinishedRowSwipe(_ pan: UIPanGestureRecognizer, lasted: CFTimeInterval) -> Bool {
        let velocity = pan.velocity(in: view).x
        guard opensLeftward, !isMoving, velocity < 0, RowSwipeIntent.wasForTabs(speed: abs(velocity), lasted: lasted) else { return false }
        handlePan(state: .began, translation: 0, velocity: velocity)
        handlePan(state: .ended, translation: 0, velocity: velocity)
        return true
    }

    // MARK: Whose touch it is

    func gestureRecognizer(_: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard canSwipe, presentedViewController == nil else { return false }

        var responder: UIResponder? = touch.view
        while let current = responder, current !== self {
            // A page that scrolls sideways under the finger, such as Insights' chart, keeps its own swipes.
            if let scroll = current as? UIScrollView, scroll.isScrollEnabled, scroll.contentSize.width > scroll.bounds.width + 1 {
                return false
            }
            if current is UISlider || current is UITabBarController { return false }
            // On a page that was pushed, a swipe goes back.
            if let navigation = current as? UINavigationController, navigation.viewControllers.count > 1 {
                return false
            }
            responder = current.next
        }
        return true
    }

    func gestureRecognizerShouldBegin(_: UIGestureRecognizer) -> Bool {
        if isMoving { return true }
        let translation = pan.translation(in: view)
        let movement = translation == .zero ? pan.velocity(in: view) : translation
        guard abs(movement.x) >= abs(movement.y) * SidewaysPanGestureRecognizer.dominance else { return false }
        let velocity = pan.velocity(in: view).x
        let leftward = (translation.x == 0 ? velocity : translation.x) < 0
        // Before iOS 18 a transaction's swipe to delete is SwiftUI's own gesture, which this can't wait for, so there
        // every leftward swipe on the Log is judged as if it began on one.
        if #unavailable(iOS 18.0), leftward, selectedPage == "Log", !takesRowSwipe(pan) { return false }
        return pages.indices.contains(selectedIndex + (leftward == isRightToLeft ? -1 : 1))
    }

    /// Anything else under the finger that's dragged sideways goes first, such as a transaction swiped to delete it.
    func gestureRecognizer(_: UIGestureRecognizer, shouldRequireFailureOf other: UIGestureRecognizer) -> Bool {
        guard other is UIPanGestureRecognizer, let owner = other.view, owner !== view, owner.isDescendant(of: view) else { return false }
        if let scroll = owner as? UIScrollView, scroll.panGestureRecognizer === other { return false }
        return !(owner.next is UINavigationController)
    }

    // MARK: The iPhone Duo's side bar

    /// Whether the tabs are in the iPhone Duo's side bar, rather than the app's own bar at the bottom.
    var showsSideBar = false {
        didSet { if showsSideBar != oldValue { updateSideBar() } }
    }

    /// Whether the side bar has a button that scans a receipt, above the + button.
    var showsScanButton = false {
        didSet { if showsScanButton != oldValue { sideBar?.showsScanButton = showsScanButton } }
    }

    private var sideBar: SideBarController?
    private var sideBarInsets = UIEdgeInsets.zero {
        didSet {
            guard sideBarInsets != oldValue else { return }
            for index in mounted { pages[index].content.additionalSafeAreaInsets = sideBarInsets }
        }
    }

    private func updateSideBar() {
        guard isViewLoaded else { return }

        if showsSideBar, sideBar == nil {
            let bar = SideBarController(
                tabs: pages.map { ($0.title, $0.image, $0.hasAddButton) },
                onAdd: { [weak self] in self?.onAdd() },
                onScan: { [weak self] in self?.onScan($0) },
                onSelect: { [weak self] index in
                    guard let self else { return }
                    // The binding first. Opening the tab shuts the Log's filters, and the update that follows
                    // would put back whichever tab the binding still named.
                    self.onSelect(self.pages[index].id)
                    self.select(self.pages[index].id)
                },
                onInsets: { [weak self] insets in
                    guard let self, self.showsSideBar else { return }
                    let own = self.view.safeAreaInsets
                    self.sideBarInsets = UIEdgeInsets(top: 0, left: max(0, insets.left - own.left), bottom: 0, right: max(0, insets.right - own.right))
                }
            )
            bar.showsScanButton = showsScanButton
            bar.openFilters = openFilters
            sideBar = bar
            let holder = SideBarHolder(bar: bar)
            holder.frame = view.bounds
            holder.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            addChild(bar)
            bar.view.frame = holder.bounds
            bar.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            holder.addSubview(bar.view)
            view.addSubview(holder)
            bar.didMove(toParent: self)
            bar.selectedIndex = selectedIndex
        } else if !showsSideBar, let bar = sideBar {
            bar.willMove(toParent: nil)
            bar.view.superview?.removeFromSuperview()
            bar.removeFromParent()
            sideBar = nil
            sideBarInsets = .zero
        }
    }
}

// MARK: - The iPhone Duo's side bar

/// The system's own side bar, with nothing but the bar: its tabs are empty and see-through, over the pages, so the bar
/// stays still while they're swiped. It stacks each tab's toolbar, which has the camera and + buttons, above the tabs.
private final class SideBarController: UITabBarController, UITabBarControllerDelegate {
    private let onSelectTab: (Int) -> Void
    private let onAdd: () -> Void
    private let onScan: (CGRect) -> Void
    private var tabsWithButtons: [EmptyTab] = []

    var showsScanButton = false {
        didSet { if showsScanButton != oldValue { updateButtons() } }
    }

    /// The Log's or Insights' filters while they're open. Their Clear and Done go where the + and camera are.
    var openFilters: LogFilterModel? {
        didSet {
            guard openFilters !== oldValue else { return }
            isFiltering = openFilters?.isFiltering ?? false
            // Told just before it changes, so it's read on the next turn.
            filterChanges = openFilters?.objectWillChange.receive(on: DispatchQueue.main).sink { [weak self] _ in
                guard let self, let isFiltering = self.openFilters?.isFiltering, isFiltering != self.isFiltering else { return }
                self.isFiltering = isFiltering
                self.updateButtons()
            }
            updateButtons()
        }
    }

    private var isFiltering = false
    private var filterChanges: AnyCancellable?

    init(
        tabs: [(title: String, image: UIImage?, hasAddButton: Bool)], onAdd: @escaping () -> Void,
        onScan: @escaping (CGRect) -> Void, onSelect: @escaping (Int) -> Void, onInsets: @escaping (UIEdgeInsets) -> Void
    ) {
        onSelectTab = onSelect
        self.onAdd = onAdd
        self.onScan = onScan
        super.init(nibName: nil, bundle: nil)
        delegate = self
        viewControllers = tabs.map { tab in
            let empty = EmptyTab(onInsets: onInsets)
            var controller: UIViewController = empty
            if tab.hasAddButton {
                tabsWithButtons.append(empty)
                let navigation = UINavigationController(rootViewController: empty)
                navigation.setNavigationBarHidden(true, animated: false)
                navigation.setToolbarHidden(false, animated: false)
                navigation.view.backgroundColor = .clear
                controller = navigation
            }
            controller.tabBarItem = UITabBarItem(
                title: tab.title, image: tab.image,
                // Black or white like the app's own bars. The side bar goes by neither its tint nor the appearance proxy.
                selectedImage: tab.image?.withTintColor(.label, renderingMode: .alwaysOriginal)
            )
            return controller
        }
        updateButtons()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func updateButtons() {
        for tab in tabsWithButtons {
            if let openFilters {
                let done = button("Done", "checkmark") { _ in openFilters.close() }
                done.tintColor = UIColor(Color.DarkBackground)
                if #available(iOS 26.0, *) { done.style = .prominent }
                let clear = button("Clear Filters", LogFilterPanel.clearSymbol, hasHaptic: false) { _ in LogFilterPanel.clear(openFilters) }
                // Done first, so it isn't moved from under a finger when Clear comes and goes.
                tab.toolbarItems = isFiltering ? [.flexibleSpace(), done, .fixedSpace(8), clear] : [.flexibleSpace(), done]
                continue
            }
            let add = button("Add New Transaction", "plus") { [weak self] _ in self?.onAdd() }
            let scan = button("Scan Receipt", "camera") { [weak self] action in
                guard let self, let window = self.view.window else { return }
                var frame: CGRect?
                if #available(iOS 17.0, *) { frame = (action.sender as? UIBarButtonItem)?.frame(in: window) }
                // From the middle of the side of the screen, if the system won't say.
                self.onScan(frame ?? CGRect(x: window.bounds.maxX - 64, y: window.bounds.midY - 22, width: 44, height: 44))
            }
            // The + is the one used most, so it's nearest the tabs, and a button of its own.
            tab.toolbarItems = showsScanButton ? [.flexibleSpace(), scan, .fixedSpace(8), add] : [.flexibleSpace(), add]
        }
    }

    private func button(_ title: String, _ symbol: String, hasHaptic: Bool = true, action: @escaping (UIAction) -> Void) -> UIBarButtonItem {
        let item = UIBarButtonItem(primaryAction: UIAction(title: NSLocalizedString(title, comment: ""), image: UIImage(systemName: symbol)) {
            if hasHaptic { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
            action($0)
        })
        if #available(iOS 27.1, *) { item.visibilityPriority = .high }
        return item
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        view.tintColor = .label
        // HomeView hides every UITabBar through the appearance proxy.
        tabBar.isHidden = false
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        tabBar.isHidden = false
    }

    func tabBarController(_: UITabBarController, didSelect _: UIViewController) {
        onSelectTab(selectedIndex)
    }

    func tabBarController(
        _: UITabBarController, animationControllerForTransitionFrom _: UIViewController, to _: UIViewController
    ) -> UIViewControllerAnimatedTransitioning? {
        InstantTabTransition()
    }

    final class EmptyTab: UIViewController {
        private let onInsets: (UIEdgeInsets) -> Void

        init(onInsets: @escaping (UIEdgeInsets) -> Void) {
            self.onInsets = onInsets
            super.init(nibName: nil, bundle: nil)
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override func viewDidLoad() {
            super.viewDidLoad()
            view.backgroundColor = .clear
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            if view.window != nil { onInsets(view.safeAreaInsets) }
        }

        override func viewSafeAreaInsetsDidChange() {
            super.viewSafeAreaInsetsDidChange()
            if view.window != nil { onInsets(view.safeAreaInsets) }
        }
    }
}

/// Lets every touch but those on the bar through to the pages.
private final class SideBarHolder: UIView {
    private weak var bar: SideBarController?

    init(bar: SideBarController) {
        self.bar = bar
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard let hit = super.hitTest(point, with: event), hit !== self else { return nil }
        // The empty tab, or something it's in.
        let tab = (bar?.selectedViewController as? UINavigationController)?.topViewController ?? bar?.selectedViewController
        guard let empty = tab?.viewIfLoaded else { return hit }
        return empty.isDescendant(of: hit) || hit.isDescendant(of: empty) ? nil : hit
    }
}

#if DEBUG
/// `-measureTabs` swipes through the tabs and back a few times and counts the frames that came late on the main thread,
/// while the finger was down and once it had let go, when the glide itself runs on without the main thread. The results
/// end up in a label for a UI test to read.
@MainActor
final class TabFrameMeter: NSObject {
    private static var shared: TabFrameMeter?

    private var last: CFTimeInterval?
    private var late = 0
    private var longest: CFTimeInterval = 0
    private var results: [String] = []

    static func run(_ pager: TabPagerController) {
        guard shared == nil, ProcessInfo.processInfo.arguments.contains("-measureTabs") else { return }
        let meter = TabFrameMeter()
        shared = meter
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            // What the machine drops with nothing going on.
            meter.results.append("still: " + (await meter.count { try? await Task.sleep(nanoseconds: 800_000_000) }))
            for round in 1 ... 3 {
                for (name, direction) in [("Insights", -1.0), ("Plan", -1), ("Settings", -1), ("Plan", 1), ("Insights", 1), ("Log", 1)] {
                    await meter.swipe(pager, CGFloat(direction), "to \(name) \(round)")
                }
            }
            let label = UILabel()
            label.accessibilityIdentifier = "tabFrames"
            label.text = meter.results.joined(separator: "\n")
            label.frame = CGRect(x: 0, y: 0, width: 1, height: 1)
            pager.view.addSubview(label)
            shared = nil
        }
    }

    private func swipe(_ pager: TabPagerController, _ direction: CGFloat, _ name: String) async {
        let dragging = await count {
            pager.handlePan(state: .began, translation: direction * 10, velocity: direction * 600)
            for step in 1 ... 12 {
                try? await Task.sleep(nanoseconds: 16_000_000)
                pager.handlePan(state: .changed, translation: direction * CGFloat(10 + step * 12), velocity: direction * 600)
            }
        }
        let after = await count {
            pager.handlePan(state: .ended, translation: direction * 154, velocity: direction * 600)
            try? await Task.sleep(nanoseconds: 600_000_000)
        }
        results.append("\(name): dragging \(dragging); after \(after); on \(pager.selectedPage)")
        try? await Task.sleep(nanoseconds: 600_000_000)
    }

    private func count(during work: () async -> Void) async -> String {
        (last, late, longest) = (nil, 0, 0)
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        await work()
        link.invalidate()
        return String(format: "%d late, longest %.0f ms", late, longest * 1000)
    }

    @objc private func tick(_ link: CADisplayLink) {
        if let last {
            let wait = link.timestamp - last
            longest = max(longest, wait)
            late += max(0, Int((wait / max(link.duration, 0.001)).rounded()) - 1)
        }
        last = link.timestamp
    }
}
#endif

// MARK: - SwiftUI

/// What HomeView works out for its pages. They're in hosting controllers of their own, which the environment around
/// the pager doesn't reach, so each gets it again when this changes, and is left alone when it doesn't.
struct TabPageContext: Equatable {
    var topEdge: CGFloat
    var tabBarTop: CGFloat?
    var windowSafeAreaBottom: CGFloat?
    var usesVerticalBar: Bool
    var largeScreen: LargeScreenLayout
    var timeFrameID: String
    var launchSearch: Bool
}

struct TabPager<Content: View>: UIViewControllerRepresentable {
    struct Tab {
        let id: String
        let title: String
        var hasAddButton = true
    }

    let tabs: [Tab]
    @Binding var selection: String
    let canSwipe: Bool
    let openFilters: LogFilterModel?
    let context: TabPageContext
    let onAdd: () -> Void
    /// Nil when receipts can't be scanned.
    let onScan: ((CGRect) -> Void)?
    @ViewBuilder let content: (String, TabPageContext) -> Content

    @Environment(\.managedObjectContext) private var managedObjectContext
    @EnvironmentObject private var appLockVM: AppLockViewModel
    @EnvironmentObject private var dataController: DataController
    @EnvironmentObject private var unlockManager: UnlockManager
    @EnvironmentObject private var tabBarManager: TabBarManager
    @EnvironmentObject private var transactionManager: OverallTransactionManager

    final class Coordinator {
        var hosts: [String: UIHostingController<AnyView>] = [:]
        var context: TabPageContext?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    private func page(_ id: String) -> AnyView {
        AnyView(
            content(id, context)
                .environment(\.tabBarTop, context.tabBarTop)
                .environment(\.windowSafeAreaBottom, context.windowSafeAreaBottom)
                .environment(\.usesVerticalBar, context.usesVerticalBar)
                .environment(\.largeScreen, context.largeScreen)
                .environment(\.managedObjectContext, managedObjectContext)
                .environmentObject(appLockVM)
                .environmentObject(dataController)
                .environmentObject(unlockManager)
                .environmentObject(tabBarManager)
                .environmentObject(transactionManager)
        )
    }

    func makeUIViewController(context: Context) -> TabPagerController {
        let coordinator = context.coordinator
        coordinator.context = self.context
        let pages = tabs.map { tab -> TabPagerController.Page in
            let host = UIHostingController(rootView: page(tab.id))
            host.view.backgroundColor = UIColor(Color.PrimaryBackground)
            coordinator.hosts[tab.id] = host
            return .init(id: tab.id, title: NSLocalizedString(tab.title, comment: ""), image: UIImage(named: tab.id), hasAddButton: tab.hasAddButton, content: host)
        }
        let controller = TabPagerController(pages: pages, selected: selection)
        update(controller)
        #if DEBUG
        TabFrameMeter.run(controller)
        #endif
        return controller
    }

    func updateUIViewController(_ controller: TabPagerController, context: Context) {
        if context.coordinator.context != self.context {
            context.coordinator.context = self.context
            for (id, host) in context.coordinator.hosts { host.rootView = page(id) }
        }
        update(controller)
    }

    private func update(_ controller: TabPagerController) {
        let selection = $selection
        controller.onSelect = { id in
            guard selection.wrappedValue != id else { return }
            selection.wrappedValue = id
        }
        controller.onAdd = onAdd
        controller.onScan = onScan ?? { _ in }
        controller.showsScanButton = onScan != nil
        controller.canSwipe = canSwipe
        controller.openFilters = openFilters
        controller.showsSideBar = context.usesVerticalBar
        controller.select(self.selection)
    }
}
