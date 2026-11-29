//
//  ReceiptCameraView.swift
//  dime
//
//  Feature Lab: the camera for scanning a receipt. It grows out of the + button, takes one photo, shows it
//  for a second look, and shrinks back into the button with it.
//

import AVFoundation
import SwiftUI
import UIKit

// MARK: - Access

enum ReceiptCameraAccess {
    /// Asks for the camera the first time. Calls back on the main thread with whether to open the camera, which
    /// explains itself when access was turned off before.
    static func prepare(_ open: @escaping (Bool) -> Void) {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { granted in
                DispatchQueue.main.async {
                    open(granted)
                }
            }
        default:
            open(true)
        }
    }
}

// MARK: - Camera

final class ReceiptCameraModel: NSObject, ObservableObject {
    enum Access {
        case authorized
        case denied
        /// No camera, as in the simulator.
        case unavailable
    }

    let access: Access
    let session = AVCaptureSession()
    /// Screenshots only: shown in place of the camera, which the simulator doesn't have.
    let demoPhoto: UIImage?

    @Published private(set) var isRunning = false
    @Published private(set) var hasTorch = false
    @Published private(set) var torchOn = false

    private let device: AVCaptureDevice?
    private let output = AVCapturePhotoOutput()
    /// The session's work happens here: starting it takes a moment, and would hold up the animation.
    private let queue = DispatchQueue(label: "com.rafaelsoh.dime.receipt-camera")
    private var configured = false
    private var pendingCapture: ((UIImage?) -> Void)?

    // Main thread only.
    private weak var previewLayer: AVCaptureVideoPreviewLayer?
    private var rotationCoordinator: AnyObject?
    private var rotationObservation: NSKeyValueObservation?

    /// The longest side of the photo kept. Plenty for reading a receipt, and a fraction of the memory.
    private static let maximumPhotoSide: CGFloat = 2400

    override init() {
        let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
        self.device = device

        #if DEBUG
        demoPhoto = ReceiptDemo.state != nil ? ReceiptDemo.photo : nil
        #else
        demoPhoto = nil
        #endif

        if demoPhoto != nil {
            access = .authorized
        } else if device == nil {
            access = .unavailable
        } else if AVCaptureDevice.authorizationStatus(for: .video) == .authorized {
            access = .authorized
        } else {
            access = .denied
        }

        super.init()
    }

    func start() {
        guard access == .authorized else {
            return
        }

        if demoPhoto != nil {
            hasTorch = true
            isRunning = true
            return
        }

        queue.async { [self] in
            configureIfNeeded()

            if !session.isRunning {
                session.startRunning()
            }

            let running = session.isRunning

            DispatchQueue.main.async { [self] in
                setUpRotation()

                withAnimation(.easeOut(duration: 0.3)) {
                    isRunning = running
                }
            }
        }
    }

    func stop() {
        queue.async { [self] in
            if let device, device.hasTorch, device.torchMode != .off, (try? device.lockForConfiguration()) != nil {
                device.torchMode = .off
                device.unlockForConfiguration()
            }

            if session.isRunning {
                session.stopRunning()
            }

            DispatchQueue.main.async { [self] in
                isRunning = false
                torchOn = false
            }
        }
    }

    func setTorch(_ on: Bool) {
        if demoPhoto != nil {
            torchOn = on
            return
        }

        queue.async { [self] in
            guard let device, device.hasTorch, (try? device.lockForConfiguration()) != nil else {
                return
            }

            device.torchMode = on ? .on : .off
            device.unlockForConfiguration()

            DispatchQueue.main.async { [self] in
                torchOn = on
            }
        }
    }

    /// Takes a photo, upright and scaled down. Calls back on the main thread, with nil when it failed.
    func capture(_ completion: @escaping (UIImage?) -> Void) {
        guard pendingCapture == nil else {
            return
        }

        if let demoPhoto {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                completion(demoPhoto)
            }
            return
        }

        pendingCapture = completion
        let angle = captureRotationAngle

        queue.async { [self] in
            if let connection = output.connection(with: .video) {
                if #available(iOS 17.0, *), let angle, connection.isVideoRotationAngleSupported(angle) {
                    connection.videoRotationAngle = angle
                } else if connection.isVideoOrientationSupported {
                    connection.videoOrientation = .portrait
                }
            }

