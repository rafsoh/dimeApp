//
//  DimeMacApp.swift
//  DimeMac
//
//  The native Mac app. For now it only opens the same store as the iPhone app and shows whether the Mac can
//  reach it: the app group, iCloud (CloudKit) and the synced settings. Screens come in later phases.
//

import SwiftUI

@main
struct DimeMacApp: App {
    @StateObject private var dataController = DataController.shared

    var body: some Scene {
        WindowGroup("Dime") {
            StoreCheckView()
                .environment(\.managedObjectContext, dataController.container.viewContext)
                .environmentObject(dataController)
                .frame(minWidth: 520, minHeight: 420)
        }
        .windowResizability(.contentMinSize)
    }

    init() {
        // A Mac has no "protected data" lock like an iPhone's: files are readable whenever the user is signed in.
        DataController.isProtectedDataAvailable = { true }
    }
}
