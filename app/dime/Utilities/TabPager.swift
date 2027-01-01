//
//  TabPager.swift
//  dime
//
//  The iPhone's tabs, switched by tapping them or by swiping sideways anywhere on the page.
//
//  It's a UITabBarController whose own interactive transition is driven by the finger. So the system still keeps each
//  page loaded and in its place, tells pages when they come and go, and draws the iPhone Duo's side bar, and only the
//  two pages that can be seen are ever in the window.
//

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
    static func page(home: Int, from start: CGFloat, to offset: CGFloat, velocity: CGFloat, isFlick: Bool, count: Int) -> Int {
        let landing: Int
        if isFlick {
            let direction = velocity > 0 ? 1 : -1
            // Pulled one way and flicked back the other: stay.
            landing = (offset - start) * CGFloat(direction) >= 0 ? home + direction : home
        } else {
            let pulled = offset + velocity * 0.12 - CGFloat(home)
            landing = pulled > 0.45 ? home + 1 : pulled < -0.45 ? home - 1 : home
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
    private static let dominance: CGFloat = 1.2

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
        if across < along * Self.dominance { state = .failed }
    }
}

// MARK: - The transition

/// One swipe between two neighbouring tabs. The pages sit still where UIKit puts them and only the layer around them
/// moves, so nothing is laid out again on the way: moving a page itself would change its safe area at every frame
/// beside the Duo's side bar.
private final class TabSwipe: NSObject, UIViewControllerAnimatedTransitioning, UIViewControllerInteractiveTransitioning {
    let from: Int
    let to: Int
    /// Which way the next page lies on screen: 1 to the right, -1 to the left.
    let side: CGFloat

    private var context: UIViewControllerContextTransitioning?
    private var slot: UIView?
    /// The page it's gliding to, 0 or 1, once the finger has let go, and where it is on the way there.
    private(set) var target: CGFloat?
    private var glide: (CFTimeInterval) -> CGFloat = { _ in 0 }
    private var settles = 0
    /// Set when it ended before UIKit had started it.
    private var endedEarly: Bool?
    /// How much of the page being opened shows, from 0 to 1.
    private var progress: CGFloat = 0

    private static let key = "dime.tabSwipe"
    private static let path = "sublayerTransform.translation.x"

    init(from: Int, to: Int, side: CGFloat) {
        self.from = from
        self.to = to
        self.side = side
    }

    func transitionDuration(using _: UIViewControllerContextTransitioning?) -> TimeInterval { 0.3 }

    func animateTransition(using context: UIViewControllerContextTransitioning) {
        startInteractiveTransition(context)
    }

    func startInteractiveTransition(_ context: UIViewControllerContextTransitioning) {
        self.context = context
        let container = context.containerView
        guard let page = context.view(forKey: .to), let controller = context.viewController(forKey: .to) else { return }

        let slot = UIView(frame: container.bounds)
        slot.layer.sublayerTransform = CATransform3DMakeTranslation(side * container.bounds.width, 0, 0)
        container.addSubview(slot)
        page.frame = context.finalFrame(for: controller)
        slot.addSubview(page)
        self.slot = slot
        place(progress)
        if let endedEarly { finish(opened: endedEarly) }
    }

    private func translation(_ progress: CGFloat) -> CGFloat {
        -side * progress * (context?.containerView.bounds.width ?? 0)
    }

    func place(_ progress: CGFloat) {
        self.progress = min(max(progress, 0), 1)
        guard let context else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        context.containerView.layer.sublayerTransform = CATransform3DMakeTranslation(translation(self.progress), 0, 0)
        CATransaction.commit()
        context.updateInteractiveTransition(self.progress)
    }