            output.capturePhoto(with: AVCapturePhotoSettings(), delegate: self)
        }
    }

    /// The preview shows what the camera sees, upright however the device is held.
    func attach(_ layer: AVCaptureVideoPreviewLayer) {
        previewLayer = layer
        setUpRotation()
    }

    private func configureIfNeeded() {
        guard !configured, let device else {
            return
        }

        configured = true

        session.beginConfiguration()
        session.sessionPreset = .photo

        if let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) {
            session.addInput(input)
        }

        if session.canAddOutput(output) {
            session.addOutput(output)
            output.maxPhotoQualityPrioritization = .balanced
        }

        session.commitConfiguration()

        if (try? device.lockForConfiguration()) != nil {
            if device.isFocusModeSupported(.continuousAutoFocus) {
                device.focusMode = .continuousAutoFocus
            }

            // A receipt is held close.
            if device.isAutoFocusRangeRestrictionSupported {
                device.autoFocusRangeRestriction = .near
            }

            device.unlockForConfiguration()
        }

        let hasTorch = device.hasTorch

        DispatchQueue.main.async { [self] in
            self.hasTorch = hasTorch
        }
    }

    // Main thread.
    private func setUpRotation() {
        guard let previewLayer, let connection = previewLayer.connection else {
            return
        }

        if #available(iOS 17.0, *) {
            guard rotationCoordinator == nil, let device else {
                return
            }

            let coordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: previewLayer)
            rotationCoordinator = coordinator
            connection.videoRotationAngle = coordinator.videoRotationAngleForHorizonLevelPreview

            rotationObservation = coordinator.observe(\.videoRotationAngleForHorizonLevelPreview, options: [.new]) { [weak previewLayer] coordinator, _ in
                DispatchQueue.main.async {
                    previewLayer?.connection?.videoRotationAngle = coordinator.videoRotationAngleForHorizonLevelPreview
                }
            }
        } else if connection.isVideoOrientationSupported {
            connection.videoOrientation = .portrait
        }
    }

    // Main thread.
    private var captureRotationAngle: CGFloat? {
        if #available(iOS 17.0, *), let coordinator = rotationCoordinator as? AVCaptureDevice.RotationCoordinator {
            return coordinator.videoRotationAngleForHorizonLevelCapture
        }

        return nil
    }

    fileprivate static func downscaled(_ image: UIImage) -> UIImage {
        let longest = max(image.size.width, image.size.height)
        let scale = min(1, maximumPhotoSide / max(longest, 1))
        let size = CGSize(width: (image.size.width * scale).rounded(), height: (image.size.height * scale).rounded())

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true

        // Drawn upright, so everything after it can ignore the photo's orientation.
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }
}

extension ReceiptCameraModel: AVCapturePhotoCaptureDelegate {
    func photoOutput(_: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let image = error == nil ? photo.fileDataRepresentation().flatMap { UIImage(data: $0) }.map(Self.downscaled) : nil

        DispatchQueue.main.async { [self] in
            pendingCapture?(image)
            pendingCapture = nil
        }
    }
}

private struct ReceiptCameraPreview: UIViewRepresentable {
    let camera: ReceiptCameraModel

    final class PreviewView: UIView {
        override class var layerClass: AnyClass {
            AVCaptureVideoPreviewLayer.self
        }

        var previewLayer: AVCaptureVideoPreviewLayer {
            // swiftlint:disable:next force_cast
            layer as! AVCaptureVideoPreviewLayer
        }
    }

    func makeUIView(context _: Context) -> PreviewView {
        let view = PreviewView()
        view.backgroundColor = .black
        view.previewLayer.videoGravity = .resizeAspectFill
        view.previewLayer.session = camera.session
        camera.attach(view.previewLayer)
        return view
    }

    func updateUIView(_: PreviewView, context _: Context) {}
}

// MARK: - Shutter

/// A chrome-rimmed, candy-red shutter release that sinks when pressed.
struct ReceiptShutterButton: View {
    var isEnabled = true
    let action: () -> Void

    @State private var isPressed = false

    private static let size: CGFloat = 84

