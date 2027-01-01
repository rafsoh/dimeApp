//
//  Reminders.swift
//  DimeMac
//
//  Settings > Reminders: the daily check-in, upcoming charges, and when both arrive. The iPhone's own scheduler plans
//  them, along with the monthly reminders set on goals and debts. The settings are kept on this Mac.
//

import SwiftUI
import UserNotifications

/// Turns reminders on and off, and keeps what's planned up to date while Dime stays open.
@MainActor
final class MacReminders: ObservableObject {
    static let shared = MacReminders()

    /// True once someone has said no to notifications from Dime, here or in System Settings.
    @Published private(set) var isDenied = false
    @Published private(set) var daily = false
    @Published private(set) var charges = false
    /// Minutes after midnight.
    @Published private(set) var time = 20 * 60
    @Published private(set) var leadDays = NotificationScheduler.upcomingChargesLeadDaysDefault

    private var observers: [NSObjectProtocol] = []

    private init() {
        moveOldSettings()
        read()
    }

    func start() {
        guard observers.isEmpty else { return }
        // Dime can stay open for weeks on a Mac: each new day plans the charges that have come into range.
        observers = [NSNotification.Name.NSCalendarDayChanged, NSApplication.didBecomeActiveNotification].map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                Task { @MainActor in
                    MacReminders.shared.refreshPermission()
                    if name == .NSCalendarDayChanged { NotificationScheduler.shared.reschedule() }
                }
            }
        }
        refreshPermission()
        // The store opens in the background. Read before then it's empty, and every reminder would be cleared.
        let scheduler = NotificationScheduler.shared
        DataController.shared.whenStoreOpened {
            if DataController.shared.isStoreLoaded { scheduler.reschedule() }
        }
    }

    func setDaily(_ on: Bool) { set(daily: on, charges: charges) }
    func setCharges(_ on: Bool) { set(daily: daily, charges: on) }

    func setTime(_ minutes: Int) {
        store(time: minutes)
        read()
        NotificationScheduler.shared.reschedule()
    }

    func setLeadDays(_ days: Int) {
        dimeDefaults?.set(days, forKey: NotificationScheduler.upcomingChargesLeadDaysKey)
        read()
        NotificationScheduler.shared.reschedule()
    }

    /// Turning one on asks to send notifications first. If the answer is no, it stays off.
    private func set(daily: Bool, charges: Bool) {
        let turnsOn = (daily && !self.daily) || (charges && !self.charges)
        guard turnsOn else { return save(daily: daily, charges: charges) }
        askPermission { allowed in
            if allowed { self.save(daily: daily, charges: charges) }
        }
    }

    /// Asks the first time; after that, answers with what was chosen.
    func askPermission(then: @escaping @MainActor (Bool) -> Void) {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { allowed, _ in
            Task { @MainActor in
                self.isDenied = !allowed
                then(allowed)
            }
        }
    }

    func refreshPermission() {
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            let denied = settings.authorizationStatus == .denied
            Task { @MainActor in if self.isDenied != denied { self.isDenied = denied } }
        }
    }

    private func save(daily: Bool, charges: Bool) {
        store(daily: daily, charges: charges)
        read()
        NotificationScheduler.shared.reschedule()
    }

    private func store(daily: Bool, charges: Bool) {
        // The iPhone has one switch over both. Here it's on whenever either is.
        dimeDefaults?.set(daily || charges, forKey: "showNotifications")
        dimeDefaults?.set(daily, forKey: NotificationScheduler.dailyReminderKey)
        dimeDefaults?.set(charges, forKey: NotificationScheduler.upcomingChargesKey)
    }

    private func store(time minutes: Int) {
        dimeDefaults?.set(3, forKey: "notificationOption")
        dimeDefaults?.set(minutes / 60, forKey: "customHour")
        dimeDefaults?.set(minutes % 60, forKey: "customMinute")
    }

    private func read() {
        guard let defaults = dimeDefaults else { return }
        let isOn = defaults.bool(forKey: "showNotifications")
        daily = isOn && defaults.bool(forKey: NotificationScheduler.dailyReminderKey)
        charges = isOn && defaults.bool(forKey: NotificationScheduler.upcomingChargesKey)
        time = defaults.integer(forKey: "customHour") * 60 + defaults.integer(forKey: "customMinute")
        let range = NotificationScheduler.leadDaysRange
        let days = defaults.object(forKey: NotificationScheduler.upcomingChargesLeadDaysKey) as? Int
        leadDays = min(max(days ?? NotificationScheduler.upcomingChargesLeadDaysDefault, range.lowerBound), range.upperBound)
    }

    /// Once: the Mac's first daily reminder had settings of its own. Whatever was chosen there carries over, and
    /// charges start off, so nobody gets a reminder they didn't ask for.
    private func moveOldSettings() {
        guard let defaults = dimeDefaults, !defaults.bool(forKey: "macRemindersMoved") else { return }
        let old = UserDefaults.standard
        store(daily: old.bool(forKey: "macDailyReminder"), charges: false)
        store(time: old.object(forKey: "macDailyReminderTime") as? Int ?? 20 * 60)
        defaults.set(true, forKey: "macRemindersMoved")
    }

    static func timeText(_ minutes: Int) -> String {
        (Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: .now) ?? .now)
            .formatted(date: .omitted, time: .shortened)
    }

    static let times = Array(stride(from: 6 * 60, through: 23 * 60, by: 30))
}

