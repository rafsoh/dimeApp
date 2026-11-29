//
//  ReceiptCameraView.swift
//  dime
//
//  Feature Lab: the camera for scanning a receipt. It grows out of the + button, takes one photo, shows it
//  for a second look, and shrinks back into the button with it.
//

import AVFoundation
import PhotosUI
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

// MARK: - Photo

/// A photo of a receipt, with the smaller copies the screen draws while it animates.
struct ReceiptPhoto {
    /// Upright and at most 2400 points on its longest side, for reading.
    let full: UIImage
    /// Small enough to move around the screen smoothly.
    let display: UIImage
    /// A handful of pixels, drawn stretched as a blurred backdrop without a blur.
    let backdrop: UIImage

    /// Takes a moment, so call it off the main thread.
    static func make(from image: UIImage) -> ReceiptPhoto {
        let full = downscaled(image, longestSide: 2400)

        return ReceiptPhoto(
            full: full,
            display: downscaled(full, longestSide: 1100),
            backdrop: downscaled(full, longestSide: 28)
        )
    }

    /// Also draws it upright, so everything after it can ignore the photo's orientation.
    static func downscaled(_ image: UIImage, longestSide: CGFloat) -> UIImage {
        let longest = max(image.size.width, image.size.height)
        let scale = min(1, longestSide / max(longest, 1))
        let size = CGSize(width: max(1, (image.size.width * scale).rounded()), height: max(1, (image.size.height * scale).rounded()))

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true

        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }

