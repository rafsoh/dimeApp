//
//  SettingsView.swift
//  xpenz
//
//  Created by Rafael Soh on 20/5/22.
//

import Combine
import ConfettiSwiftUI
import Foundation
import StoreKit
import SwiftUI
import UserNotifications
import WidgetKit

struct SettingsView: View {
  @Environment(\.dynamicTypeSize) var dynamicTypeSize

  @AppStorage("firstWeekday", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime"))
  var firstWeekday: Int = 1
  @AppStorage("showNotifications", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime"))
  var showNotifications: Bool = false
  @AppStorage("notificationOption", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime"))
  var option: Int = 1
  var authenticationString: String {
    appLockVM.isAppLockEnabled ? appLockVM.gracePeriod.title : String(localized: "Off")
  }

  var notificationString: String {
    if showNotifications {
      if option == 1 {
        return String(localized: "Mornings")
      } else if option == 2 {
        return String(localized: "Evenings")
      } else {
        return String(localized: "Custom")
      }
    } else {
      return String(localized: "Off")
    }
  }

  @EnvironmentObject var appLockVM: AppLockViewModel
  @AppStorage(DataController.iCloudSyncEnabledKey, store: UserDefaults(suiteName: "group.com.rafaelsoh.dime"))
  var iCloudSync: Bool = true
  @ObservedObject private var syncStatus = DataController.shared.syncStatus

  var iCloudString: String {
    syncStatus.settingsValue(isOn: iCloudSync)
  }

  @AppStorage("currency", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) var currency:
    String = Locale.current.currencyCode ?? "USD"

  // popups

  @State var showTipJarMenu = false

  // iPad and the unfolded Duo: the list and a page side by side, like the log and a transaction.
  @Environment(\.largeScreen) private var largeScreen
  @State private var selectedPage: SettingsPage = .notifications

  var body: some View {
    if let paneWidth = largeScreen.detailPaneWidth {
      HStack(spacing: 0) {
        // The list sits outside any navigation stack, like the log beside its transaction page: its rows open
        // pages on the side page, so it never pushes anything. In a navigation stack it was inset on the trailing
        // side by the width of the Duo's system bar, which UIKit passes to the stack's view controller although
        // the list ends well before the bar, and which no SwiftUI safe area modifier undoes.
        root
          .frame(width: paneWidth)

        Rectangle()
          .fill(Color.Outline)
          .frame(width: 1)
          .ignoresSafeArea()

        // Its own stack, so a page's own pages push inside the side page.
        SettingsNavigationStack { selectedPage.destination }
          .id(selectedPage)
          .frame(maxWidth: .infinity)
      }
      .onAppear {
        if let page = SettingsPage.takeReopening() ?? SettingsPage.launchArgument {
          selectedPage = page
        }
      }
    } else {
      SettingsNavigationStack(isCompact: true) { root }
    }
  }

  /// A row that opens one of Settings' pages: pushed on iPhone, on the side page on a wide screen.
  @ViewBuilder
  private func pageLink<Label: View>(_ page: SettingsPage, @ViewBuilder label: () -> Label) -> some View {
    if largeScreen.detailPaneWidth != nil {
      let selected = selectedPage == page

      // No highlight on the open page's row: only the log marks what's beside it.
      Button {
        selectedPage = page
      } label: {
        label()
      }
      .accessibilityAddTraits(selected ? .isSelected : [])
    } else {
      SettingsPageLink(page, label: label)
    }
  }

  private var root: some View {
    VStack {
      ScrollView(showsIndicators: false) {
        VStack(spacing: 0) {
          section {
            pageLink(.notifications) {
              SettingsRowView(
                systemImage: "bell.fill", title: "Notifications", colour: 102,
                optionalText: notificationString)
            }

            pageLink(.authentication) {
              SettingsRowView(
                systemImage: "faceid", title: "Authentication", colour: 105,
                optionalText: authenticationString)
            }

            pageLink(.currency) {
              SettingsRowView(
                systemImage: "coloncurrencysign.square.fill", title: "Currency", colour: 103,
                optionalText: currency)
            }

            pageLink(.timeFrames) {
              SettingsRowView(systemImage: "calendar", title: "Time Frames", colour: 109)
            }
          }

          section {
            pageLink(.newTransactions) {
              SettingsRowView(systemImage: "plus.circle.fill", title: "New Transactions", colour: 104)
            }

            pageLink(.logAndInsights) {
              SettingsRowView(systemImage: "chart.bar.fill", title: "Log & Insights", colour: 121)
            }

            pageLink(.appearance) {
              SettingsRowView(systemImage: "paintbrush.fill", title: "Appearance", colour: 130)
            }
          }

          section {
            pageLink(.categories) {
              SettingsRowView(
                systemImage: "rectangle.grid.2x2.fill", title: "Categories", colour: 110)
            }

            pageLink(.accounts) {
              SettingsRowView(systemImage: AccountSymbol.filled, title: "Accounts", colour: 105)
            }

            pageLink(.quickAdd) {
              SettingsRowView(systemImage: "bolt.fill", title: "Quick Add", colour: 115)
            }

            pageLink(.data) {
              SettingsRowView(
                systemImage: "icloud.fill", title: "Data & Sync", colour: 111,
                optionalText: iCloudString)
            }
          }

          section {
            Button {
              showTipJarMenu = true
            } label: {
              SettingsRowView(systemImage: "heart.fill", title: "Tip Jar", colour: 123)
            }

            Button {
              let url = "https://apps.apple.com/app/id1635280255?action=write-review"
              guard let writeReviewURL = URL(string: url)
              else { fatalError("Expected a valid URL") }
              UIApplication.shared.open(writeReviewURL, options: [:], completionHandler: nil)
            } label: {
              SettingsRowView(systemImage: "star.fill", title: "Rate on App Store", colour: 126)
            }

            Button {
              guard let url = URL(string: "https://apps.apple.com/app/id1635280255") else { return }
              ShareSheet.present(url)
            } label: {
              SettingsRowView(systemImage: "shareplay", title: "Share with Friends", colour: 127)
            }

            pageLink(.help) {
              SettingsRowView(systemImage: "ellipsis.bubble.fill", title: "Help & About", colour: 125)
            }
          }
        }
        .padding(.top, 6)
        .onChange(of: currency) { _ in
          WidgetReloader.reloadAll()
        }
        .onChange(of: firstWeekday) { _ in
          WidgetReloader.reloadAll()
        }
      }
      .tabBarClearance()
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
      .tabHeader {
        TabHeader("Settings")
      }
    }
    .settingsNavigationBar(hidden: true)
    .background(Color.PrimaryBackground)
    .diagnosedSheet("tipJar", isPresented: $showTipJarMenu) {
      TipJarSheet()
    }
  }

  private func section<Rows: View>(@ViewBuilder _ rows: () -> Rows) -> some View {
    VStack(spacing: 0, content: rows)
      .settingsSectionRows()
      .padding(.horizontal, .settingsPageInset)
      .padding(.bottom, .settingsGroupSpacing)
  }
}

struct TipJarSheet: View {
  @Environment(\.dismiss) var dismiss
  @EnvironmentObject var unlockManager: UnlockManager

  @State private var contentHeight: CGFloat = 0
  @State private var confetti = 0

  var body: some View {
    if #available(iOS 16.0, *) {
      content
        .presentationDetents(detents)
        .presentationDragIndicator(.hidden)
    } else {
      content
    }
  }

  @available(iOS 16.0, *)
  var detents: Set<PresentationDetent> {
    if contentHeight == 0 {
      return [.height(420)]
    } else if contentHeight > UIScreen.main.bounds.height * 0.9 {
      return [.large]
    } else {
      return [.height(contentHeight)]
    }
  }

  var bottomCaption: Text {
    if unlockManager.failedTransaction {
      return Text("Tip failed to go through, please try again!")
    } else if unlockManager.pendingTransaction {
      return Text("Your tip is waiting for approval. Thank you!")
    } else if !unlockManager.canMakePayments {
      return Text("Purchases are turned off on this device.")
    } else if unlockManager.purchaseCount > 0 {
      return Text("Thanks a million, \(Image(systemName: "heart.fill")) Rafael")
    } else {
      return Text("Have a great day ahead!")
    }
  }

  var content: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack {
        GlassIconButton(systemName: "xmark", accessibilityLabel: "Close") {
          dismiss()
        }
        .hiddenInSideBar()

        Spacer()
      }
      .frame(height: 44)
      .overlay {
        CategoryEditorTitle(title: "Tip Jar")
      }

      Text(
        "Hey! Dime was built by a solo student developer, and is intended to be completely free-of-charge, with no paywalls or ads. If you enjoy using Dime and want to support development, please consider a small tip."
      )
      .font(.app(.body, weight: .medium))
      .foregroundColor(Color.SubtitleText)
      .fixedSize(horizontal: false, vertical: true)
      .padding(.top, 20)
      .padding(.horizontal, 4)

      Group {
        switch unlockManager.requestState {
        case .loading:
          ProgressView()
            .frame(maxWidth: .infinity)
            .frame(height: 170)
        case .failed:
          Text("Unable to load tip options, please try again later 🥲")
            .font(.app(.body, weight: .medium))
            .multilineTextAlignment(.center)
            .foregroundColor(Color.SubtitleText)
            .frame(maxWidth: .infinity)
            .frame(height: 170)
        case .loaded:
          VStack(spacing: 10) {
            ForEach(unlockManager.loadedProducts, id: \.id) { product in
              TipOptionButton(product: product)
            }

            bottomCaption
              .font(.app(.subheadline, weight: .medium))
              .foregroundColor(Color.SubtitleText)
              .frame(maxWidth: .infinity)
              .padding(.top, 10)
              .animation(.easeInOut, value: unlockManager.failedTransaction)
              .animation(.easeInOut, value: unlockManager.pendingTransaction)
          }
        }
      }
      .padding(.top, 24)
    }
    .padding(.horizontal, 20)
    .padding(.top, 20)
    .padding(.bottom, 16)
    .fixedSize(horizontal: false, vertical: true)
    .background {
      GeometryReader { proxy in
        Color.clear.preference(key: SheetContentHeightKey.self, value: proxy.size.height)
      }
    }
    .onPreferenceChange(SheetContentHeightKey.self) { height in
      contentHeight = height
    }
    .frame(maxHeight: .infinity, alignment: .top)
    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    .sheetBackground()
    .confettiCannon(
      counter: $confetti, num: 50, openingAngle: Angle(degrees: 0),
      closingAngle: Angle(degrees: 360), radius: 200
    )
    .onAppear {
      unlockManager.loadProductsIfNeeded()
    }
    .onChange(of: unlockManager.purchaseCount) { _ in
      confetti += 1
    }
    .sideBarSheet {
      SideBarCloseItem { dismiss() }
    }
  }
}

