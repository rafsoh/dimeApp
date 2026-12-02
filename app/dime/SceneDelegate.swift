//
//  SceneDelegate.swift
//  dime
//
//  Created by Rafael Soh on 24/8/22.
//

import Combine
import SwiftUI

class SceneDelegate: NSObject, UIWindowSceneDelegate {
    private let appLockVM = AppLockViewModel.shared
    private weak var windowScene: UIWindowScene?
    private weak var previousKeyWindow: UIWindow?
    private var appLockWindow: UIWindow?
    /// Shows `DataStatusToast` above everything but the app lock, sheets included. A band centred on the header row
    /// of the screen on top (see `DataStatusLayout`), rather than the whole screen: a window over the status bar
    /// would decide its style.
    private var statusWindow: UIWindow?
    private var statusLayoutSubscription: AnyCancellable?
    private var appLockSubscription: AnyCancellable?
    private var sceneIsActive = false

    // Not @Environment(\.openURL): this isn't a view, so SwiftUI never installs an environment here.
    // Opening the app's own link reaches the scene's onOpenURL handlers the same way.
    func scene(
        _ scene: UIScene,
        willConnectTo _: UISceneSession,
        options connectionOptions: UIScene.ConnectionOptions
    ) {
        if let windowScene = scene as? UIWindowScene {
            self.windowScene = windowScene
            showStatusWindow(in: windowScene)
            appLockSubscription = appLockVM.$isAppLockEnabled
                .combineLatest(appLockVM.$isAppUnLocked)
                .sink { [weak self] enabled, unlocked in
                    self?.updateAppLockWindow(enabled: enabled, unlocked: unlocked)
                }
        }

        if let shortcutItem = connectionOptions.shortcutItem {
            guard let url = URL(string: shortcutItem.type) else {
                return
            }

            UIApplication.shared.open(url)
        }
    }

    func sceneWillResignActive(_ scene: UIScene) {
        sceneIsActive = false
        appLockVM.sceneWillResignActive()
        updateAppLockWindow()
    }

    func sceneDidEnterBackground(_ scene: UIScene) {
        appLockVM.sceneDidEnterBackground()
        updateAppLockWindow()
    }

    func sceneWillEnterForeground(_ scene: UIScene) {
        appLockVM.sceneWillEnterForeground()
        updateAppLockWindow()
    }

    func sceneDidBecomeActive(_ scene: UIScene) {
        appLockVM.sceneDidBecomeActive()
        sceneIsActive = true
        updateAppLockWindow()
    }

    func sceneDidDisconnect(_ scene: UIScene) {
        statusWindow?.isHidden = true
        statusWindow = nil
        statusLayoutSubscription = nil
        appLockSubscription = nil
        appLockWindow?.isHidden = true
        appLockWindow = nil
        previousKeyWindow = nil
        windowScene = nil
        sceneIsActive = false
    }

    private func updateAppLockWindow() {
        updateAppLockWindow(enabled: appLockVM.isAppLockEnabled, unlocked: appLockVM.isAppUnLocked)
    }

    private func showStatusWindow(in windowScene: UIWindowScene) {
        let window = UIWindow(windowScene: windowScene)
        // Under the app lock, over the app and its sheets.
        window.windowLevel = UIWindow.Level(rawValue: UIWindow.Level.alert.rawValue - 1)
        window.backgroundColor = .clear
        // Touches go to the app beneath; the status is never a control.
        window.isUserInteractionEnabled = false
        window.accessibilityViewIsModal = false

        let host = UIHostingController(rootView: DataStatusToast(presenter: DataStatusPresenter.shared))
        host.view.backgroundColor = .clear
        // The band is placed by the header row's frame on screen; the screen's safe area mustn't move it again
        // (it pushed the toast 30 points below the row on iPhones with a Dynamic Island).
        if #available(iOS 16.4, *) {
            host.safeAreaRegions = []
        }
        window.rootViewController = host

