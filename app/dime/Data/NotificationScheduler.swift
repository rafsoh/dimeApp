//
//  NotificationScheduler.swift
//  dime
//
//  Reminders, on iPhone, iPad and Mac. Each device keeps its own settings and sends its own.
//

import CoreData
import Foundation
import UserNotifications

/// Owns every local notification Dime sends: the daily check-in and reminders for upcoming recurring expenses.
/// Each reschedule clears all pending requests and adds them again from the current settings and data.
final class NotificationScheduler {
  static let shared = NotificationScheduler()

  static let dailyReminderKey = "dailyReminderEnabled"
  static let dailyReminderDefault = true
  static let upcomingChargesKey = "upcomingChargeRemindersEnabled"
  static let upcomingChargesDefault = true
  static let upcomingChargesLeadDaysKey = "upcomingChargeLeadDays"
  static let upcomingChargesLeadDaysDefault = 1
  static let leadDaysRange = 0 ... 7

  private static let dailyIdentifier = "daily-check-in"
  private static let upcomingPrefix = "upcoming-charge-"
  /// iOS keeps at most 64 pending requests per app; one is the daily check-in.
  private static let upcomingLimit = 60
  /// How far ahead charges are looked up. Anything later is picked up on a later reschedule.
  private static let lookaheadDays = 62

  private let defaults = UserDefaults(suiteName: "group.com.rafaelsoh.dime")!
  private let center = UNUserNotificationCenter.current()
  private var pendingReschedule: DispatchWorkItem?
  private var observer: NSObjectProtocol?

  private init() {
    // Adding, editing, deleting or syncing a recurring expense changes which reminders are due.
    observer = NotificationCenter.default.addObserver(
      forName: .NSManagedObjectContextObjectsDidChange,
      object: DataController.shared.container.viewContext,
      queue: .main
    ) { [weak self] note in
      guard Self.touchesTransactions(note) else { return }
      self?.scheduleDebouncedReschedule()
    }
  }

  /// Rebuilds every pending notification. Safe to call from any thread.
  func reschedule() {
    DispatchQueue.main.async { [self] in
      pendingReschedule?.cancel()
      pendingReschedule = nil
      rescheduleNow()
    }
  }

  private func scheduleDebouncedReschedule() {
    pendingReschedule?.cancel()
    let work = DispatchWorkItem { [weak self] in self?.rescheduleNow() }
    pendingReschedule = work
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
  }

  /// Tries left to read the recurring transactions after the file couldn't be read.
  private var readRetriesLeft = 3

  /// The recurring transactions upcoming-charge reminders come from, or nil when they can't be read. Read before
  /// any reminder is removed: a failed read used to clear every reminder and add none back (DIME-IOS-90).
  private func recurringTransactionsForReminders() -> [Transaction]? {
    let request = DataController.shared.fetchRequestForRecurringTransactions()
    let context = DataController.shared.container.viewContext

    do {
      let transactions = try context.retryingTransientReadFailure(entity: request.entityName, operation: "fetch") {
        try context.fetch(request)
      }
      readRetriesLeft = 3
      return transactions
    } catch {
      // The file can be unreadable for a few seconds as a Mac wakes; the reminders stay as they were till then.
      if DataIntegrityLog.isTransientReadFailure(error), readRetriesLeft > 0 {
        readRetriesLeft -= 1
        DataIntegrityLog.breadcrumb("reminders wait for a readable store", numbers: ["retriesLeft": readRetriesLeft])
        scheduleRetry()
      } else {
        readRetriesLeft = 3
        DataIntegrityLog.readFailed(error, entity: request.entityName, operation: "fetch", function: "addUpcomingChargeReminders")
      }
      return nil
    }
  }

