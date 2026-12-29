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

  @AppStorage("colourScheme", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime"))
  var colourScheme: Int = 0
  var colourSchemeString: String {
    if colourScheme == 1 {
      return String(localized: "Light")
    } else if colourScheme == 2 {
      return String(localized: "Dark")
    } else {
      return String(localized: "System")
    }
  }

  @AppStorage(AppFont.storageKey, store: UserDefaults(suiteName: "group.com.rafaelsoh.dime"))
  var appFont: Int = 0

  @AppStorage("activeIcon", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime"))
  var activeIcon: String = "AppIcon"
  var appIconString: String {
    if activeIcon == "AppIcon1" {
      return "v2.0"
    } else if activeIcon == "AppIcon2" {
      return "Unicorn"
    } else if activeIcon == "AppIcon3" {
      return "v1.5"
    } else {
      return "O.G."
    }
  }

  @AppStorage("firstWeekday", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime"))
  var firstWeekday: Int = 1
  var firstWeekdayString: String {
    dimeWeekdaySymbol(firstWeekday)
  }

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
  @Namespace var animation

  @AppStorage(DataController.iCloudSyncEnabledKey, store: UserDefaults(suiteName: "group.com.rafaelsoh.dime"))
  var iCloudSync: Bool = true
  @ObservedObject private var syncStatus = DataController.shared.syncStatus

  var iCloudString: String {
    if !iCloudSync {
      return String(localized: "Off")
    } else if case .problem = syncStatus.summary {
      return String(localized: "Not Syncing")
    } else {
      return String(localized: "On")
    }
  }

  @Environment(\.openURL) var openURL
  let supportEmail = SupportEmail(toAddress: "rafasohhh@gmail.com", subject: "Support Email")
  let featureRequestEmail = SupportEmail(
    toAddress: "rafasohhh@gmail.com", subject: "Feature Request")

  @AppStorage("numberEntryType", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime"))
  var numberEntryType: Int = 2

  var numberEntryString: String {
    if numberEntryType == 1 {
      return String(localized: "Type 1")
    } else {
      return String(localized: "Type 2")
    }
  }

  @AppStorage("showCents", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime"))
  var showCents: Bool = true

  /// Shows a button beside the amount that brings up + − × ÷ above the number pad.
  @AppStorage("showCalculator", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime"))
  var showCalculator: Bool = false

  @AppStorage(AutoCategoryQueue.enabledKey, store: UserDefaults(suiteName: "group.com.rafaelsoh.dime"))
  private var autoCategorise = false

  @State private var autoCategoryAvailability = AutoCategorizer.availability

  @AppStorage("animated", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) var animated:
    Bool = true

  @AppStorage("currency", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) var currency:
    String = Locale.current.currencyCode ?? "USD"

  @AppStorage("incomeTracking", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime"))
  var incomeTracking: Bool = true
    
  @AppStorage("showExpenseOrIncomeSign", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime"))
  var showExpenseOrIncomeSign: Bool = true

  @AppStorage(
    "showUpcomingTransactions", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime"))
  var showUpcoming: Bool = true

  var upcomingString: String {
    if showUpcoming {
      return String(localized: "Shown")
    } else {
      return String(localized: "Hidden")
    }
  }

    @AppStorage("haptics", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime"))
    var hapticType: Int = 1

    var hapticString: String {
      if hapticType == 0 {
        return String(localized: "None")
      } else if hapticType == 1 {
        return String(localized: "Subtle")
      } else {
        return String(localized: "Excessive")
      }
    }

  // popups

  @State var showTipJarMenu = false
  @State var showImportGuide = false
  @State var showUpdate: Bool = false
  @State var showExportSheet = false
  @State var exportFile: URL?

  @EnvironmentObject var tabBarManager: TabBarManager

  #if DEBUG
  // `-settingsPage authentication` or `-settingsPage timeFrames` opens that page, for screenshots.
  @State private var debugAuthenticationPage = false
  @State private var debugTimeFramesPage = false
  @State private var debugCurrencyPage = false
  @State private var debugCategoriesPage = false
  #endif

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
        navigationContainer { selectedPage.destination }
          .id(selectedPage)
          .frame(maxWidth: .infinity)
      }
    } else {
      navigationContainer { debugRoot }
    }
  }

  @ViewBuilder
  private func navigationContainer<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
    if #available(iOS 16.0, *) {
      NavigationStack { content() }
    } else {
      NavigationView { content() }
        .navigationViewStyle(.stack)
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
      NavigationLink(destination: compactDestination(page)) {
        label()
      }
    }
  }

  /// A page pushed on iPhone. The pages with their own bottom bar hide the tab bar while they're open.
  @ViewBuilder
  private func compactDestination(_ page: SettingsPage) -> some View {
    switch page {
    case .numberEntry, .categories, .accounts:
      page.destination
        .onAppear {
          withAnimation(.easeOut.speed(1.5)) {
            tabBarManager.navigationHideTab()
          }
        }
        .onDisappear {
          withAnimation(.easeOut.speed(1.5)) {
            tabBarManager.navigationShowTab()
          }
        }
    default:
      page.destination
    }
  }

  @ViewBuilder
  private var debugRoot: some View {
    #if DEBUG
    root.background(
      VStack {
        NavigationLink(isActive: $debugAuthenticationPage) {
          SettingsAuthenticationView()
        } label: {
          EmptyView()
        }
        NavigationLink(isActive: $debugTimeFramesPage) {
          SettingsWeekStartView()
        } label: {
          EmptyView()
        }
        NavigationLink(isActive: $debugCurrencyPage) {
          SettingsCurrencyView()
        } label: {
          EmptyView()
        }
        NavigationLink(isActive: $debugCategoriesPage) {
          SettingsCategoryView()
        } label: {
          EmptyView()
        }
      }
      .hidden()
    )
    .onAppear {
      let arguments = ProcessInfo.processInfo.arguments
      if let index = arguments.firstIndex(of: "-settingsPage"), index + 1 < arguments.count {
        let page = arguments[index + 1]
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
          if page == "authentication" {
            debugAuthenticationPage = true
          } else if page == "timeFrames" {
            debugTimeFramesPage = true
          } else if page == "currency" {
            debugCurrencyPage = true
          } else if page == "categories" {
            debugCategoriesPage = true
          } else if page == "export" {
            showExportSheet = true
          }
        }
      }
    }
    #else
    root
    #endif
  }

  private var root: some View {
    VStack {
      ScrollView(showsIndicators: false) {
        VStack(spacing: 0) {
          VStack(spacing: 0) {
            SettingsSectionHeader("General")

            VStack(spacing: 0) {

              pageLink(.notifications) {
                SettingsRowView(
                  systemImage: "bell.fill", title: "Notifications", colour: 102,
                  optionalText: notificationString)
              }

              pageLink(.currency) {
                SettingsRowView(
                  systemImage: "coloncurrencysign.square.fill", title: "Primary Currency", colour: 103,
                  optionalText: currency)
              }

              pageLink(.exchangeRates) {
                SettingsRowView(
                  systemImage: "arrow.left.arrow.right.square.fill", title: "Exchange Rates", colour: 103)
              }

              pageLink(.numberEntry) {
                SettingsRowView(
                  systemImage: "keyboard.fill", title: "Number Entry", colour: 104,
                  optionalText: numberEntryString)
              }

              ToggleRow(
                icon: "plus.forwardslash.minus", color: "115", text: "Calculator", bool: showCalculator,
                smaller: true,
                onTap: {
                  showCalculator.toggle()
                })

              pageLink(.authentication) {
                SettingsRowView(
                  systemImage: "faceid", title: "Authentication", colour: 105,
                  optionalText: authenticationString)
              }

              ToggleRow(
                icon: "banknote.fill", color: "106", text: "Income Tracking", bool: incomeTracking,
                onTap: {
                  incomeTracking.toggle()

                  if !incomeTracking {
                    let defaults = UserDefaults(suiteName: "group.com.rafaelsoh.dime")!
                    defaults.set(false, forKey: "insightsViewIncomeFiltering")
                    // The log header's choice is kept: it shows Total Spent while income tracking is off
                    // (`LogInsightsView.displayType`) and goes back to Net Total or Total Income when it's on again.
                  }
                })

              pageLink(.timeFrames) {
                SettingsRowView(systemImage: "calendar", title: "Time Frames", colour: 109)
              }

              if autoCategoryAvailability != .unsupported {
                ToggleRow(
                  icon: "sparkles", color: "130", text: "Auto-Categorise", bool: autoCategorise,
                  onTap: { autoCategorise.toggle() }
                )
                .disabled(autoCategoryAvailability != .available)
              }
            }
            .settingsSectionRows()
          }
          .padding(.horizontal, .settingsPageInset)
          .padding(.top, 6)
          .padding(.bottom, .settingsHeaderSpacing)
          .onReceive(NotificationCenter.default.publisher(for: AutoCategorizer.availabilityDidChange)) { _ in
            autoCategoryAvailability = AutoCategorizer.availability
          }
          .onChange(of: currency) { _ in
            WidgetReloader.reloadAll()
          }
          .onChange(of: firstWeekday) { _ in
            WidgetReloader.reloadAll()
          }
          .onChange(of: showCents) { _ in
            WidgetReloader.reloadAll()
          }

          VStack(spacing: 0) {
            SettingsSectionHeader("Appearance")

            VStack(spacing: 0) {
              pageLink(.theme) {
                SettingsRowView(
                  systemImage: "circle.righthalf.filled", title: "Theme", colour: 100,
                  optionalText: colourSchemeString)
              }

              pageLink(.font) {
                SettingsRowView(
                  systemImage: "textformat", title: "Font", colour: 130,
                  optionalText: (AppFont(rawValue: appFont) ?? .sfProRounded).displayName)
              }

              pageLink(.appIcon) {
                SettingsRowView(
                  systemImage: "app.badge.fill", title: "App Icon", colour: 101,
                  optionalText: appIconString)
              }

              ToggleRow(
                icon: "centsign.circle.fill", color: "107", text: "Display Cents", bool: showCents,
                onTap: {
                  showCents.toggle()
                })

              pageLink(.upcoming) {
                SettingsRowView(
                  systemImage: "sun.min.fill", title: "Upcoming Logs", colour: 108,
                  optionalText: upcomingString)
              }
              
              ToggleRow(
                icon: "plusminus", color: "123", text: "Display +/- Symbol", bool: showExpenseOrIncomeSign,
                onTap: {
                    showExpenseOrIncomeSign.toggle()
                })

              ToggleRow(
                icon: "hare.fill", color: "121", text: "Animated Charts", bool: animated, smaller: true,
                onTap: {
                  animated.toggle()
                })

            }
            .settingsSectionRows()
          }
          .padding(.horizontal, .settingsPageInset)
          .padding(.bottom, .settingsHeaderSpacing)
          .onChange(of: currency) { _ in
            WidgetReloader.reloadAll()
          }
          .onChange(of: firstWeekday) { _ in
            WidgetReloader.reloadAll()
          }
          .onChange(of: showCents) { _ in
            WidgetReloader.reloadAll()
          }

          VStack(spacing: 0) {
            SettingsSectionHeader("Data")

            VStack(spacing: 0) {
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

              pageLink(.cloud) {
                SettingsRowView(
                  systemImage: "icloud.fill", title: "iCloud Sync", colour: 111,
                  optionalText: iCloudString)
              }

              pageLink(.backups) {
                SettingsRowView(
                  systemImage: "clock.arrow.circlepath", title: "Backups", colour: 106)
              }

              Button {
                showImportGuide = true
              } label: {
                SettingsRowView(
                  systemImage: "square.and.arrow.down.fill", title: "Import Data", colour: 112)
              }

              Button {
                showExportSheet = true
              } label: {
                SettingsRowView(
                  systemImage: "square.and.arrow.up.fill", title: "Export Data", colour: 113)
              }

              pageLink(.erase) {
                SettingsRowView(systemImage: "xmark.bin.fill", title: "Erase Data", colour: 114)
              }
            }
            .settingsSectionRows()
          }
          .padding(.horizontal, .settingsPageInset)
          .padding(.bottom, .settingsHeaderSpacing)

          VStack(spacing: 0) {
            SettingsSectionHeader("Others")

            VStack(spacing: 0) {

                pageLink(.haptics) {
                  SettingsRowView(
                    systemImage: "hand.tap.fill", title: "Haptics", colour: 100,
                    optionalText: hapticString)
                }

              pageLink(.featureLab) {
                SettingsRowView(systemImage: "flame.fill", title: "Feature Lab", colour: 122)
              }

              Button {
                showTipJarMenu = true
              } label: {
                SettingsRowView(systemImage: "heart.fill", title: "Tip Jar", colour: 123)
              }

              Button {
                supportEmail.send(openURL: openURL)
              } label: {
                SettingsRowView(systemImage: "ladybug.fill", title: "Report Bug", colour: 124)
              }

              Button {
                featureRequestEmail.send(openURL: openURL)
              } label: {
                SettingsRowView(
                  systemImage: "hand.wave.fill", title: "Feature Request", colour: 125)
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
                shareSheet(url: "https://apps.apple.com/app/id1635280255")
              } label: {
                SettingsRowView(systemImage: "shareplay", title: "Share with Friends", colour: 127)
              }

              Button {
                if let url = URL(string: "https://www.x.com/budgetwithdime") {
                  UIApplication.shared.open(url)
                }
              } label: {
                SettingsRowView(systemImage: "bird.fill", title: "Follow Dime on X", colour: 128)
                  .frame(maxWidth: .infinity)
              }

              Button {
                if let url = URL(string: "https://www.x.com/rafsoh") {
                  UIApplication.shared.open(url)
                }
              } label: {
                SettingsRowView(
                  systemImage: "camera.fill", title: "Follow Rafael on X", colour: 129)
              }
            }
            .settingsSectionRows()
          }
          .padding(.horizontal, .settingsPageInset)
          .padding(.bottom, 15)

          VStack(spacing: 5) {
            HStack(spacing: 3) {
              Text("Version \(UIApplication.appVersion ?? "") (\(UIApplication.buildNumber ?? ""))")
                .font(.app(.footnote, weight: .medium))

                //                                .font(.app(size: 14, weight: .medium))
                .foregroundColor(Color.SubtitleText)

              Text("·")
                .font(.app(.footnote, weight: .medium))

                .foregroundColor(Color.SubtitleText)

              Button {
                showUpdate = true
              } label: {
                Text("What's New")
                  .font(.app(.footnote, weight: .medium))
                  .foregroundColor(Color.PrimaryText)
              }
              .buttonStyle(.plain)
            }

            Text("Made with ❤️ by \(makeAttributedString()) from 🇸🇬")
              .font(.app(.footnote, weight: .medium))

              .foregroundColor(Color.SubtitleText)
              .multilineTextAlignment(.center)
          }
          .padding(.horizontal, .settingsPageInset)
        }
      }
      .tabBarClearance()
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
      .tabHeader {
        TabHeader("Settings")
      }
      .diagnosedSheet("export", isPresented: $showExportSheet, onDismiss: shareExportIfNeeded) {
        ExportPeriodSheet { url in
          exportFile = url
        }
      }
    }
    .settingsNavigationBar(hidden: true)
    .background(Color.PrimaryBackground)
    .diagnosedSheet("tipJar", isPresented: $showTipJarMenu) {
      TipJarSheet()
    }
    .diagnosedSheet("whatsNew", isPresented: $showUpdate) {
      WhatsNewSheet()
    }
    .diagnosedSheet("importGuide", isPresented: $showImportGuide) {
      ImportDataView()
    }
  }

  func shareExportIfNeeded() {
    guard let exportFile else { return }
    self.exportFile = nil
    shareSheet(url: exportFile)
  }

  @ViewBuilder
    func ToggleRow(icon: String, color: String, text: String, bool: Bool, smaller: Bool = false, onTap: @escaping () -> Void)
    -> some View {
    HStack(spacing: 12) {
      Image(systemName: icon)
            .font(.app(smaller ? .subheadline : .body))
        .foregroundColor(.white)
        .frame(
          width: dynamicTypeSize > .xLarge ? 40 : 30, height: dynamicTypeSize > .xLarge ? 40 : 30,
          alignment: .center
        )
        .background(Color(color), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

      Toggle(isOn: Binding(get: { bool }, set: { _ in withAnimation { onTap() } })) {
        Text(LocalizedStringKey(text))
          .font(.app(.body, weight: .medium))
          .lineLimit(1)
          .foregroundColor(Color.PrimaryText)
      }
      .tint(.green)
    }
    .frame(maxWidth: .infinity, minHeight: .settingsRowHeight)
  }

  func makeAttributedString() -> AttributedString {
    var string = AttributedString("Rafael")
    string.foregroundColor = Color.PrimaryText
    string.link = URL(string: "https://www.x.com/rafsoh")

    return string
  }

  func shareSheet(url: String) {
    guard let url = URL(string: url) else { return }
    shareSheet(url: url)
  }

  func shareSheet(url: URL) {
    let activityView = UIActivityViewController(activityItems: [url], applicationActivities: nil)

    let allScenes = UIApplication.shared.connectedScenes
    let scene = allScenes.first { $0.activationState == .foregroundActive }

    guard let windowScene = scene as? UIWindowScene,
          var presenter = windowScene.keyWindow?.rootViewController
    else { return }
    while let presented = presenter.presentedViewController, !presented.isBeingDismissed {
      presenter = presented
    }

    // On iPad the share sheet is a popover, and UIKit throws if it has nowhere
    // to point (DIME-IOS-7W). Centre it in the presenting view with no arrow.
    if let popover = activityView.popoverPresentationController {
      popover.sourceView = presenter.view
      popover.sourceRect = CGRect(x: presenter.view.bounds.midX, y: presenter.view.bounds.midY, width: 0, height: 0)
      popover.permittedArrowDirections = []
    }

    presenter.present(activityView, animated: true, completion: nil)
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
enum SettingsPage: String, Hashable {
  case notifications, currency, exchangeRates, numberEntry, authentication, timeFrames
  case theme, font, appIcon, upcoming
  case categories, accounts, quickAdd, cloud, backups, erase
  case haptics, featureLab

  @ViewBuilder
  var destination: some View {
    switch self {
    case .notifications: SettingsNotificationsView()
    case .currency: SettingsCurrencyView()
    case .exchangeRates: SettingsExchangeRatesView()
    case .numberEntry: SettingsNumberEntryView()
    case .authentication: SettingsAuthenticationView()
    case .timeFrames: SettingsWeekStartView()
    case .theme: SettingsAppearanceView()
    case .font: SettingsFontView()
    case .appIcon: SettingsAppIconView()
    case .upcoming: SettingsUpcomingView()
    case .categories: SettingsCategoryView()
    case .accounts: SettingsAccountsView()
    case .quickAdd: SettingsQuickAddView()
    case .cloud: SettingsCloudView()
    case .backups: SettingsBackupsView()
    case .erase: SettingsEraseView()
    case .haptics: SettingsHapticsView()
    case .featureLab: SettingsGoofyView()
    }
  }
}
