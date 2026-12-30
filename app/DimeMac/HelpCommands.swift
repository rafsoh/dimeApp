//
//  HelpCommands.swift
//  DimeMac
//
//  The Help menu: the iPhone's Settings links for reporting a bug, asking for a feature, rating, sharing, tipping and following.
//

import SwiftUI

struct HelpCommands: View {
    @Environment(\.openURL) private var openURL
    @Environment(\.openWindow) private var openWindow

    private static let store = "apps.apple.com/app/id1635280255"

    var body: some View {
        // The subjects are for whoever reads the emails, so they stay in English.
        Button("Report Bug") { write(subject: "Support Email") }
        Button("Feature Request") { write(subject: "Feature Request") }
        Divider()
        // Straight to the App Store rather than by way of the browser.
        Button("Rate on App Store") { open("macappstore://\(Self.store)?action=write-review") }
        if let url = URL(string: "https://\(Self.store)") {
            ShareLink("Share with Friends", item: url)
        }
        Button("Tip Jar") { openWindow(id: TipJarView.windowID) }
        Divider()
        Button("Follow Dime on X") { open("https://www.x.com/budgetwithdime") }
        Button("Follow Rafael on X") { open("https://www.x.com/rafsoh") }
    }

    private func open(_ address: String) {
        if let url = URL(string: address) { openURL(url) }
    }

    /// Opens an email in the person's own mail app, with what's needed to look into it. Nothing is sent until they do.
    private func write(subject: String) {
        let info = Bundle.main.infoDictionary
        let system = ProcessInfo.processInfo.operatingSystemVersion
        var components = URLComponents()
        components.scheme = "mailto"
        components.path = "rafasohhh@gmail.com"
        components.queryItems = [
            URLQueryItem(name: "subject", value: subject),
            URLQueryItem(name: "body", value: """
            Application Name: Dime for Mac |
            macOS: \(system.majorVersion).\(system.minorVersion).\(system.patchVersion) |
            Device Model: \(Self.model) |
            App Version: \(info?["CFBundleShortVersionString"] as? String ?? "?") |
            App Build: \(info?["CFBundleVersion"] as? String ?? "?") |
            --------------------------------------

            """),
        ]
        if let url = components.url { openURL(url) }
    }

    /// "Mac15,3".
    private static let model: String = {
        var size = 0
        guard sysctlbyname("hw.model", nil, &size, nil, 0) == 0, size > 0 else { return "Mac" }
        var bytes = [CChar](repeating: 0, count: size)
        guard sysctlbyname("hw.model", &bytes, &size, nil, 0) == 0 else { return "Mac" }
        return String(cString: bytes)
    }()
}
