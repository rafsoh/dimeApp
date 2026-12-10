//
//  StartupIntroQueue.swift
//  dime
//

import Foundation

enum StartupIntro: Identifiable {
    case accounts
    case autoCategorise
    case savings
    case whatsNew([WhatsNewRelease])

    var id: String {
        switch self {
        case .accounts: return "accounts"
        case .autoCategorise: return "autoCategorise"
        case .savings: return "savings"
        case .whatsNew: return "whatsNew"
        }
    }

    private static let autoCategoriseSeenKey = "autoCategoriseIntroSeen"
    private static var defaults: UserDefaults {
        UserDefaults(suiteName: "group.com.rafaelsoh.dime") ?? .standard
    }

    static var hasSeenAutoCategorise: Bool {
        defaults.bool(forKey: autoCategoriseSeenKey)
    }

    func markSeen() {
        switch self {
        case .accounts:
            AccountsIntro.markSeen()
        case .autoCategorise:
            Self.defaults.set(true, forKey: Self.autoCategoriseSeenKey)
        case .savings:
            SavingsIntro.markSeen()
        case .whatsNew:
            WhatsNew.markSeen()
        }
    }
}

/// A single presentation slot for the app process. An interrupted or blocked launch can try again
/// once the home screen is ready. Dismissal, view recreation and foregrounding never refill the slot.
@MainActor
final class StartupIntroQueue {
    static let shared = StartupIntroQueue()

    private(set) var usedSlot = false

    func skipForOnboarding() {
        usedSlot = true
    }

    func takeNext(
        appVersion: String,
        accountsSeen: Bool,
        autoCategoriseSeen: Bool,
        supportsAutoCategorise: @autoclosure () -> Bool,
        savingsSeen: Bool,
        unseenReleases: @autoclosure () -> [WhatsNewRelease],
        forcedIntro: StartupIntro? = nil
    ) -> StartupIntro? {
        guard !usedSlot else { return nil }

        let intro: StartupIntro
        if let forcedIntro {
            intro = forcedIntro
        } else if !accountsSeen, appVersion.compare("3.1", options: .numeric) != .orderedAscending {
            intro = .accounts
        } else if !autoCategoriseSeen, appVersion == "3.1.1", supportsAutoCategorise() {
            intro = .autoCategorise
        } else if !savingsSeen, appVersion.compare("3.2", options: .numeric) != .orderedAscending {
            intro = .savings
        } else {
            let releases = unseenReleases()
            guard !releases.isEmpty else { return nil }
            intro = .whatsNew(releases)
        }

        usedSlot = true
        return intro
    }
}