    /// Glides to either page in the render server, where a busy main thread can't make it stutter. `passesThrough` is
    /// for a page that's only on the way to the one after it, and so keeps its speed.
    func settle(to target: CGFloat, velocity: CGFloat, passesThrough: Bool, completion: @escaping () -> Void) {
        guard let layer = context?.containerView.layer, let width = context?.containerView.bounds.width, width > 0,
              progress != target, !UIAccessibility.isReduceMotionEnabled
        else {
            completion()
            return
        }

        let start = progress, now = CACurrentMediaTime()
        let animation: CABasicAnimation
        if passesThrough {
            let duration = CFTimeInterval(abs(target - start) / max(abs(velocity), 4))
            glide = { start + (target - start) * CGFloat(min(max(($0 - now) / duration, 0), 1)) }
            animation = CABasicAnimation(keyPath: Self.path)
            animation.duration = duration
        } else {
            let spring = PagerSpring(start: start, target: target, velocity: velocity, startTime: now)
            glide = spring.position(at:)
            let curve = CASpringAnimation(keyPath: Self.path)
            curve.mass = 1
            curve.stiffness = PagerSpring.omega * PagerSpring.omega
            curve.damping = 2 * PagerSpring.omega
            curve.initialVelocity = spring.velocity / (target - start)
            // Until what's left is under half a point, so the page can be used again straight away.
            curve.duration = spring.duration(within: 0.5 / width)
            animation = curve
        }
        self.target = target
        settles += 1
        let settle = settles

        animation.fromValue = translation(start)
        animation.toValue = translation(target)
        animation.beginTime = layer.convertTime(now, from: nil)
        animation.fillMode = .backwards
        animation.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { [weak self] in
            // Not when a finger caught the pages on the way.
            guard let self, self.settles == settle, self.target != nil else { return }
            completion()
        }
        layer.sublayerTransform = CATransform3DMakeTranslation(translation(target), 0, 0)
        layer.add(animation, forKey: Self.key)
        CATransaction.commit()
    }

    /// Stops a settle with the pages where they are on screen, and says how far along that is.
    func catchPages() -> CGFloat {
        guard target != nil else { return progress }
        let position = glide(CACurrentMediaTime())
        target = nil
        context?.containerView.layer.removeAnimation(forKey: Self.key)
        place(position)
        return progress
    }

    /// Hands the page that's showing back to the tab bar controller.
    func finish(opened: Bool) {
        target = nil
        guard let context else {
            endedEarly = opened
            return
        }
        self.context = nil
        let container = context.containerView

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        container.layer.removeAnimation(forKey: Self.key)
        container.layer.sublayerTransform = CATransform3DIdentity
        if let page = context.view(forKey: .to) {
            if opened {
                container.addSubview(page)
                context.view(forKey: .from)?.removeFromSuperview()
            } else {
                page.removeFromSuperview()
            }
        }
        slot?.removeFromSuperview()
        opened ? context.finishInteractiveTransition() : context.cancelInteractiveTransition()
        context.completeTransition(opened)
        CATransaction.commit()
    }
}

/// A tapped tab shows at once, without the system's scale and fade.
private final class InstantTabSwitch: NSObject, UIViewControllerAnimatedTransitioning {
    func transitionDuration(using _: UIViewControllerContextTransitioning?) -> TimeInterval { 0 }

    func animateTransition(using context: UIViewControllerContextTransitioning) {
        if let page = context.view(forKey: .to), let controller = context.viewController(forKey: .to) {
            page.frame = context.finalFrame(for: controller)
            context.containerView.addSubview(page)
        }
        context.view(forKey: .from)?.removeFromSuperview()
        context.completeTransition(!context.transitionWasCancelled)
    }
}

// MARK: - The controller

final class TabPagerController: UITabBarController, UITabBarControllerDelegate, UIGestureRecognizerDelegate {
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
    /// Off while something has the tab bar's place, such as the Log's filters or a page of Settings.
    var canSwipe = true

    private let pages: [Page]
    /// The tab last asked for or reported, which the page on screen may still be on its way to.
    private(set) var selectedPage: String
    private var swipe: TabSwipe?
    /// The page a finger left, or was on its way to when it caught the pages, and how far along they were.
    private var drag: (home: Int, start: CGFloat)?
    private var laidOutSize = CGSize.zero