private struct TipOptionButton: View {
  @EnvironmentObject var unlockManager: UnlockManager
  let product: Product

  var isPurchasing: Bool {
    unlockManager.purchaseState == .purchasing(product.id)
  }

  var body: some View {
    Button {
      unlockManager.buy(product: product)
    } label: {
      HStack(spacing: 12) {
        Text(title)
          .foregroundColor(Color.PrimaryText)
          .lineLimit(1)
          .minimumScaleFactor(0.8)

        Spacer(minLength: 12)

        Group {
          if isPurchasing {
            ProgressView()
              .tint(Color.LightIcon)
          } else {
            Text(product.displayPrice)
              .monospacedDigit()
          }
        }
        .foregroundColor(Color.LightIcon)
        .padding(.horizontal, 14)
        .frame(minWidth: 64)
        .frame(height: 36)
        .background(Color.DarkBackground, in: Capsule())
      }
      .font(.app(.body, weight: .semibold))
      .padding(.leading, 18)
      .padding(.trailing, 7)
      .frame(height: 50)
      .contentShape(Capsule())
    }
    .buttonStyle(.plain)
    .glassBackground(in: Capsule(), tint: Color.glassTint)
    .disabled(unlockManager.purchaseState != .idle)
    .opacity(unlockManager.purchaseState != .idle && !isPurchasing ? 0.5 : 1)
    .accessibilityLabel(Text("\(title), \(product.displayPrice)"))
  }