    var body: some View {
        ZStack {
            // Brushed-metal rim.
            Circle()
                .fill(AngularGradient(colors: [
                    Color(white: 0.96), Color(white: 0.62), Color(white: 0.9), Color(white: 0.5),
                    Color(white: 0.95), Color(white: 0.58), Color(white: 0.88), Color(white: 0.55), Color(white: 0.96),
                ], center: .center))
                .overlay {
                    Circle()
                        .strokeBorder(LinearGradient(colors: [.white.opacity(0.9), .black.opacity(0.45)], startPoint: .top, endPoint: .bottom), lineWidth: 1)
                }
                .shadow(color: .black.opacity(0.55), radius: 10, y: 5)

            // The groove the button sits in.
            Circle()
                .fill(Color.black.opacity(0.72))
                .overlay {
                    Circle()
                        .strokeBorder(LinearGradient(colors: [.black.opacity(0.8), .white.opacity(0.35)], startPoint: .top, endPoint: .bottom), lineWidth: 1.5)
                }
                .padding(7)

            // The button.
            Circle()
                .fill(RadialGradient(
                    colors: isPressed
                        ? [Color(hex: "F2675C"), Color(hex: "D23A32"), Color(hex: "8F1A15")]
                        : [Color(hex: "FF9183"), Color(hex: "F2473F"), Color(hex: "AE211B")],
                    center: UnitPoint(x: 0.38, y: 0.3),
                    startRadius: 1,
                    endRadius: 42
                ))
                .overlay {
                    Circle()
                        .strokeBorder(LinearGradient(colors: [.white.opacity(0.45), .black.opacity(0.3)], startPoint: .top, endPoint: .bottom), lineWidth: 1)
                }
                .overlay(alignment: .top) {
                    // Gloss.
                    Ellipse()
                        .fill(LinearGradient(colors: [.white.opacity(isPressed ? 0.35 : 0.7), .white.opacity(0)], startPoint: .top, endPoint: .bottom))
                        .frame(width: 36, height: 20)
                        .padding(.top, 5)
                }
                .padding(12)
                .shadow(color: .black.opacity(isPressed ? 0.15 : 0.5), radius: isPressed ? 1 : 4, y: isPressed ? 0.5 : 3)
                .scaleEffect(isPressed ? 0.9 : 1)
                .offset(y: isPressed ? 1.5 : 0)
        }
        .frame(width: Self.size, height: Self.size)
        .opacity(isEnabled ? 1 : 0.6)
        .contentShape(Circle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    let inside = hypot(value.location.x - Self.size / 2, value.location.y - Self.size / 2) < Self.size / 2 + 20

                    if inside != isPressed, isEnabled {
                        if inside {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        }

                        withAnimation(.spring(response: 0.18, dampingFraction: 0.6)) {
                            isPressed = inside
                        }
                    }
                }
                .onEnded { _ in
                    guard isPressed else {
                        return
                    }

                    UIImpactFeedbackGenerator(style: .rigid).impactOccurred()

                    withAnimation(.spring(response: 0.3, dampingFraction: 0.5)) {
                        isPressed = false
                    }

                    action()
                }
        )
        .accessibilityElement()
        .accessibilityLabel("Take Photo")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction {
            if isEnabled {
                action()
            }
        }
    }
}

/// The four corners of a viewfinder.
private struct ViewfinderCorners: Shape {
    var length: CGFloat = 30
    var radius: CGFloat = 20

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let length = min(length, rect.width / 2, rect.height / 2)
        let radius = min(radius, length)

        // Top left.
        path.move(to: CGPoint(x: rect.minX, y: rect.minY + length))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + radius))
        path.addQuadCurve(to: CGPoint(x: rect.minX + radius, y: rect.minY), control: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX + length, y: rect.minY))

        // Top right.
        path.move(to: CGPoint(x: rect.maxX - length, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - radius, y: rect.minY))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY + radius), control: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + length))

        // Bottom right.
        path.move(to: CGPoint(x: rect.maxX, y: rect.maxY - length))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - radius))
        path.addQuadCurve(to: CGPoint(x: rect.maxX - radius, y: rect.maxY), control: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX - length, y: rect.maxY))

        // Bottom left.
        path.move(to: CGPoint(x: rect.minX + length, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX + radius, y: rect.maxY))
        path.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.maxY - radius), control: CGPoint(x: rect.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - length))

        return path
    }
}

// MARK: - Screen

/// The camera, drawn over everything. It grows out of the + button when it appears.
struct ReceiptCameraView: View {
    /// The + button's frame in global coordinates.
    let source: CGRect
    let topEdge: CGFloat
    let bottomEdge: CGFloat
    /// Whether the camera has grown to fill the screen, for the app behind to sink back.
    @Binding var expanded: Bool
    /// Called with the photo once it's chosen, as the camera starts to shrink away.
    let onUse: (UIImage) -> Void
    /// Called once the camera is back inside the + button.
    let onFinish: () -> Void

