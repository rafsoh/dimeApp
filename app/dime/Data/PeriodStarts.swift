//
//  PeriodStarts.swift
//  dime
//
//  Keeps the start of week and start of month the same on someone's devices, so a budget or a month shows the same
//  figures on each. They go through iCloud key-value storage, like the main currency. Only these two settings change:
//  never a transaction, a budget or a balance.
//

import Foundation

enum PeriodStart: String, CaseIterable {
    case week = "firstWeekday"
    case month = "firstDayOfMonth"

    /// What each device starts with, which says nothing about what the person wants.
    var untouched: Int { 1 }

    func isValid(_ value: Int) -> Bool {
        switch self {
        case .week: return (1 ... 7).contains(value)
        case .month: return (1 ... 28).contains(value) || value == lastDayOfMonthStartDay
        }
    }

    /// When this device's value was chosen, in seconds since 1970. Nothing means nobody has chosen it.
    var chosenKey: String { rawValue + "ChosenAt" }
    var iCloudKey: String { "periodStart." + rawValue }
}

enum PeriodStarts {
    struct Choice: Equatable {
        let value: Int
        let chosenAt: Double
    }

    enum Step: Equatable {
        case nothing
        /// Use the other device's value here.
        case adopt(Choice)
        /// Send this device's value to the others.
        case publish(Choice)
    }

    /// The Mac hears of changes made through this instance alone, so its views share it.
    static let defaults = UserDefaults(suiteName: "group.com.rafaelsoh.dime")

    /// For a value chosen before choices were dated: older than any dated one, and the iPhone's before the Mac's.
    #if os(macOS)
    static let undated: Double = 1
    #else
    static let undated: Double = 2
    #endif

    // MARK: Rules

    /// The latest choice wins. A device where nobody chose takes the other's value, and never sends its own. With the
    /// same date on both, iCloud's stays, so two devices can't keep swapping.
    static func step(here: Choice?, iCloud: Choice?) -> Step {
        guard let iCloud else { return here.map(Step.publish) ?? .nothing }
        guard let here else { return .adopt(iCloud) }
        if here == iCloud { return .nothing }
        return here.chosenAt > iCloud.chosenAt ? .publish(here) : .adopt(iCloud)
    }

    /// This device's choice, or nil when it still has what it started with.
    static func choice(_ setting: PeriodStart, in defaults: UserDefaults) -> Choice? {
        guard let value = defaults.object(forKey: setting.rawValue) as? Int, setting.isValid(value) else { return nil }
        if let chosenAt = defaults.object(forKey: setting.chosenKey) as? Double { return Choice(value: value, chosenAt: chosenAt) }
        return value == setting.untouched ? nil : Choice(value: value, chosenAt: undated)
    }

    /// Stores a choice made in Settings, dated after the last one known here even if this device's clock is behind.
    static func store(_ value: Int, for setting: PeriodStart, in defaults: UserDefaults, now: Date = .now) -> Choice? {
        guard setting.isValid(value) else { return nil }
        let last = choice(setting, in: defaults)?.chosenAt ?? 0
        let new = Choice(value: value, chosenAt: max(now.timeIntervalSince1970, last + 1))
        keep(new, for: setting, in: defaults)
        return new
    }

    static func keep(_ choice: Choice, for setting: PeriodStart, in defaults: UserDefaults) {
        defaults.set(choice.chosenAt, forKey: setting.chosenKey)
        if defaults.object(forKey: setting.rawValue) as? Int != choice.value { defaults.set(choice.value, forKey: setting.rawValue) }
    }

    static func decode(_ stored: Any?, for setting: PeriodStart) -> Choice? {
        guard let stored = stored as? [String: Any], let value = stored["value"] as? Int, let chosenAt = stored["at"] as? Double,
              setting.isValid(value), chosenAt.isFinite, chosenAt > 0 else { return nil }
        return Choice(value: value, chosenAt: chosenAt)
    }

    static func encode(_ choice: Choice) -> [String: Any] { ["value": choice.value, "at": choice.chosenAt] }

    // MARK: Syncing

    private static var observer: NSObjectProtocol?

    /// Off for tests and demo data, which must not reach iCloud.
    private static var isSyncing: Bool { observer != nil }

    /// Called once at launch, on the main thread, after a new install has its starting values.
    static func start() {
        guard observer == nil else { return }
        // Delivered on the queue that posts it. Only the default store posts this, so it isn't named here: naming it
        // would create it on the main thread, which can wait on the system's sync daemon (DIME-IOS-W).
        observer = NotificationCenter.default.addObserver(forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification, object: nil, queue: nil) { notification in
            let changed = notification.userInfo?[NSUbiquitousKeyValueStoreChangedKeysKey] as? [String] ?? []
            guard PeriodStart.allCases.contains(where: { changed.contains($0.iCloudKey) }) else { return }
            compare()
        }
        DispatchQueue.global(qos: .utility).async {
            NSUbiquitousKeyValueStore.default.synchronize()
            compare()
        }
    }

    /// Settings' own change.
    static func choose(_ value: Int, for setting: PeriodStart) {
        guard let defaults, let choice = store(value, for: setting, in: defaults), isSyncing else { return }
        publish(choice, for: setting)
    }

    /// Reads iCloud off the main thread, and changes the settings on it, since views read them.
    private static func compare() {
        let store = NSUbiquitousKeyValueStore.default
        let iCloud = PeriodStart.allCases.map { ($0, decode(store.object(forKey: $0.iCloudKey), for: $0)) }

        DispatchQueue.main.async {
            guard let defaults else { return }
            var changed = false
            for (setting, stored) in iCloud {
                switch step(here: choice(setting, in: defaults), iCloud: stored) {
                case .nothing: break
                case let .publish(choice): publish(choice, for: setting)
                case let .adopt(choice):
                    changed = changed || defaults.object(forKey: setting.rawValue) as? Int != choice.value
                    keep(choice, for: setting, in: defaults)
                }
            }
            if changed { WidgetReloader.reloadAll() }
        }
    }

    private static func publish(_ choice: Choice, for setting: PeriodStart) {
        DispatchQueue.global(qos: .utility).async {
            NSUbiquitousKeyValueStore.default.set(encode(choice), forKey: setting.iCloudKey)
        }
    }
}
