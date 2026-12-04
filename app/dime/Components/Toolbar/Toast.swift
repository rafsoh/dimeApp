import SwiftUI

/// A toast: the glass capsule that floats at the top of the screen, above the app and every sheet.
///
/// There is one place toasts appear, `ToastWindow`: a band at the top of the screen, level with the header row
/// of the tabs (the log's search button, a sheet's close button). It never moves with tabs or sheets, and never
/// takes touches. Anything can show one through `Toasts.shared`.
struct ToastMessage: Equatable {
    var title: LocalizedStringKey
    /// Nil shows a spinner, for something in progress.
    var systemImage: String?
    var color: Color
    /// Compared to tell one toast from another; also used in breadcrumbs.
    var id: String

    init(_ title: LocalizedStringKey, systemImage: String?, color: Color, id: String) {
        self.title = title
        self.systemImage = systemImage
        self.color = color
        self.id = id
    }

    /// Something the person needs to fix before going on, such as a missing amount or name.
    static func problem(_ title: String, systemImage: String) -> ToastMessage {
        ToastMessage(LocalizedStringKey(title), systemImage: systemImage, color: Color.AlertRed, id: "problem." + title)
    }

    /// Something that went through, such as a category added.
    static func done(_ title: String, systemImage: String = "checkmark.circle.fill") -> ToastMessage {
        ToastMessage(LocalizedStringKey(title), systemImage: systemImage, color: Color.IncomeGreen, id: "done." + title)
    }

    static func == (lhs: ToastMessage, rhs: ToastMessage) -> Bool {
        lhs.id == rhs.id
    }
}

/// What the toast window shows. A brief toast (`show`) goes over the lasting status (`setStatus`), such as the
/// data status while Dime opens or syncs, which comes back once the brief one has gone.
final class Toasts: ObservableObject {
    static let shared = Toasts()

    @Published private(set) var current: ToastMessage?

    private var brief: ToastMessage?
    private var status: ToastMessage?
    private var hideBrief: DispatchWorkItem?

    /// Shows `message` for `duration` seconds. Showing the same message again keeps it up for longer.
    func show(_ message: ToastMessage, for duration: TimeInterval = 2) {
        hideBrief?.cancel()
        brief = message
        publish()

        let work = DispatchWorkItem { [weak self] in
            self?.brief = nil
            self?.publish()
        }
        hideBrief = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }

    /// Something red the person has to fix: a missing amount, a duplicate name.
    func showProblem(_ title: String, systemImage: String) {
        show(.problem(title, systemImage: systemImage))
    }

    /// The lasting status, or nil for none. Shown whenever no brief toast is.
    func setStatus(_ message: ToastMessage?) {
        status = message
        publish()
    }

    private func publish() {
        let next = brief ?? status
        guard next != current else {
            return
        }

        withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
            current = next
        }
    }
}

/// The capsule itself. Opaque, with a shadow, since it floats over whatever is under the header row: a title,
/// a picker, a button.
struct ToastCapsule: View {
    let message: ToastMessage

    /// A capsule at one line; long text, such as the offline status, wraps to a second.
    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 20, style: .continuous)
    }

    var body: some View {
        HStack(spacing: 8) {
            if let systemImage = message.systemImage {
                Image(systemName: systemImage)
                    .font(.app(.subheadline, weight: .semibold))
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            } else {
                ProgressView()
                    .progressViewStyle(.circular)
                    .tint(message.color)
                    .controlSize(.small)
            }

            Text(message.title)
                .font(.app(.body, weight: .semibold))
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .minimumScaleFactor(0.8)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundColor(message.color)
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .frame(minHeight: 40)
        .background(shape.fill(message.color.opacity(0.12)))
        .glassBackground(in: shape, tint: message.color.opacity(0.25), interactive: false, fallback: Color.SecondaryBackground)
        // Under the glass, so nothing beneath shows through it.
        .background(shape.fill(Color.PrimaryBackground))
        .overlay(shape.strokeBorder(message.color.opacity(0.3), lineWidth: 1))
        .shadow(color: Color.black.opacity(0.12), radius: 10, x: 0, y: 4)
        .accessibilityElement(children: .combine)
    }
}