    private(set) lazy var pan: SidewaysPanGestureRecognizer = {
        let pan = SidewaysPanGestureRecognizer(target: self, action: #selector(panned(_:)))
        pan.delegate = self
        return pan
    }()

    init(pages: [Page], selected: String) {
        self.pages = pages
        selectedPage = selected
        super.init(nibName: nil, bundle: nil)
        delegate = self
        viewControllers = pages.map(makeTab)
        selectedIndex = index(of: selected)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        tabBar.tintColor = .label
        view.addGestureRecognizer(pan)
        updateBars()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // Turned or unfolded mid-swipe: the distances were for the old width.
        if laidOutSize != view.bounds.size {
            laidOutSize = view.bounds.size
            land()
        }
    }

    private func index(of id: String) -> Int {
        pages.firstIndex { $0.id == id } ?? 0
    }

    // MARK: Bars

    /// Whether the tabs are in the iPhone Duo's side bar, rather than the app's own bar at the bottom.
    var showsSideBar = false {
        didSet { if showsSideBar != oldValue { updateBars() } }
    }

    private func updateBars() {
        guard isViewLoaded else { return }
        if #available(iOS 18.0, *) { setTabBarHidden(!showsSideBar, animated: false) }
        tabBar.isHidden = !showsSideBar
        for (page, controller) in zip(pages, viewControllers ?? []) where page.hasAddButton {
            (controller as? UINavigationController)?.setToolbarHidden(!showsSideBar, animated: false)
        }
    }

    private func makeTab(_ page: Page) -> UIViewController {
        var controller = page.content
        // The Duo's side bar stacks a page's bottom toolbar above the tabs, which is where the + goes, but only takes
        // it from a navigation controller.
        if #available(iOS 27.1, *), page.hasAddButton {
            let root = AddButtonPage(content: page.content) { [weak self] in self?.onAdd() }
            let navigation = UINavigationController(rootViewController: root)
            navigation.setNavigationBarHidden(true, animated: false)
            controller = navigation
        }
        controller.tabBarItem = UITabBarItem(title: page.title, image: page.image, selectedImage: nil)
        return controller
    }

    // MARK: Tapping

    /// Shows the tab the app asks for, as when its own tab bar is tapped or a link is opened.
    func select(_ id: String) {
        guard id != selectedPage else { return }
        selectedPage = id
        // A finger still down has lost the pages.
        if pan.state == .began || pan.state == .changed {
            pan.isEnabled = false
            pan.isEnabled = true
        }
        land()
        let index = index(of: id)
        if selectedIndex != index { selectedIndex = index }
    }

    func tabBarController(_: UITabBarController, shouldSelect _: UIViewController) -> Bool {
        land()
        return true
    }

    func tabBarController(_: UITabBarController, didSelect _: UIViewController) {
        report(selectedIndex)
    }

    private func report(_ index: Int) {
        guard pages.indices.contains(index), pages[index].id != selectedPage else { return }
        selectedPage = pages[index].id
        onSelect(selectedPage)
    }

    func tabBarController(
        _: UITabBarController, animationControllerForTransitionFrom _: UIViewController, to _: UIViewController
    ) -> UIViewControllerAnimatedTransitioning? {
        swipe ?? InstantTabSwitch()
    }

    func tabBarController(
        _: UITabBarController, interactionControllerFor animationController: UIViewControllerAnimatedTransitioning
    ) -> UIViewControllerInteractiveTransitioning? {
        animationController as? TabSwipe
    }

    // MARK: Swiping

    /// Where the pages are on screen: 0 is the first tab, and 1.5 halfway between the second and the third.
    private(set) var offset: CGFloat = 0