        statusWindow = window
        layoutStatusWindow(row: DataStatusLayout.shared.row, animated: false)
        window.isHidden = false

        // @Published sends the new value before the property changes, so the value is passed along.
        statusLayoutSubscription = DataStatusLayout.shared.$row
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] row in
                self?.layoutStatusWindow(row: row, animated: true)
            }
    }

    /// The band's height; the toast is 40 points tall and centred in it.
    private static let statusBandHeight: CGFloat = 64

    private func layoutStatusWindow(row: CGRect?, animated: Bool) {
        guard let windowScene, let statusWindow else { return }

        let bounds = windowScene.coordinateSpace.bounds
        let frame: CGRect

        if let row {
            frame = CGRect(x: row.minX, y: row.midY - Self.statusBandHeight / 2, width: row.width, height: Self.statusBandHeight)
        } else {
            // No row yet, as while the store opens: where the log's search row will be, 20 points under the safe
            // area and 44 tall.
            let mainWindow = windowScene.windows.first { $0.windowLevel == .normal }
            let safeTop = mainWindow?.safeAreaInsets.top ?? windowScene.statusBarManager?.statusBarFrame.height ?? 0
            frame = CGRect(x: bounds.minX, y: safeTop + 20 + 22 - Self.statusBandHeight / 2, width: bounds.width, height: Self.statusBandHeight)
        }

        guard statusWindow.frame != frame else { return }

        if animated, !statusWindow.isHidden {
            UIView.animate(withDuration: 0.3, delay: 0, options: [.beginFromCurrentState, .curveEaseInOut]) {
                statusWindow.frame = frame
            }
        } else {
            statusWindow.frame = frame
        }
    }

    func windowScene(
        _: UIWindowScene,
        didUpdate _: UICoordinateSpace,
        interfaceOrientation _: UIInterfaceOrientation,
        traitCollection _: UITraitCollection
    ) {
        layoutStatusWindow(row: DataStatusLayout.shared.row, animated: false)
    }

    private func updateAppLockWindow(enabled: Bool, unlocked: Bool) {
        guard let windowScene else { return }

        guard enabled, !sceneIsActive || !unlocked else {
            let wasKeyWindow = appLockWindow?.isKeyWindow == true
            appLockWindow?.isHidden = true
            appLockWindow = nil
            if wasKeyWindow {
                let mainWindow = previousKeyWindow ?? windowScene.windows.first {
                    $0.windowLevel == .normal && !$0.isHidden
                }
                mainWindow?.makeKey()
            }
            previousKeyWindow = nil
            return
        }

        // A separate window also covers presented sheets and the app switcher snapshot.
        // Making it visible leaves the main window and its editor state in place.
        if appLockWindow == nil {
            let window = UIWindow(windowScene: windowScene)
            let colourScheme = UserDefaults(suiteName: "group.com.rafaelsoh.dime")?.integer(forKey: "colourScheme")
            window.overrideUserInterfaceStyle = colourScheme == 1 ? .light : colourScheme == 2 ? .dark : .unspecified
            window.windowLevel = .alert
            window.backgroundColor = UIColor(named: "PrimaryBackground") ?? .systemBackground
            window.rootViewController = UIHostingController(rootView: AppLockView().environmentObject(appLockVM))
            window.accessibilityViewIsModal = true
            appLockWindow = window
            window.isHidden = false
        }

        if sceneIsActive, appLockWindow?.isKeyWindow == false {
            previousKeyWindow = windowScene.keyWindow
            previousKeyWindow?.endEditing(true)
            appLockWindow?.makeKey()
        }
    }

    func windowScene(
        _: UIWindowScene,
        performActionFor shortcutItem: UIApplicationShortcutItem,
        completionHandler: @escaping (Bool) -> Void
    ) {
        guard let url = URL(string: shortcutItem.type) else {
            completionHandler(false)
            return
        }

        UIApplication.shared.open(url, options: [:], completionHandler: completionHandler)
    }
}