    /// Makes it on a background queue, and calls back on the main thread.
    static func make(from image: UIImage, completion: @escaping (ReceiptPhoto) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let photo = make(from: image)

            DispatchQueue.main.async {
                completion(photo)
            }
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
    private var pendingCapture: ((ReceiptPhoto?) -> Void)?

    // Main thread only.
    private weak var previewLayer: AVCaptureVideoPreviewLayer?
    private var rotationCoordinator: AnyObject?
    private var rotationObservation: NSKeyValueObservation?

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
    func capture(_ completion: @escaping (ReceiptPhoto?) -> Void) {
        guard pendingCapture == nil else {
            return
        }

        if let demoPhoto {
            ReceiptPhoto.make(from: demoPhoto, completion: completion)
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

}

extension ReceiptCameraModel: AVCapturePhotoCaptureDelegate {
    func photoOutput(_: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let image = error == nil ? photo.fileDataRepresentation().flatMap { UIImage(data: $0) }.map { ReceiptPhoto.make(from: $0) } : nil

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

/// A white disc in a white ring, as in the Camera app. The disc shrinks a little while it's pressed.
struct ReceiptShutterButton: View {
    var isEnabled = true
    let action: () -> Void

    @State private var isPressed = false

    private static let size: CGFloat = 76

    var body: some View {
        ZStack {
            Circle()
                .strokeBorder(Color.white, lineWidth: 4)

            Circle()
                .fill(Color.white)
                .padding(8)
                .scaleEffect(isPressed ? 0.86 : 1)
        }
        .frame(width: Self.size, height: Self.size)
        .shadow(color: .black.opacity(0.25), radius: 12)
        .opacity(isEnabled ? 1 : 0.5)
        .contentShape(Circle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    let inside = hypot(value.location.x - Self.size / 2, value.location.y - Self.size / 2) < Self.size / 2 + 20

                    if inside != isPressed, isEnabled {
                        withAnimation(.spring(response: 0.2, dampingFraction: 0.7)) {
                            isPressed = inside
                        }
                    }
                }
                .onEnded { _ in
                    guard isPressed else {
                        return
                    }

                    UIImpactFeedbackGenerator(style: .rigid).impactOccurred()

                    withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) {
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

private extension View {
    /// A round glass button, as the system draws them: clear, or white while `isOn`.
    @ViewBuilder func cameraGlassButton(isOn: Bool = false, large: Bool = false) -> some View {
        if #available(iOS 26.0, *) {
            Group {
                if isOn {
                    buttonStyle(.glassProminent)
                        .tint(.white)
                        .foregroundStyle(.black)
                } else {
                    buttonStyle(.glass)
                        .foregroundStyle(.white)
                }
            }
            .buttonBorderShape(.circle)
            .controlSize(large ? .extraLarge : .large)
        } else {
            // Scanning needs Apple Intelligence, which is iOS 26 and later.
            buttonStyle(.plain)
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

/// The camera, drawn over everything. A plain black shape grows out of the + button, and the camera fades in
/// once it fills the screen: moving only a shape keeps the morph smooth.
struct ReceiptCameraView: View {
    /// The + button's frame in global coordinates.
    let source: CGRect
    /// The + button's colour, which the camera grows out of and shrinks back into.
    var sourceColor = Color.DarkBackground
    let topEdge: CGFloat
    let bottomEdge: CGFloat
    /// Called with the photo once it's chosen and the camera is back inside the + button.
    let onUse: (UIImage) -> Void
    /// Called once the camera is back inside the + button.
    let onFinish: () -> Void

    @StateObject private var camera = ReceiptCameraModel()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var expanded = false
    @State private var previewShown = false
    @State private var controlsShown = false
    @State private var photo: ReceiptPhoto?
    @State private var photoShown = false
    /// A photo from the library has no frame to lift off, so it appears straight in its card.
    @State private var photoFromLibrary = false
    @State private var reviewing = false
    @State private var closing = false
    @State private var capturing = false
    @State private var flash = false

    private var openAnimation: Animation {
        reduceMotion ? .easeInOut(duration: 0.25) : .spring(response: 0.45, dampingFraction: 0.86)
    }

    private var closeAnimation: Animation {
        reduceMotion ? .easeInOut(duration: 0.25) : .spring(response: 0.4, dampingFraction: 0.92)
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
            let shape = expanded ? full : button

            ZStack {
                // Keeps touches from reaching the app behind.
                Color.black
                    .opacity(expanded ? 0.25 : 0.001)

                // The + button itself, turning black as it fills the screen.
                RoundedRectangle(cornerRadius: expanded ? screenRadius : min(button.width, button.height) / 2, style: .continuous)
                    .fill(expanded ? Color.black : sourceColor)
                    .frame(width: shape.width, height: shape.height)
                    .position(x: shape.midX, y: shape.midY)

                cameraContent
                    .frame(width: full.width, height: full.height)
                    .clipShape(RoundedRectangle(cornerRadius: screenRadius, style: .continuous))
                    .opacity(previewShown ? 1 : 0)

                if let photo {
                    backdrop(photo, full: full)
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
        // The status bar stays: hiding it changes the top safe area, and the whole app jumped with it.
        .ignoresSafeArea()
        .onAppear(perform: open)
        .accessibilityAddTraits(.isModal)
    }

    // MARK: Growing and shrinking

    private func open() {
        camera.start()

        #if DEBUG
        // Screenshots only: `opening` stretches the morph out, to catch it partway; `review` takes the photo.
        if ReceiptDemo.state == "opening" {
            withAnimation(.linear(duration: 20)) {
                expanded = true
            }
            return
        }

        if ReceiptDemo.state == "review" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                capture()
            }
        }

        if ReceiptDemo.state == "library" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                useLibraryPhoto(ReceiptDemo.photo)
            }
        }
        #endif

        withAnimation(openAnimation) {
            expanded = true
        }

        // Once the shape has all but filled the screen.
        withAnimation(.easeOut(duration: 0.2).delay(reduceMotion ? 0.1 : 0.3)) {
            previewShown = true
        }

        withAnimation(.spring(response: 0.42, dampingFraction: 0.82).delay(reduceMotion ? 0.1 : 0.28)) {
            controlsShown = true
        }
    }

    /// Shrinks back into the + button, with the photo when one was chosen.
    private func close(using chosen: ReceiptPhoto? = nil) {
        guard !closing else {
            return
        }

        closing = true

        withAnimation(.easeIn(duration: 0.12)) {
            controlsShown = false
            previewShown = false
        }

        withAnimation(closeAnimation) {
            expanded = false
        }

        // The photo gives way to the + button's colour as it lands.
        withAnimation(.easeIn(duration: 0.14).delay(0.2)) {
            photoShown = false
        }

        // After the animation, so logging the receipt and switching tabs can't make it stutter. The shape is the
        // + button's colour by now, and gives way to the button itself.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            camera.stop()

            if let chosen {
                onUse(chosen.full)
            }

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

            VStack(spacing: 0) {
                HStack {
                    circleButton(systemName: "xmark", label: "Close") {
                        close()
                    }

                    Spacer()
                }

                Spacer()

                // The flashlight and the photo library either side of the shutter, clear of the Duo's side bar
                // and any camera in the screen.
                HStack(spacing: 0) {
                    Group {
                        if camera.hasTorch {
                            circleButton(systemName: camera.torchOn ? "flashlight.on.fill" : "flashlight.off.fill", label: "Flashlight", large: true, isOn: camera.torchOn) {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                camera.setTorch(!camera.torchOn)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)

                    ReceiptShutterButton(isEnabled: camera.isRunning && !capturing, action: capture)
                        .opacity(camera.access == .authorized ? 1 : 0)
                        .allowsHitTesting(camera.access == .authorized)
                        .scaleEffect(controlsShown ? 1 : 0.6)

                    Group {
                        if #available(iOS 16.0, *) {
                            ReceiptLibraryButton(onPick: useLibraryPhoto)
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, max(topEdge, 20) + 8)
            .padding(.bottom, bottomEdge + 28)
            .offset(y: controlsShown ? 0 : 20)
        }
        .frame(width: full.width, height: full.height)
    }

    private func circleButton(systemName: String, label: LocalizedStringKey, large: Bool = false, isOn: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: large ? 20 : 17, weight: .semibold))
                .frame(width: large ? 28 : 22, height: large ? 28 : 22)
        }
        .cameraGlassButton(isOn: isOn, large: large)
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

        camera.capture { captured in
            capturing = false

            guard let captured, !closing else {
                if captured == nil {
                    UINotificationFeedbackGenerator().notificationOccurred(.error)
                }
                return
            }

            camera.setTorch(false)

            // Laid exactly over the preview first, then lifted off it.
            photoFromLibrary = false
            photo = captured
            photoShown = true

            DispatchQueue.main.async {
                withAnimation(reduceMotion ? .easeInOut(duration: 0.3) : .spring(response: 0.5, dampingFraction: 0.8)) {
                    reviewing = true
                }
            }
        }
    }

    private func useLibraryPhoto(_ image: UIImage) {
        ReceiptPhoto.make(from: image) { picked in
            guard !closing else {
                return
            }

            camera.setTorch(false)
            photoFromLibrary = true
            photo = picked
            photoShown = false
            reviewing = true

            withAnimation(reduceMotion ? .easeInOut(duration: 0.25) : .spring(response: 0.42, dampingFraction: 0.82)) {
                photoShown = true
            }
        }
    }

    // MARK: Review

    /// The photo's own colours behind its card: a tiny copy drawn stretched, which looks blurred without the
    /// cost of blurring.
    private func backdrop(_ photo: ReceiptPhoto, full: CGRect) -> some View {
        Image(uiImage: photo.backdrop)
            .resizable()
            .interpolation(.high)
            .scaledToFill()
            .frame(width: full.width, height: full.height)
            .overlay(Color.black.opacity(0.45))
            .clipShape(RoundedRectangle(cornerRadius: screenRadius, style: .continuous))
            .opacity(reviewing && photoShown && !closing ? 1 : 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func photoView(_ photo: ReceiptPhoto, full: CGRect, button: CGRect) -> some View {
        let card = cardRect(for: photo.display, in: full)
        let rect = closing ? button : reviewing || photoFromLibrary ? card : full
        let radius = closing ? min(button.width, button.height) / 2 : reviewing || photoFromLibrary ? 30 : screenRadius
        let lifted = reviewing && !closing

        return Image(uiImage: photo.display)
            .resizable()
            .scaledToFill()
            .frame(width: rect.width, height: rect.height)
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(Color.white.opacity(lifted ? 0.25 : 0), lineWidth: 1)
            }
            .shadow(color: .black.opacity(lifted ? 0.45 : 0), radius: lifted ? 24 : 0, y: lifted ? 12 : 0)
            .scaleEffect(photoFromLibrary && !photoShown && !closing ? 0.94 : 1)
            .position(x: rect.midX, y: rect.midY)
            .opacity(photoShown ? 1 : 0)
            .allowsHitTesting(false)
            .accessibilityLabel("Photo of your receipt")
    }

    /// Where the photo sits for its second look: as large as fits above the buttons, in its own shape.
    private func cardRect(for photo: UIImage, in full: CGRect) -> CGRect {
        let aspect = photo.size.height / max(photo.size.width, 1)
        let top = max(topEdge, 20) + 24
        let available = CGSize(width: min(full.width - 48, 520), height: full.height - top - bottomEdge - 120)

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
        VStack {
            Spacer()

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

        if photoFromLibrary {
            // Nothing to sink back onto: it just goes.
            withAnimation(.easeOut(duration: 0.22)) {
                photoShown = false
                reviewing = false
            }

            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                if !reviewing, !closing {
                    photo = nil
                    photoFromLibrary = false
                }
            }
            return
        }

        withAnimation(reduceMotion ? .easeInOut(duration: 0.3) : .spring(response: 0.45, dampingFraction: 0.86)) {
            reviewing = false
        }

        // Sinks back onto the preview, then gives way to it.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.32) {
            guard !reviewing, !closing else {
                return
            }

            withAnimation(.easeOut(duration: 0.2)) {
                photoShown = false
            }

            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                if !reviewing, !closing {
                    photo = nil
                }
            }
        }
    }
}

/// Picks a photo of a receipt from the library, such as a screenshot of a bill or a bank statement.
@available(iOS 16.0, *)
private struct ReceiptLibraryButton: View {
    let onPick: (UIImage) -> Void

    @State private var item: PhotosPickerItem?

    var body: some View {
        PhotosPicker(selection: $item, matching: .images) {
            Image(systemName: "photo.on.rectangle")
                .font(.system(size: 20, weight: .semibold))
                .frame(width: 28, height: 28)
        }
        .cameraGlassButton(large: true)
        .accessibilityLabel("Choose a Photo")
        .onChange(of: item) { picked in
            guard let picked else {
                return
            }

            item = nil

            Task {
                guard let data = try? await picked.loadTransferable(type: Data.self), let image = UIImage(data: data) else {
                    await MainActor.run {
                        UINotificationFeedbackGenerator().notificationOccurred(.error)
                    }
                    return
                }

                await MainActor.run {
                    onPick(image)
                }
            }
        }
    }
}