    var isSwiping: Bool { swipe != nil }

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
            if let swipe {
                let progress = swipe.catchPages()
                offset = CGFloat(swipe.from) + CGFloat(swipe.to - swipe.from) * progress
            } else {
                offset = CGFloat(selectedIndex)
            }
            drag = (index(of: selectedPage), offset)
            move(to: offset + forward * translation / width)

        case .changed:
            guard let drag else { return }
            move(to: drag.start + forward * translation / width)

        case .ended, .cancelled, .failed:
            guard let drag else { return }
            self.drag = nil
            let speed = state == .ended ? forward * velocity / width : 0
            let landing = PagerLanding.page(
                home: drag.home, from: drag.start, to: offset, velocity: speed,
                isFlick: state == .ended && abs(velocity) > 350, count: pages.count
            )
            settle(to: landing, velocity: speed)

        default:
            break
        }
    }

    private var isRightToLeft: Bool {
        view.effectiveUserInterfaceLayoutDirection == .rightToLeft
    }

    private func move(to wanted: CGFloat) {
        // No further than one page from where the finger left.
        let home = CGFloat(drag?.home ?? selectedIndex)
        offset = min(max(wanted, home - 1, 0), home + 1, CGFloat(pages.count - 1))

        if let swipe {
            let progress = (offset - CGFloat(swipe.from)) * CGFloat(swipe.to - swipe.from)
            if (0 ... 1).contains(progress) {
                swipe.place(progress)
                return
            }
            // On past one of its two pages: that one's open now, and the next is on its other side.
            complete(opened: progress > 1)
        }

        let from = selectedIndex
        let distance = offset - CGFloat(from)
        guard distance != 0 else { return }
        begin(from: from, to: from + (distance > 0 ? 1 : -1), progress: abs(distance))
    }

    private func begin(from: Int, to: Int, progress: CGFloat) {
        guard pages.indices.contains(to) else { return }
        let side: CGFloat = (to > from) == isRightToLeft ? -1 : 1
        let swipe = TabSwipe(from: from, to: to, side: side)
        self.swipe = swipe
        swipe.place(progress)
        selectedIndex = to
    }

    private func settle(to page: Int, velocity: CGFloat) {
        guard let swipe else {
            // The finger let go right on a page.
            if page != selectedIndex {
                begin(from: selectedIndex, to: page, progress: 0)
                settle(to: page, velocity: velocity)
            } else {
                report(page)
            }
            return
        }
        let direction = swipe.to - swipe.from
        let opens = (page - swipe.from) * direction > 0
        let end = opens ? swipe.to : swipe.from
        // Caught on its way to one page and flicked on towards the one beyond.
        let passesThrough = end != page
        swipe.settle(to: opens ? 1 : 0, velocity: velocity * CGFloat(direction), passesThrough: passesThrough) { [weak self, weak swipe] in
            guard let self, self.swipe === swipe else { return }
            self.complete(opened: opens)
            if passesThrough { self.settle(to: page, velocity: velocity) }
        }
        // On its way to the render server before the app hears of it, so what the app then does can't hold it up.
        CATransaction.flush()
        report(page)
    }

    private func complete(opened: Bool) {
        guard let swipe else { return }
        self.swipe = nil
        swipe.finish(opened: opened)
        let index = opened ? swipe.to : swipe.from
        offset = CGFloat(index)
        if selectedIndex != index {
            UIView.performWithoutAnimation { selectedIndex = index }
        }
    }

    /// Ends a swipe at once, on the page it was going to, or the one it left if the finger is still down.
    private func land() {
        drag = nil
        guard let swipe else { return }
        complete(opened: swipe.to == index(of: selectedPage))
        let index = index(of: selectedPage)
        if selectedIndex != index { selectedIndex = index }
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
        if isSwiping { return true }
        let room = pan.location(in: view).x - pan.translation(in: view).x
        return RowSwipeIntent.isForTabs(speed: abs(pan.velocity(in: view).x), room: room, width: view.bounds.width)
    }

    /// Opens the next tab if a swipe a transaction took turned out to be a flick. Returns whether it did.
    func takesFinishedRowSwipe(_ pan: UIPanGestureRecognizer, lasted: CFTimeInterval) -> Bool {
        let velocity = pan.velocity(in: view).x
        guard opensLeftward, !isSwiping, velocity < 0, RowSwipeIntent.wasForTabs(speed: abs(velocity), lasted: lasted) else { return false }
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
            if current is UISlider { return false }
            // On a page that was pushed, a swipe goes back.
            if let navigation = current as? UINavigationController, navigation.viewControllers.count > 1 {
                return false
            }
            responder = current.next
        }
        return true
    }

    func gestureRecognizerShouldBegin(_: UIGestureRecognizer) -> Bool {
        if isSwiping { return true }
        let velocity = pan.velocity(in: view).x, translation = pan.translation(in: view).x
        let leftward = (translation == 0 ? velocity : translation) < 0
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
}

