//
//  SettingsAuthenticationView.swift
//  dime
//

import SwiftUI

struct SettingsAuthenticationView: View {
  @EnvironmentObject var appLockVM: AppLockViewModel

  @Namespace var animation

  var body: some View {
    VStack(spacing: 0) {
      VStack(spacing: 0) {
        // Shows the saved state: it only changes once Face ID, Touch ID or the passcode succeeds.
        Toggle(
          isOn: Binding(
            get: { appLockVM.isAppLockEnabled },
            set: { appLockVM.appLockStateChange(appLockState: $0) })
        ) {
          Text("Enable App Lock")
            .font(.app(.body))
            .foregroundColor(Color.PrimaryText)
        }
        .tint(.green)
        .frame(minHeight: .settingsRowHeight)
      }
      .settingsSectionRows()

      if appLockVM.isAppLockEnabled {
        gracePeriodSection
      }
    }
    .modifier(SettingsSubviewModifier(title: "Authentication"))
    .animation(.easeInOut(duration: 0.2), value: appLockVM.isAppLockEnabled)
  }

  private var gracePeriodSection: some View {
    VStack(spacing: 0) {
      SettingsSectionHeader("Grace Period")

      VStack(spacing: 0) {
        ForEach(Array(AppLockGracePeriod.allCases.enumerated()), id: \.element) { index, period in
          if index > 0 {
            Divider()
          }

          gracePeriodRow(period)
        }
      }
      .settingsSectionRows()

      SettingsSectionFooter("How long you can switch back to Dime after authenticating without unlocking again.")
    }
    .padding(.top, .settingsHeaderSpacing)
  }

  private func gracePeriodRow(_ period: AppLockGracePeriod) -> some View {
    HStack {
      Text(period.title)
        .font(.app(.body))
        .foregroundColor(Color.PrimaryText)

      Spacer()

      if appLockVM.gracePeriod == period {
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
        appLockVM.gracePeriod = period
      }
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(period.title))
    .accessibilityAddTraits(appLockVM.gracePeriod == period ? [.isButton, .isSelected] : .isButton)
  }
}
