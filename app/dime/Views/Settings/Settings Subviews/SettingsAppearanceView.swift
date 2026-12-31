//
//  SettingsAppearanceView.swift
//  dime
//
//  Created by Rafael Soh on 5/11/23.
//

import Foundation
import SwiftUI
import WidgetKit

struct SettingsAppearanceView: View {
  @AppStorage("colourScheme", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime"))
  private var colourScheme: Int = 0

  @AppStorage(AppFont.storageKey, store: UserDefaults(suiteName: "group.com.rafaelsoh.dime"))
  private var appFont: Int = 0

  @AppStorage("activeIcon", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime"))
  private var activeIcon: String = "AppIcon"

  @AppStorage("haptics", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime"))
  private var hapticType: Int = 1

  private var appIconString: String {
    switch activeIcon {
    case "AppIcon1": return "v2.0"
    case "AppIcon2": return "Unicorn"
    case "AppIcon3": return "v1.5"
    default: return "O.G."
    }
  }

  private var hapticString: String {
    switch hapticType {
    case 0: return String(localized: "None")
    case 1: return String(localized: "Subtle")
    default: return String(localized: "Excessive")
    }
  }

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 12) {
        Text("Theme")
          .font(.app(.body))
          .foregroundColor(Color.PrimaryText)
          .lineLimit(1)
          .layoutPriority(1)

        Spacer(minLength: 0)

        GlassSegmentedPicker(
          selection: $colourScheme,
          options: [(0, "System"), (1, "Light"), (2, "Dark")],
          segmentPadding: 10
        )
      }
      .frame(minHeight: 52)
      .settingsSectionRows()

      SettingsSectionFooter("Close and reload app for change to take effect.")
        .padding(.bottom, .settingsSectionSpacing)

      VStack(spacing: 0) {
        SettingsPageLink(.font) {
          SettingsPlainRow(title: "Font", value: (AppFont(rawValue: appFont) ?? .sfProRounded).displayName)
        }

        Divider()

        SettingsPageLink(.appIcon) {
          SettingsPlainRow(title: "App Icon", value: appIconString)
        }

        Divider()

        SettingsPageLink(.haptics) {
          SettingsPlainRow(title: "Haptics", value: hapticString)
        }
      }
      .settingsSectionRows()
    }
    .modifier(SettingsSubviewModifier(title: "Appearance"))
  }
}

struct SettingsFontView: View {
  @AppStorage(AppFont.storageKey, store: UserDefaults(suiteName: "group.com.rafaelsoh.dime"))
  var appFont: Int = 0
  @Environment(\.presentationMode) var presentationMode: Binding<PresentationMode>

  /// Applied when this page closes: the tabs rebuild to pick up the new font, which would pop the page mid-tap.
  @State private var selection: AppFont = .current

  @Namespace var animation

  var body: some View {
    VStack(spacing: 0) {
      VStack(spacing: 0) {
        ForEach(AppFont.allCases, id: \.self) { option in
          HStack {
            Text(option.displayName)
              .font(.app(.body, font: option))
              .foregroundColor(Color.PrimaryText)

            Spacer()

            if selection == option {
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
              selection = option
            }

            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
              self.presentationMode.wrappedValue.dismiss()
            }
          }
          .overlay(alignment: .bottom) {
            if option != AppFont.allCases.last {
              Divider()
            }
          }
        }
      }
      .settingsSectionRows()

      SettingsSectionFooter("Allo is by Josh Puckett, Atkinson Hyperlegible Next by the Braille Institute, Fraunces by Undercase Type and Geist Pixel by Vercel, all licensed under the SIL Open Font License.")
    }
    .modifier(SettingsSubviewModifier(title: "Font"))
    .onDisappear {
      if appFont != selection.rawValue {
        SettingsPage.reopen(.appearance)
        appFont = selection.rawValue
        WidgetReloader.reloadAll()
      }
    }
  }
}