    @StateObject private var camera = ReceiptCameraModel()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var buttonShown = true
    @State private var contentShown = false
    @State private var controlsShown = false
    @State private var photo: UIImage?
    @State private var photoShown = false
    @State private var reviewing = false
    @State private var closing = false
    @State private var capturing = false
    @State private var flash = false

    private var openAnimation: Animation {
        reduceMotion ? .easeInOut(duration: 0.3) : .spring(response: 0.55, dampingFraction: 0.84)
    }

    private var closeAnimation: Animation {
        reduceMotion ? .easeInOut(duration: 0.3) : .spring(response: 0.48, dampingFraction: 0.9)
    }

    /// Rounded like the screen, so the camera's corners meet the display's.
    private var screenRadius: CGFloat {
        if bottomEdge >= 30 {
            return 54
        } else if bottomEdge >= 20 {
            return 18
        } else {
            return 0
        }
    }

    var body: some View {
        GeometryReader { proxy in
            let origin = proxy.frame(in: .global).origin
            let full = CGRect(origin: .zero, size: proxy.size)
            let button = source.offsetBy(dx: -origin.x, dy: -origin.y)

            ZStack {
                // Keeps touches from reaching the app behind.
                Color.black
                    .opacity(expanded ? 0.3 : 0.001)

                portal(full: full, button: button)

                if let photo {
                    photoView(photo, full: full, button: button)
                }

                Color.white
                    .opacity(flash ? 0.85 : 0)
                    .allowsHitTesting(false)

                liveControls(full: full)
                    .opacity(controlsShown && !reviewing ? 1 : 0)
                    .allowsHitTesting(controlsShown && !reviewing)
                    .accessibilityHidden(!controlsShown || reviewing)

                reviewControls
                    .opacity(controlsShown && reviewing ? 1 : 0)
                    .offset(y: controlsShown && reviewing ? 0 : 40)
                    .allowsHitTesting(controlsShown && reviewing)
                    .accessibilityHidden(!controlsShown || !reviewing)
            }
            .frame(width: full.width, height: full.height)
        }
        .ignoresSafeArea()
        .statusBarHidden(expanded && !closing)
        .onAppear(perform: open)
        .accessibilityAddTraits(.isModal)
    }

    // MARK: Growing and shrinking

    /// The camera's window onto the screen: the + button when closed, the whole screen when open.
    private func portal(full: CGRect, button: CGRect) -> some View {
        let rect = expanded ? full : button
        let radius = expanded ? screenRadius : button.height / 2
        let scale = expanded ? 1 : max(button.width / max(full.width, 1), button.height / max(full.height, 1))
        let anchor = UnitPoint(x: button.midX / max(full.width, 1), y: button.midY / max(full.height, 1))

        return ZStack {
            ZStack {
                Color.black

                cameraContent

                if let photo {
                    // Behind the photo on review, its own colours, blurred.
                    Image(uiImage: photo)
                        .resizable()
                        .scaledToFill()
                        .frame(width: full.width, height: full.height)
                        .blur(radius: 50)
                        .overlay(Color.black.opacity(0.45))
                        .opacity(reviewing ? 1 : 0)
                        .clipped()
                }
            }
            .frame(width: full.width, height: full.height)
            .opacity(contentShown ? 1 : 0)
            .scaleEffect(scale, anchor: anchor)

            // The + button the camera grows out of.
            ZStack {
                Color.DarkBackground

                Image(systemName: "plus")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundColor(Color.LightIcon)
                    .rotationEffect(.degrees(buttonShown ? 0 : 90))
                    .scaleEffect(buttonShown ? 1 : 2.5)
                    .position(x: rect.midX, y: rect.midY)
            }
            .opacity(buttonShown ? 1 : 0)
        }
        .frame(width: full.width, height: full.height)
        .mask {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .frame(width: rect.width, height: rect.height)
                .position(x: rect.midX, y: rect.midY)
        }
    }