struct ReminderSettings: View {
    @ObservedObject private var reminders = MacReminders.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            SettingsGroup(title: "Reminders") {
                SettingsRow(title: "Daily Check-in", detail: "A nudge to log the day's spending") {
                    Toggle("Daily Check-in", isOn: Binding(get: { reminders.daily }, set: { reminders.setDaily($0) }))
                        .labelsHidden()
                        .accessibilityIdentifier("dailyReminder")
                }
                SettingsRow(title: "Upcoming Charges", detail: "A heads-up before a recurring expense is logged") {
                    Toggle("Upcoming Charges", isOn: Binding(get: { reminders.charges }, set: { reminders.setCharges($0) }))
                        .labelsHidden()
                        .accessibilityIdentifier("chargeReminders")
                }
                SettingsRow(title: "Remind Me") {
                    MenuField(options: NotificationScheduler.leadDaysRange.map { ($0, Self.leadText($0)) },
                              selection: Binding(get: { reminders.leadDays }, set: { reminders.setLeadDays($0) }))
                        .frame(width: 160)
                        .disabled(!reminders.charges)
                }
                SettingsRow(title: "Time", detail: "Every reminder arrives at this time, including those set on goals and debts.") {
                    MenuField(options: times.map { ($0, MacReminders.timeText($0)) },
                              selection: Binding(get: { reminders.time }, set: { reminders.setTime($0) }))
                        .frame(width: 160)
                }
            }
            // Last, so the rows above stay where they are when it appears.
            if reminders.isDenied {
                SettingsGroup(title: "Notifications") {
                    SettingsRow(title: "Notifications are off for Dime", detail: "Allow them in System Settings to get reminders on this Mac.") {
                        Button("Open System Settings", action: openSystemSettings).buttonStyle(SecondaryButtonStyle())
                    }
                }
            }
        }
        .onAppear { reminders.refreshPermission() }
    }

    /// Every half hour, and the time that's set if it's another.
    private var times: [Int] {
        MacReminders.times.contains(reminders.time) ? MacReminders.times : (MacReminders.times + [reminders.time]).sorted()
    }

    private static func leadText(_ days: Int) -> String {
        switch days {
        case 0: return String(localized: "On the day")
        case 1: return String(localized: "1 day before")
        default: return String(localized: "\(days) days before")
        }
    }

    private func openSystemSettings() {
        let id = Bundle.main.bundleIdentifier ?? ""
        guard let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(id)") else { return }
        NSWorkspace.shared.open(url)
    }
}

/// The day of the month a goal or debt reminds on, or never: 0. For its editor.
struct ReminderDayField: View {
    @Binding var day: Int

    var body: some View {
        MenuField(options: Self.options, selection: $day)
            .accessibilityIdentifier("savingsReminder")
    }

    private static let options: [(Int, String)] = {
        let ordinal = NumberFormatter()
        ordinal.numberStyle = .ordinal
        return [(0, String(localized: "Never"))] + (1 ... 28).map { day in
            (day, String(localized: "Monthly on the \(ordinal.string(from: day as NSNumber) ?? String(day))"))
        }
    }()
}