/// The content of the toast window: the current toast, centred in the band.
struct ToastBand: View {
    @ObservedObject var toasts: Toasts
    @AppStorage("colourScheme", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) private var colourScheme: Int = 0

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                if let message = toasts.current {
                    ToastCapsule(message: message)
                        // Clear of the 44-point buttons at each end of a header row, about 30 points in.
                        .frame(maxWidth: min(320, max(180, proxy.size.width - 2 * (30 + 44 + 8))))
                        .transition(AnyTransition.opacity.combined(with: .move(edge: .top)))
                        .id(message.id)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .preferredColorScheme(colourScheme == 1 ? .light : colourScheme == 2 ? .dark : nil)
    }
}

/// The window toasts appear in: a band across the top of the screen, centred on the tabs' header row, 20 points
/// under the safe area and 44 tall. It sits above the app and its sheets and under the app lock. Only the band,
/// not the whole screen, so the status bar keeps the app's style.
final class ToastWindow: UIWindow {
    static let bandHeight: CGFloat = 64
    /// Where the header row's centre is, below the top of the safe area.
    static let headerRowCentre: CGFloat = 20 + 22

    init(scene: UIWindowScene) {
        super.init(windowScene: scene)
        windowLevel = UIWindow.Level(rawValue: UIWindow.Level.alert.rawValue - 1)
        backgroundColor = .clear
        // Touches go to the app beneath; a toast is never a control.
        isUserInteractionEnabled = false
        accessibilityViewIsModal = false

        let host = UIHostingController(rootView: ToastBand(toasts: Toasts.shared))
        host.view.backgroundColor = .clear
        // The band is placed against the screen's safe area here; inside it, that safe area mustn't apply again.
        if #available(iOS 16.4, *) {
            host.safeAreaRegions = []
        }
        rootViewController = host
        layoutBand()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Places the band from the app window's safe area. Call when the screen's size or safe area may have changed.
    func layoutBand() {
        guard let scene = windowScene else { return }

        let bounds = scene.coordinateSpace.bounds
        let appWindow = scene.windows.first { $0.windowLevel == .normal }
        let insets = appWindow?.safeAreaInsets ?? UIEdgeInsets(top: scene.statusBarManager?.statusBarFrame.height ?? 0, left: 0, bottom: 0, right: 0)
        // Between the side safe areas too, so the toast is centred on the app beside the iPhone Duo's side bar.
        let band = CGRect(
            x: bounds.minX + insets.left,
            y: insets.top + Self.headerRowCentre - Self.bandHeight / 2,
            width: bounds.width - insets.left - insets.right,
            height: Self.bandHeight
        )

        if frame != band {
            frame = band
        }
    }
}

#if DEBUG
extension Toasts {
    /// `-screenshotToast problem|done|hidden|saved|syncing|synced|offline|syncProblem` holds that toast up for a
    /// minute, shown 3 seconds after launch so a sheet opened by another launch argument is up first. For screenshots.
    func showScreenshotToastIfAsked() {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "-screenshotToast"), index + 1 < arguments.count else { return }

        let message: ToastMessage?
        switch arguments[index + 1] {
        case "problem": message = .problem("Missing Amount", systemImage: "centsign.circle")
        case "done": message = .done("Added Groceries")
        case "hidden": message = .done("Suggestions Hidden", systemImage: "eye.slash")
        case "saved": message = .done("Image Saved")
        case "syncing": message = DataStatusPresenter.Status.syncing.toast
        case "synced": message = DataStatusPresenter.Status.synced.toast
        case "offline": message = DataStatusPresenter.Status.offline.toast
        case "syncProblem": message = DataStatusPresenter.Status.syncProblem.toast
        default: message = nil
        }

        guard let message else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            self.show(message, for: 60)
        }
    }
}
#endif