  private func scheduleRetry() {
    pendingReschedule?.cancel()
    let work = DispatchWorkItem { [weak self] in self?.rescheduleNow() }
    pendingReschedule = work
    DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: work)
  }

  private func rescheduleNow() {
    let wantsUpcomingCharges = defaults.bool(forKey: "showNotifications") && bool(Self.upcomingChargesKey, default: Self.upcomingChargesDefault)
    var recurring: [Transaction] = []

    if wantsUpcomingCharges {
      guard let transactions = recurringTransactionsForReminders() else {
        return
      }
      recurring = transactions
    }

    center.removeAllPendingNotificationRequests()

    let time = deliveryTime()

    // Each goal's or debt's reminder was asked for on its own, so it doesn't wait for the Notifications switch.
    let savingsReminders = addSavingsReminders(at: time)

    guard defaults.bool(forKey: "showNotifications") else {
      return
    }

    if bool(Self.dailyReminderKey, default: Self.dailyReminderDefault) {
      addDailyReminder(at: time)
    }

    if bool(Self.upcomingChargesKey, default: Self.upcomingChargesDefault) {
      addUpcomingChargeReminders(for: recurring, at: time, limit: max(0, Self.upcomingLimit - savingsReminders))
    }
  }

  // MARK: Daily check-in

  private func addDailyReminder(at time: DateComponents) {
    let content = UNMutableNotificationContent()
    content.title = String(localized: "Keep the streak going!")
    content.subtitle = String(localized: "Remember to input your expenses today.")
    content.sound = .default
    content.threadIdentifier = Self.dailyIdentifier

    let trigger = UNCalendarNotificationTrigger(dateMatching: time, repeats: true)
    center.add(UNNotificationRequest(identifier: Self.dailyIdentifier, content: content, trigger: trigger))
  }

  // MARK: Upcoming charges

  private struct UpcomingCharge {
    let transaction: Transaction
    let chargeDay: Date
    let fireDate: Date
  }

  private func addUpcomingChargeReminders(for recurring: [Transaction], at time: DateComponents, limit: Int) {
    let leadDays = min(max(integer(Self.upcomingChargesLeadDaysKey, default: Self.upcomingChargesLeadDaysDefault), Self.leadDaysRange.lowerBound), Self.leadDaysRange.upperBound)

    let calendar = Calendar.current
    let now = Date.now
    let startOfToday = calendar.startOfDay(for: now)

    guard let horizon = calendar.date(byAdding: .day, value: Self.lookaheadDays + leadDays, to: startOfToday) else {
      return
    }

    var seen = Set<UUID>()
    var charges: [UpcomingCharge] = []

    for transaction in recurring {
      // Repeating transfers, such as saving towards a goal, aren't charges.
      guard !transaction.income, !transaction.isTransfer, (1 ... 3).contains(transaction.recurringType) else { continue }

      // Sync can leave duplicate copies of a recurring transaction under the same id; only the first counts.
      if let id = transaction.id, !seen.insert(id).inserted { continue }

      // Same rule the Log and Insights use for when a recurring transaction next lands.
      var day = calendar.startOfDay(for: transaction.wrappedDate > now ? transaction.wrappedDate : transaction.nextTransactionDate)

      while day < horizon {
        if let fireDate = fireDate(for: day, leadDays: leadDays, time: time, calendar: calendar), fireDate > now {
          charges.append(UpcomingCharge(transaction: transaction, chargeDay: day, fireDate: fireDate))
        }

        guard let next = transaction.recurrenceDate(after: day), next > day else { break }
        day = calendar.startOfDay(for: next)
      }
    }

    charges.sort { $0.fireDate < $1.fireDate }

    for charge in charges.prefix(limit) {
      add(charge, leadDays: leadDays, calendar: calendar)
    }
  }

  private func fireDate(for chargeDay: Date, leadDays: Int, time: DateComponents, calendar: Calendar) -> Date? {
    guard let reminderDay = calendar.date(byAdding: .day, value: -leadDays, to: chargeDay) else {
      return nil
    }

    return calendar.date(bySettingHour: time.hour ?? 8, minute: time.minute ?? 0, second: 0, of: reminderDay)
  }

  private func add(_ charge: UpcomingCharge, leadDays: Int, calendar: Calendar) {
    let transaction = charge.transaction
    let name = transaction.displayTitle
    let currencyCode = transaction.currencyCode ?? CurrencyConverter.currentMainCurrency()
    let showCents = defaults.object(forKey: "showCents") == nil ? true : defaults.bool(forKey: "showCents")
    let amount = MoneyFormatter.string(transaction.amount, currencyCode: currencyCode, showCents: showCents)

    let content = UNMutableNotificationContent()
    content.sound = .default
    content.threadIdentifier = "upcoming-charges"

    switch leadDays {
    case 0:
      content.title = String(localized: "Due today: \(name)")
      content.body = String(localized: "\(amount) will be added to your log today.")
    case 1:
      content.title = String(localized: "Due tomorrow: \(name)")
      content.body = String(localized: "\(amount) will be added to your log tomorrow.")
    default:
      let dateString = charge.chargeDay.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
      content.title = String(localized: "Due in \(leadDays) days: \(name)")
      content.body = String(localized: "\(amount) will be added to your log on \(dateString).")
    }

    let components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: charge.fireDate)
    let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)

    let dayKey = calendar.dateComponents([.year, .month, .day], from: charge.chargeDay)
    let identifier = Self.upcomingPrefix
      + (transaction.id?.uuidString ?? transaction.objectID.uriRepresentation().absoluteString)
      + "-\(dayKey.year ?? 0)-\(dayKey.month ?? 0)-\(dayKey.day ?? 0)"

    center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: trigger))
  }

  // MARK: Goals and debts

  private static let savingsPrefix = "savings-reminder-"

  /// A monthly reminder for each goal and debt that has one, until the goal is reached or the debt paid off.
  /// Returns how many it added.
  private func addSavingsReminders(at time: DateComponents) -> Int {
    let days = SavingsReminders.all()
    guard !days.isEmpty else { return 0 }

    let dataController = DataController.shared
    let converter = dataController.currencyConverter
    let mainFormatter = BudgetFormatter.current
    var added = 0

    for account in dataController.accounts(of: .goal) + dataController.accounts(of: .debt) {
      guard let day = days[account.key], (1 ... 28).contains(day) else { continue }
      // Its amounts are in its own currency.
      let formatter = mainFormatter.inCurrency(of: account)

      let content = UNMutableNotificationContent()
      content.sound = .default
      content.threadIdentifier = "savings-reminders"

      if account.isDebt {
        guard !account.debtStatus(using: converter).isPaidOff else { continue }

        content.title = String(localized: "\(account.wrappedName) payment")
        content.body = account.paymentAmount > 0
          ? String(localized: "\(formatter.money(account.paymentAmount)) is due. Log it in Dime once it's paid.")
          : String(localized: "Log a payment in Dime once you've made one.")
      } else {
        let progress = account.goalProgress(using: converter)
        guard account.repeatsMonthly || !progress.isReached else { continue }

        content.title = String(localized: "Put money towards \(account.wrappedName)")
        if account.repeatsMonthly, progress.hasTarget {
          content.body = String(localized: "\(formatter.money(account.targetAmount)) this month keeps it on track.")
        } else if let perMonth = progress.perMonth {
          content.body = String(localized: "About \(formatter.approx(perMonth)) this month keeps it on track.")
        } else {
          content.body = String(localized: "\(formatter.money(progress.remaining)) to go.")
        }
      }

      var components = DateComponents()
      components.day = day
      components.hour = time.hour ?? 8
      components.minute = time.minute ?? 0

      let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: true)
      center.add(UNNotificationRequest(identifier: Self.savingsPrefix + account.key, content: content, trigger: trigger))
      added += 1
    }

    return added
  }

  /// Asks to send notifications, if it hasn't yet, then schedules them again. For a reminder set on a goal or debt.
  func requestAuthorizationAndReschedule() {
    center.requestAuthorization(options: [.alert, .badge, .sound]) { [weak self] _, _ in
      self?.reschedule()
    }
  }

  // MARK: Helpers

  /// The hour and minute picked on the Notifications page: 8:00 AM, 8:00 PM or a custom time.
  private func deliveryTime() -> DateComponents {
    var components = DateComponents()

    switch integer("notificationOption", default: 1) {
    case 2:
      components.hour = 20
      components.minute = 0
    case 3 where defaults.object(forKey: "customHour") != nil && defaults.object(forKey: "customMinute") != nil:
      components.hour = defaults.integer(forKey: "customHour")
      components.minute = defaults.integer(forKey: "customMinute")
    default:
      components.hour = 8
      components.minute = 0
    }

    return components
  }

  private func bool(_ key: String, default value: Bool) -> Bool {
    defaults.object(forKey: key) == nil ? value : defaults.bool(forKey: key)
  }

  private func integer(_ key: String, default value: Int) -> Int {
    defaults.object(forKey: key) == nil ? value : defaults.integer(forKey: key)
  }

  private static func touchesTransactions(_ note: Notification) -> Bool {
    let keys = [NSInsertedObjectsKey, NSUpdatedObjectsKey, NSDeletedObjectsKey, NSRefreshedObjectsKey]

    return keys.contains { key in
      guard let objects = note.userInfo?[key] as? Set<NSManagedObject> else { return false }
      // Goals and debts carry their reminders' wording and when they stop.
      return objects.contains { $0 is Transaction || $0 is Account }
    }
  }
}