    private func open() {
        camera.start()

        #if DEBUG
        // Screenshots only: `opening` stretches the morph out, to catch it partway; `review` takes the photo.
        if ReceiptDemo.state == "opening" {
            withAnimation(.linear(duration: 20)) {
                expanded = true
                buttonShown = false
                contentShown = true
            }
            return
        }

        if ReceiptDemo.state == "review" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                capture()
            }
        }
        #endif

        withAnimation(openAnimation) {
            expanded = true
        }

        withAnimation(.easeOut(duration: 0.2)) {
            buttonShown = false
        }

        withAnimation(.easeOut(duration: 0.3).delay(0.06)) {
            contentShown = true
        }

        withAnimation(.spring(response: 0.5, dampingFraction: 0.78).delay(reduceMotion ? 0 : 0.22)) {
            controlsShown = true
        }
    }

    /// Shrinks back into the + button, with the photo when one was chosen.
    private func close(using chosen: UIImage? = nil) {
        guard !closing else {
            return
        }

        closing = true
        camera.stop()

        withAnimation(.easeIn(duration: 0.15)) {
            controlsShown = false
        }

        withAnimation(closeAnimation) {
            expanded = false
        }

        withAnimation(.easeIn(duration: 0.22).delay(chosen == nil ? 0 : 0.12)) {
            contentShown = false
        }

        withAnimation(.easeInOut(duration: 0.22).delay(0.2)) {
            buttonShown = true
            photoShown = false
        }

        if let chosen {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                onUse(chosen)
            }
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) {
            onFinish()
        }
    }

    // MARK: Camera

    @ViewBuilder
    private var cameraContent: some View {
        switch camera.access {
        case .authorized:
            if let demoPhoto = camera.demoPhoto {
                Image(uiImage: demoPhoto)
                    .resizable()
                    .scaledToFill()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
            } else {
                ReceiptCameraPreview(camera: camera)
                    .opacity(camera.isRunning ? 1 : 0)
                    .accessibilityHidden(true)
            }
        case .denied:
            accessMessage(
                title: "Dime can't use the camera",
                message: "Allow camera access in the Settings app to scan receipts.",
                showsSettings: true
            )
        case .unavailable:
            accessMessage(
                title: "This device doesn't have a camera",
                message: nil,
                showsSettings: false
            )
        }
    }

    private func accessMessage(title: LocalizedStringKey, message: LocalizedStringKey?, showsSettings: Bool) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "camera.fill")
                .font(.system(size: 40, weight: .semibold))
                .foregroundColor(.white.opacity(0.6))
                .padding(.bottom, 6)

            Text(title)
                .font(.app(.title3, weight: .semibold))
                .foregroundColor(.white)

            if let message {
                Text(message)
                    .font(.app(.body))
                    .foregroundColor(.white.opacity(0.7))
            }

            if showsSettings {
                Button {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                } label: {
                    Text("Open Settings")
                        .font(.app(.body, weight: .semibold))
                        .foregroundColor(.black)
                        .padding(.horizontal, 24)
                        .frame(height: 48)
                        .contentShape(Capsule())
                }
                .whiteGlassButtonStyle()
                .padding(.top, 10)
            }
        }
        .multilineTextAlignment(.center)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .padding(.horizontal, 40)
    }

    private func liveControls(full: CGRect) -> some View {
        let finderWidth = min(full.width * 0.78, 420)
        let finderHeight = min(finderWidth * 1.4, full.height - topEdge - bottomEdge - 260)

        return ZStack {
            if camera.access == .authorized {
                ViewfinderCorners()
                    .stroke(Color.white.opacity(0.9), style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                    .frame(width: finderWidth, height: max(finderHeight, 120))
                    .shadow(color: .black.opacity(0.35), radius: 6)
                    .scaleEffect(controlsShown ? 1 : 1.12)
                    .offset(y: -20)
                    .accessibilityHidden(true)
            }

            VStack(spacing: 14) {
                HStack {
                    circleButton(systemName: "xmark", label: "Close") {
                        close()
                    }

                    Spacer()

                    if camera.hasTorch {
                        circleButton(systemName: camera.torchOn ? "flashlight.on.fill" : "flashlight.off.fill", label: "Flashlight", isOn: camera.torchOn) {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            camera.setTorch(!camera.torchOn)
                        }
                    }
                }

                if camera.access == .authorized {
                    Text("Fit the whole receipt in the frame")
                        .font(.app(.subheadline, weight: .semibold))
                        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                        .foregroundColor(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                        .glassBackground(in: Capsule(), tint: Color.black.opacity(0.25), interactive: false, fallback: Color.black.opacity(0.45))
                }

                Spacer()

                ReceiptShutterButton(isEnabled: camera.isRunning && !capturing, action: capture)
                    .opacity(camera.access == .authorized ? 1 : 0)
                    .allowsHitTesting(camera.access == .authorized)
                    .scaleEffect(controlsShown ? 1 : 0.6)
            }
            .padding(.horizontal, 20)
            .padding(.top, max(topEdge, 20) + 8)
            .padding(.bottom, bottomEdge + 28)
            .offset(y: controlsShown ? 0 : 20)
        }
        .frame(width: full.width, height: full.height)
    }

    private func circleButton(systemName: String, label: LocalizedStringKey, isOn: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 17, weight: .semibold))
                .foregroundColor(isOn ? .black : .white)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassBackground(in: Circle(), tint: isOn ? Color.white.opacity(0.9) : Color.black.opacity(0.25), fallback: isOn ? Color.white : Color.black.opacity(0.45))
        .accessibilityLabel(label)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func capture() {
        guard !capturing, camera.isRunning else {
            return
        }

        capturing = true
        flash = true

        DispatchQueue.main.async {
            withAnimation(.easeOut(duration: 0.45)) {
                flash = false
            }
        }

        camera.capture { image in
            capturing = false

            guard let image else {
                UINotificationFeedbackGenerator().notificationOccurred(.error)
                return
            }

            camera.setTorch(false)

            // Laid exactly over the preview first, then lifted off it.
            photo = image
            photoShown = true

            DispatchQueue.main.async {
                withAnimation(reduceMotion ? .easeInOut(duration: 0.3) : .spring(response: 0.55, dampingFraction: 0.78)) {
                    reviewing = true
                }
            }
        }
    }

    // MARK: Review

    private func photoView(_ photo: UIImage, full: CGRect, button: CGRect) -> some View {
        let card = cardRect(for: photo, in: full)
        let rect = closing ? button : reviewing ? card : full
        let radius = closing ? button.height / 2 : reviewing ? 30 : screenRadius

        return Image(uiImage: photo)
            .resizable()
            .scaledToFill()
            .frame(width: rect.width, height: rect.height)
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(Color.white.opacity(reviewing && !closing ? 0.25 : 0), lineWidth: 1)
            }
            .shadow(color: .black.opacity(reviewing && !closing ? 0.5 : 0), radius: 30, y: 14)
            .position(x: rect.midX, y: rect.midY)
            .opacity(photoShown ? 1 : 0)
            .allowsHitTesting(false)
            .accessibilityLabel("Photo of your receipt")
    }

    /// Where the photo sits for its second look: as large as fits above the buttons, in its own shape.
    private func cardRect(for photo: UIImage, in full: CGRect) -> CGRect {
        let aspect = photo.size.height / max(photo.size.width, 1)
        let top = max(topEdge, 20) + 24
        let available = CGSize(width: min(full.width - 48, 520), height: full.height - top - bottomEdge - 150)

        var size = CGSize(width: available.width, height: available.width * aspect)

        if size.height > available.height {
            size = CGSize(width: available.height / aspect, height: available.height)
        }

        return CGRect(
            x: (full.width - size.width) / 2,
            y: top + (available.height - size.height) / 2,
            width: size.width,
            height: size.height
        )
    }

    private var reviewControls: some View {
        VStack(spacing: 18) {
            Spacer()

            Label("Read on your iPhone with Apple Intelligence", systemImage: "sparkles")
                .font(.app(.footnote, weight: .medium))
                .foregroundColor(.white.opacity(0.7))
                .multilineTextAlignment(.center)

            HStack(spacing: 12) {
                Button(action: retake) {
                    Text("Retake")
                        .font(.app(.body, weight: .semibold))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 54)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .glassBackground(in: Capsule(), tint: Color.white.opacity(0.12), fallback: Color.white.opacity(0.18))

                Button {
                    guard let photo else {
                        return
                    }

                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    close(using: photo)
                } label: {
                    Text("Use Photo")
                        .font(.app(.body, weight: .semibold))
                        .foregroundColor(.black)
                        .frame(maxWidth: .infinity)
                        .frame(height: 54)
                        .contentShape(Capsule())
                }
                .whiteGlassButtonStyle()
            }
            .frame(maxWidth: 520)
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .padding(.horizontal, 24)
        .padding(.bottom, bottomEdge + 20)
    }

    private func retake() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()

        withAnimation(reduceMotion ? .easeInOut(duration: 0.3) : .spring(response: 0.5, dampingFraction: 0.86)) {
            reviewing = false
        }

        // Sinks back onto the preview, then gives way to it.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            guard !reviewing, !closing else {
                return
            }

            withAnimation(.easeOut(duration: 0.25)) {
                photoShown = false
            }

            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                if !reviewing, !closing {
                    photo = nil
                }
            }
        }
    }
}