  var title: String {
    switch product.id {
    case "com.rafaelsoh.dime.smalltip":
      return String(localized: "☕ Coffee-Sized Tip")
    case "com.rafaelsoh.dime.mediumtip":
      return String(localized: "🌮 Taco-Sized Tip")
    case "com.rafaelsoh.dime.largetip":
      return String(localized: "🍕 Pizza-Sized Tip")
    default:
      return product.displayName
    }
  }
}

struct SettingsRowView: View {
  var systemImage: String
  var title: String
  var colour: Int
  var optionalText: String?

  @Environment(\.dynamicTypeSize) var dynamicTypeSize

  var body: some View {
    HStack(spacing: 12) {
      Image(systemName: systemImage)
        .font(.app(.body))

        //                .font(.system(size: 17))
        //                .padding(5)
        .foregroundColor(.white)
        .frame(
          width: dynamicTypeSize > .xLarge ? 40 : 30, height: dynamicTypeSize > .xLarge ? 40 : 30,
          alignment: .center
        )
        .background(Color("\(colour)"), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

      Text(LocalizedStringKey(title))
        .font(.app(.body, weight: .medium))

        //                .font(.app(size: 17, weight: .medium))
        .lineLimit(1)
        .foregroundColor(Color.PrimaryText)

      Spacer()

      if optionalText != nil {
        Text(optionalText!)
          .font(.app(.body))

          //                    .font(.app(size: 17, weight: .regular))
          .foregroundColor(.DarkIcon.opacity(0.6))
          .layoutPriority(1)
          .padding(.trailing, -8)
      }

      Image(systemName: "chevron.forward")
        .font(.app(.subheadline))
        //                .font(.system(size: 15))
        .foregroundColor(.DarkIcon.opacity(0.6))
    }
    .frame(maxWidth: .infinity, minHeight: .settingsRowHeight)
    .contentShape(Rectangle())
    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
  }
}

struct SettingsCategoryView: View {
  @Environment(\.presentationMode) var presentationMode: Binding<PresentationMode>

  var body: some View {
    CategoryView(mode: .settings, income: false)
      .background(Color.PrimaryBackground)
  }
}

/// The pages Settings' rows open.