#if DEBUG
/// `-measureTabs` swipes through the tabs and back a few times and measures how smoothly each swipe went: the frames
/// that came late and the longest wait for one. The results end up in a label for a UI test to read.
@MainActor
final class TabFrameMeter: NSObject {
    private static var shared: TabFrameMeter?

    private var last: CFTimeInterval?
    private var frames = 0
    private var late = 0
    private var longest: CFTimeInterval = 0

    static func run(_ pager: TabPagerController) {
        guard shared == nil, ProcessInfo.processInfo.arguments.contains("-measureTabs") else { return }
        let meter = TabFrameMeter()
        shared = meter
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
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

    private var results: [String] = []

    private func swipe(_ pager: TabPagerController, _ direction: CGFloat, _ name: String) async {
        (last, frames, late, longest) = (nil, 0, 0, 0)
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        try? await Task.sleep(nanoseconds: 100_000_000)
        let start = CACurrentMediaTime()
        pager.handlePan(state: .began, translation: direction * 10, velocity: direction * 600)
        let opening = CACurrentMediaTime() - start
        for step in 1 ... 12 {
            try? await Task.sleep(nanoseconds: 16_000_000)
            pager.handlePan(state: .changed, translation: direction * CGFloat(10 + step * 12), velocity: direction * 600)
        }
        pager.handlePan(state: .ended, translation: direction * 154, velocity: direction * 600)
        try? await Task.sleep(nanoseconds: 600_000_000)
        link.invalidate()
        results.append(String(format: "%@: %d shown, %d late, longest %.0f ms, opening the page %.0f ms, ended on %@", name, frames, late, longest * 1000, opening * 1000, pager.selectedPage))
        try? await Task.sleep(nanoseconds: 600_000_000)
    }

    @objc private func tick(_ link: CADisplayLink) {
        frames += 1
        if let last {
            let wait = link.timestamp - last
            longest = max(longest, wait)
            late += max(0, Int((wait / max(link.duration, 0.001)).rounded()) - 1)
        }
        last = link.timestamp
    }
}
#endif

/// A page with the + button in its toolbar, which the iPhone Duo's side bar stacks above the tabs.
@available(iOS 27.1, *)
private final class AddButtonPage: UIViewController {
    private let content: UIViewController

    init(content: UIViewController, onAdd: @escaping () -> Void) {
        self.content = content
        super.init(nibName: nil, bundle: nil)
        let add = UIBarButtonItem(primaryAction: UIAction(
            title: NSLocalizedString("Add New Transaction", comment: ""), image: UIImage(systemName: "plus")
        ) { _ in
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            onAdd()
        })
        add.visibilityPriority = .high
        toolbarItems = [add]
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        addChild(content)
        content.view.frame = view.bounds
        content.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(content.view)
        content.didMove(toParent: self)
    }
}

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
    let context: TabPageContext
    let onAdd: () -> Void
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
        controller.canSwipe = canSwipe
        controller.showsSideBar = context.usesVerticalBar
        controller.select(self.selection)
    }
}
