//
//  SettingsNotificationView.swift
//  dime
//
//  Created by Rafael Soh on 5/11/23.
//

import CoreData
import Foundation
import SwiftUI
import UserNotifications

struct SettingsNotificationsView: View {
  @Environment(\.presentationMode) var presentationMode: Binding<PresentationMode>

  @AppStorage("showNotifications", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime"))
  var showNotifications: Bool = false
  @AppStorage("notificationsEnabled", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime"))
  var notificationsEnabled: Bool = true
  @AppStorage(NotificationScheduler.dailyReminderKey, store: UserDefaults(suiteName: "group.com.rafaelsoh.dime"))
  var dailyReminder: Bool = NotificationScheduler.dailyReminderDefault
  @AppStorage(NotificationScheduler.upcomingChargesKey, store: UserDefaults(suiteName: "group.com.rafaelsoh.dime"))
  var upcomingCharges: Bool = NotificationScheduler.upcomingChargesDefault
  @AppStorage(NotificationScheduler.upcomingChargesLeadDaysKey, store: UserDefaults(suiteName: "group.com.rafaelsoh.dime"))
  var leadDays: Int = NotificationScheduler.upcomingChargesLeadDaysDefault

  @State var option = 1
  @State var customTime = Date.now

  var center = UNUserNotificationCenter.current()

  var body: some View {
    VStack(spacing: 0) {
      VStack(spacing: 0) {
        Toggle(isOn: Binding(get: { showNotifications }, set: { _ in toggleNotifications() })) {
          Text("Enable Notifications")
            .font(.app(.body))
            .foregroundColor(Color.PrimaryText)
        }
        .tint(.green)
        .frame(minHeight: .settingsRowHeight)
      }
      .settingsSectionRows()

      if showNotifications {
        remindersSection

        if dailyReminder || upcomingCharges {
          timeSection
        }

        if upcomingCharges {
          upcomingChargesSection
        }
      }
    }
    .modifier(SettingsSubviewModifier(title: "Notifications"))
    .onChange(of: dailyReminder) { _ in
      NotificationScheduler.shared.reschedule()
    }
    .onChange(of: upcomingCharges) { _ in
      NotificationScheduler.shared.reschedule()
    }
    .onChange(of: leadDays) { _ in
      NotificationScheduler.shared.reschedule()
    }
  }

  // MARK: Sections

  private var remindersSection: some View {
    VStack(spacing: 0) {
      SettingsSectionHeader("Reminders")

      VStack(spacing: 0) {
        NotificationToggleRow(
          title: "Daily Check-in",
          subtitle: "A nudge to log the day's spending",
          isOn: $dailyReminder.animation(.easeInOut(duration: 0.2))
        )

        Divider()

        NotificationToggleRow(
          title: "Upcoming Charges",
          subtitle: "A heads-up before a recurring expense is logged",
          isOn: $upcomingCharges.animation(.easeInOut(duration: 0.2))
        )
      }
      .settingsSectionRows()
    }
    .padding(.top, .settingsHeaderSpacing)
  }

  private var timeSection: some View {
    VStack(spacing: 0) {
      SettingsSectionHeader("Time")

      NotificationTimeRows(option: $option, customTime: $customTime)
      .onChange(of: option) { newValue in
        UserDefaults(suiteName: "group.com.rafaelsoh.dime")!.set(
          option, forKey: "notificationOption")

        if newValue == 3 {
          storeCustomTime()
        }

        NotificationScheduler.shared.reschedule()
      }
      .onChange(of: customTime) { _ in
        storeCustomTime()
        NotificationScheduler.shared.reschedule()
      }
      .onAppear(perform: loadTime)

      SettingsSectionFooter(timeFooter)
    }
    .padding(.top, .settingsHeaderSpacing)
  }

  private var upcomingChargesSection: some View {
    VStack(spacing: 0) {
      SettingsSectionHeader("Upcoming Charges")

      VStack(spacing: 0) {
        HStack(spacing: 12) {
          Text("Remind Me")
            .font(.app(.body))
            .foregroundColor(Color.PrimaryText)
            .lineLimit(1)

          Spacer(minLength: 4)

          LeadDaysStepper(days: $leadDays)
        }
        .frame(maxWidth: .infinity, minHeight: .settingsRowHeight)
      }
      .settingsSectionRows()

      SettingsSectionFooter("Covers recurring expenses. Reminders are planned a couple of months ahead and refresh whenever you open Dime.")
    }
    .padding(.top, .settingsHeaderSpacing)
  }

  private var timeFooter: LocalizedStringKey {
    if dailyReminder && upcomingCharges {
      return "Check-ins and charge reminders both arrive at this time."
    } else if dailyReminder {
      return "Your check-in arrives at this time every day."
    } else {
      return "Charge reminders arrive at this time."
    }
  }

  // MARK: Actions

  private func storeCustomTime() {
    let components = Calendar.current.dateComponents([.hour, .minute], from: customTime)
    let defaults = UserDefaults(suiteName: "group.com.rafaelsoh.dime")!
    defaults.set(components.hour!, forKey: "customHour")
    defaults.set(components.minute!, forKey: "customMinute")
  }

  private func loadTime() {
    let defaults = UserDefaults(suiteName: "group.com.rafaelsoh.dime")!

    if defaults.object(forKey: "notificationOption") != nil {
      option = defaults.integer(forKey: "notificationOption")
    }

    if defaults.object(forKey: "customHour") != nil, defaults.object(forKey: "customMinute") != nil {
      var components = DateComponents()
      components.hour = defaults.integer(forKey: "customHour")
      components.minute = defaults.integer(forKey: "customMinute")
      customTime = Calendar.current.date(from: components)!
    }
  }

  func toggleNotifications() {
    if showNotifications {
      withAnimation(.easeInOut(duration: 0.2)) {
        showNotifications.toggle()
      }
      // Clears the daily reminders and upcoming charges, but keeps each goal's and debt's reminder: those were
      // set on the goal or debt, not with this switch.
      NotificationScheduler.shared.reschedule()
    } else {
      center.getNotificationSettings { settings in
        if settings.authorizationStatus == .notDetermined {
          center.requestAuthorization(options: [.alert, .badge, .sound]) { success, error in
            if success {
              withAnimation(.easeInOut(duration: 0.2)) {
                showNotifications.toggle()
                NotificationScheduler.shared.reschedule()
              }
            } else if let error = error {
              print(error.localizedDescription)
              notificationsEnabled = false
            }
          }
        } else if settings.authorizationStatus == .denied {
          notificationsEnabled = false

          DispatchQueue.main.async {
            if let settingsURL = URL(string: UIApplication.openSettingsURLString) {
              UIApplication.shared.open(settingsURL)
            }
          }

        } else {
          withAnimation(.easeInOut(duration: 0.2)) {
            showNotifications.toggle()
            if showNotifications {
              NotificationScheduler.shared.reschedule()
            }
          }
        }
      }
    }
  }
}

struct NotificationToggleRow: View {
  let title: LocalizedStringKey
  let subtitle: LocalizedStringKey
  @Binding var isOn: Bool

  var body: some View {
    Toggle(isOn: $isOn) {
      VStack(alignment: .leading, spacing: 2) {
        Text(title)
          .font(.app(.body))
          .foregroundColor(Color.PrimaryText)

        Text(subtitle)
          .font(.app(.footnote, weight: .medium))
          .foregroundColor(Color.SubtitleText)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
    .tint(.green)
    .padding(.vertical, 10)
    .frame(minHeight: .settingsRowHeight)
  }
}

/// When reminders arrive: the morning, the evening or a time of the person's own.
struct NotificationTimeRows: View {
  @Binding var option: Int
  @Binding var customTime: Date

  @Namespace private var animation

  var body: some View {
    VStack(spacing: 0) {
      row(1, title: "Every morning (8:00 AM)")

      Divider()

      row(2, title: "Every evening (8:00 PM)")

      Divider()

      row(3, title: "Custom Time")
    }
    .settingsSectionRows()
  }

  private func row(_ value: Int, title: LocalizedStringKey) -> some View {
    HStack {
      Text(title)
        .font(.app(.body))
        .foregroundColor(Color.PrimaryText)

      Spacer()

      if option == value {
        if value == 3 {
          DatePicker(
            "Custom notification time", selection: $customTime,
            displayedComponents: .hourAndMinute
          )
          .labelsHidden()
        }

        Image(systemName: "checkmark")
          .font(.app(.subheadline))
          .foregroundColor(.DarkIcon.opacity(0.6))
          .matchedGeometryEffect(id: "tick", in: animation)
      }
    }
    .frame(maxWidth: .infinity, minHeight: .settingsRowHeight)
    .contentShape(Rectangle())
    .onTapGesture {
      withAnimation(.easeIn(duration: 0.15)) {
        option = value
      }
    }
  }
}

/// A compact − value + control for how many days ahead an upcoming charge is announced.
private struct LeadDaysStepper: View {
  @Binding var days: Int

  var body: some View {
    HStack(spacing: 0) {
      stepButton("minus", label: "Fewer days", enabled: days > NotificationScheduler.leadDaysRange.lowerBound) {
        days -= 1
      }

      Text(label)
        .font(.app(.subheadline, weight: .semibold))
        .foregroundColor(Color.PrimaryText)
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .frame(minWidth: 96)
        .animation(nil, value: days)

      stepButton("plus", label: "More days", enabled: days < NotificationScheduler.leadDaysRange.upperBound) {
        days += 1
      }
    }
    .padding(.horizontal, 2)
    .frame(height: 36)
    .background(Color.SecondaryBackground, in: Capsule())
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text("Remind Me"))
    .accessibilityValue(Text(label))
    .accessibilityAdjustableAction { direction in
      switch direction {
      case .increment:
        days = min(days + 1, NotificationScheduler.leadDaysRange.upperBound)
      case .decrement:
        days = max(days - 1, NotificationScheduler.leadDaysRange.lowerBound)
      @unknown default:
        break
      }
    }
  }

  private var label: LocalizedStringKey {
    switch days {
    case 0:
      return "On the day"
    case 1:
      return "1 day before"
    default:
      return "\(days) days before"
    }
  }

  private func stepButton(_ systemName: String, label: LocalizedStringKey, enabled: Bool, action: @escaping () -> Void) -> some View {
    Button {
      action()
      UISelectionFeedbackGenerator().selectionChanged()
    } label: {
      Image(systemName: systemName)
        .font(.app(.footnote, weight: .bold))
        .foregroundColor(Color.PrimaryText)
        .frame(width: 34, height: 34)
        .contentShape(Circle())
    }
    .buttonStyle(.plain)
    .disabled(!enabled)
    .opacity(enabled ? 1 : 0.3)
    .accessibilityLabel(label)
  }
}
