//
//  SettingsGroupPages.swift
//  dime
//
//  The pages behind Settings' rows that hold several related settings, and how Settings moves between pages.
//

import SwiftUI
import WidgetKit

// MARK: - Pages

enum SettingsPage: String, Hashable {
  // Settings' own rows.
  case notifications, authentication, currency, timeFrames
  case newTransactions, logAndInsights, appearance
  case categories, accounts, data
  case help
  // Pages inside those.
  case primaryCurrency, exchangeRates
  case quickAdd
  case upcoming
  case font, appIcon, haptics
  case cloud, backups, erase

  @ViewBuilder
  var destination: some View {
    switch self {
    case .notifications: SettingsNotificationsView()
    case .authentication: SettingsAuthenticationView()
    case .currency: SettingsCurrencyPage()
    case .timeFrames: SettingsWeekStartView()
    case .newTransactions: SettingsNewTransactionsView()
    case .logAndInsights: SettingsLogAndInsightsView()
    case .appearance: SettingsAppearanceView()
    case .categories: SettingsCategoryView()
    case .accounts: SettingsAccountsView()
    case .data: SettingsDataView()
    case .help: SettingsHelpView()
    case .primaryCurrency: SettingsCurrencyView()
    case .exchangeRates: SettingsExchangeRatesView()
    case .quickAdd: SettingsQuickAddView()
    case .upcoming: SettingsUpcomingView()
    case .font: SettingsFontView()
    case .appIcon: SettingsAppIconView()
    case .haptics: SettingsHapticsView()
    case .cloud: SettingsCloudView()
    case .backups: SettingsBackupsView()
    case .erase: SettingsEraseView()
    }
  }

  /// The page to open when Settings is next built. A new font rebuilds every tab, which would otherwise drop back
  /// to Settings' list.
  private static var reopening: SettingsPage?

  static func reopen(_ page: SettingsPage) {
    reopening = page
  }

  static func takeReopening() -> SettingsPage? {
    defer { reopening = nil }
    return reopening
  }

  /// `-settingsPage <page>` opens that page, for screenshots and UI tests.
  static var launchArgument: SettingsPage? {
    #if DEBUG
    let arguments = ProcessInfo.processInfo.arguments
    guard let index = arguments.firstIndex(of: "-settingsPage"), index + 1 < arguments.count else { return nil }
    return SettingsPage(rawValue: arguments[index + 1])
    #else
    return nil
    #endif
  }
}

// MARK: - Navigation

/// The stack Settings' pages push in: all of Settings on iPhone, and the side page on a wide screen.
struct SettingsNavigationStack<Content: View>: View {
  /// All of Settings, on iPhone: some of its pages hide the tab bar.
  var isCompact = false
  @ViewBuilder let content: () -> Content

  @State private var path: [SettingsPage] = []

  var body: some View {
    if #available(iOS 16.0, *) {
      NavigationStack(path: $path) {
        content()
          .navigationDestination(for: SettingsPage.self) { page in
            if isCompact {
              SettingsCompactPage(page: page)
            } else {
              page.destination
            }
          }
      }
      .onAppear {
        guard isCompact else { return }

        if let page = SettingsPage.takeReopening() {
          open(page)
        } else if let page = SettingsPage.launchArgument {
          DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            open(page)
          }
        }
      }
    } else {
      NavigationView { content() }
        .navigationViewStyle(.stack)
    }
  }

  private func open(_ page: SettingsPage) {
    var transaction = SwiftUI.Transaction()
    transaction.disablesAnimations = true
    withTransaction(transaction) {
      path = [page]
    }
  }
}

/// A page pushed on iPhone. The pages with their own bottom bar hide the tab bar while they're open.
private struct SettingsCompactPage: View {
  let page: SettingsPage

  @EnvironmentObject private var tabBarManager: TabBarManager

  var body: some View {
    switch page {
    case .categories, .accounts:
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
}

/// Pushes one of Settings' pages.
struct SettingsPageLink<Label: View>: View {
  let page: SettingsPage
  let label: Label

  init(_ page: SettingsPage, @ViewBuilder label: () -> Label) {
    self.page = page
    self.label = label()
  }

  var body: some View {
    if #available(iOS 16.0, *) {
      NavigationLink(value: page) { label }
    } else {
      NavigationLink(destination: SettingsCompactPage(page: page)) { label }
    }
  }
}

// MARK: - Rows

/// A row on one of Settings' pages that opens another, or does something.
struct SettingsPlainRow: View {
  let title: LocalizedStringKey
  var value: String?
  var colour: Color = .PrimaryText

  var body: some View {
    HStack(spacing: 12) {
      Text(title)
        .font(.app(.body))
        .foregroundColor(colour)
        .lineLimit(1)

      Spacer(minLength: 0)

      if let value {
        Text(value)
          .font(.app(.body))
          .foregroundColor(.DarkIcon.opacity(0.6))
          .lineLimit(1)
          .layoutPriority(1)
          .padding(.trailing, -4)
      }

      Image(systemName: "chevron.forward")
        .font(.app(.subheadline))
        .foregroundColor(.DarkIcon.opacity(0.6))
        .accessibilityHidden(true)
    }
    .frame(maxWidth: .infinity, minHeight: .settingsRowHeight)
    .contentShape(Rectangle())
  }
}

struct SettingsToggle: View {
  let title: LocalizedStringKey
  @Binding var isOn: Bool

  init(_ title: LocalizedStringKey, isOn: Binding<Bool>) {
    self.title = title
    _isOn = isOn
  }

  var body: some View {
    Toggle(isOn: $isOn.animation()) {
      Text(title)
        .font(.app(.body))
        .foregroundColor(Color.PrimaryText)
    }
    .tint(.green)
    .frame(minHeight: .settingsRowHeight)
  }
}

// MARK: - Currency

struct SettingsCurrencyPage: View {
  @AppStorage("currency", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime"))
  private var currency: String = Locale.current.currencyCode ?? "USD"

  var body: some View {
    VStack(spacing: 0) {
      SettingsPageLink(.primaryCurrency) {
        SettingsPlainRow(title: "Primary Currency", value: currency)
      }

      Divider()

      SettingsPageLink(.exchangeRates) {
        SettingsPlainRow(title: "Exchange Rates")
      }
    }
    .settingsSectionRows()
    .modifier(SettingsSubviewModifier(title: "Currency"))
  }
}

// MARK: - Log & Insights

struct SettingsLogAndInsightsView: View {
  @AppStorage("incomeTracking", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime"))
  private var incomeTracking = true

  @AppStorage("showUpcomingTransactions", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime"))
  private var showUpcoming = true

  @AppStorage("showCents", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime"))
  private var showCents = true

  @AppStorage("showExpenseOrIncomeSign", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime"))
  private var showExpenseOrIncomeSign = true

  @AppStorage("swapTimeLabel", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime"))
  private var swapTimeLabel = false

  @AppStorage("logViewLineGraph", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime"))
  private var lineGraph = false

  @AppStorage("animated", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime"))
  private var animated = true

  var body: some View {
    VStack(spacing: 0) {
      VStack(spacing: 0) {
        SettingsToggle("Income Tracking", isOn: $incomeTracking)

        Divider()

        SettingsPageLink(.upcoming) {
          SettingsPlainRow(
            title: "Upcoming Logs",
            value: showUpcoming ? String(localized: "Shown") : String(localized: "Hidden"))
        }
      }
      .settingsSectionRows()
      .padding(.bottom, .settingsSectionSpacing)

      VStack(spacing: 0) {
        SettingsToggle("Show Line Graph", isOn: $lineGraph)

        Divider()

        SettingsToggle("Animated Charts", isOn: $animated)
      }
      .settingsSectionRows()
      .padding(.bottom, .settingsSectionSpacing)

      VStack(spacing: 0) {
        SettingsToggle("Display Cents", isOn: $showCents)

        Divider()

        SettingsToggle("Display +/- Symbol", isOn: $showExpenseOrIncomeSign)

        Divider()

        SettingsToggle("Replace Time Label", isOn: $swapTimeLabel)
      }
      .settingsSectionRows()

      SettingsSectionFooter("Swaps the time label of each transaction with its category name. However, if you do not manually input a note for each transaction - in which case the note is the category name by default - duplicate text will appear.")
    }
    .modifier(SettingsSubviewModifier(title: "Log & Insights"))
    .onChange(of: incomeTracking) { isOn in
      if !isOn {
        // The log header's choice is kept: it shows Total Spent while income tracking is off
        // (`LogInsightsView.displayType`) and goes back to Net Total or Total Income when it's on again.
        UserDefaults(suiteName: "group.com.rafaelsoh.dime")!.set(false, forKey: "insightsViewIncomeFiltering")
      }
    }
    .onChange(of: showCents) { _ in
      WidgetReloader.reloadAll()
    }
  }
}

// MARK: - Data & Sync

struct SettingsDataView: View {
  @AppStorage(DataController.iCloudSyncEnabledKey, store: UserDefaults(suiteName: "group.com.rafaelsoh.dime"))
  private var iCloudSync = true
  @ObservedObject private var syncStatus = DataController.shared.syncStatus

  @State private var showImportGuide = false
  @State private var showExportSheet = false
  @State private var exportFile: URL?

  var body: some View {
    VStack(spacing: 0) {
      VStack(spacing: 0) {
        SettingsPageLink(.cloud) {
          SettingsPlainRow(title: "iCloud Sync", value: syncStatus.settingsValue(isOn: iCloudSync))
        }

        Divider()

        SettingsPageLink(.backups) {
          SettingsPlainRow(title: "Backups")
        }
      }
      .settingsSectionRows()
      .padding(.bottom, .settingsSectionSpacing)

      VStack(spacing: 0) {
        Button {
          showImportGuide = true
        } label: {
          SettingsPlainRow(title: "Import Data")
        }

        Divider()

        Button {
          showExportSheet = true
        } label: {
          SettingsPlainRow(title: "Export Data")
        }
      }
      .settingsSectionRows()
      .padding(.bottom, .settingsSectionSpacing)

      SettingsPageLink(.erase) {
        SettingsPlainRow(title: "Erase Data", colour: .AlertRed)
      }
      .settingsSectionRows()
    }
    .modifier(SettingsSubviewModifier(title: "Data & Sync"))
    .diagnosedSheet("importGuide", isPresented: $showImportGuide) {
      ImportDataView()
    }
    .diagnosedSheet("export", isPresented: $showExportSheet, onDismiss: shareExportIfNeeded) {
      ExportPeriodSheet { url in
        exportFile = url
      }
    }
  }

  private func shareExportIfNeeded() {
    guard let exportFile else { return }
    self.exportFile = nil
    ShareSheet.present(exportFile)
  }
}

extension CloudSyncStatus {
  /// What Settings says beside iCloud Sync.
  func settingsValue(isOn: Bool) -> String {
    if !isOn {
      return String(localized: "Off")
    } else if case .problem = summary {
      return String(localized: "Not Syncing")
    } else {
      return String(localized: "On")
    }
  }
}

// MARK: - Help & About

struct SettingsHelpView: View {
  @Environment(\.openURL) private var openURL
  private let supportEmail = SupportEmail(toAddress: "rafasohhh@gmail.com", subject: "Support Email")
  private let featureRequestEmail = SupportEmail(toAddress: "rafasohhh@gmail.com", subject: "Feature Request")

  @State private var showUpdate = false

  var body: some View {
    VStack(spacing: 0) {
      VStack(spacing: 0) {
        Button {
          supportEmail.send(openURL: openURL)
        } label: {
          SettingsPlainRow(title: "Report Bug")
        }

        Divider()

        Button {
          featureRequestEmail.send(openURL: openURL)
        } label: {
          SettingsPlainRow(title: "Feature Request")
        }
      }
      .settingsSectionRows()
      .padding(.bottom, .settingsSectionSpacing)

      VStack(spacing: 0) {
        Button {
          open("https://www.x.com/budgetwithdime")
        } label: {
          SettingsPlainRow(title: "Follow Dime on X")
        }

        Divider()

        Button {
          open("https://www.x.com/rafsoh")
        } label: {
          SettingsPlainRow(title: "Follow Rafael on X")
        }
      }
      .settingsSectionRows()
      .padding(.bottom, .settingsSectionSpacing)

      Button {
        showUpdate = true
      } label: {
        SettingsPlainRow(title: "What's New")
      }
      .settingsSectionRows()
      .padding(.bottom, .settingsSectionSpacing)

      VStack(spacing: 5) {
        Text("Version \(UIApplication.appVersion ?? "") (\(UIApplication.buildNumber ?? ""))")

        Text("Made with ❤️ by \(rafaelLink) from 🇸🇬")
          .multilineTextAlignment(.center)
      }
      .font(.app(.footnote, weight: .medium))
      .foregroundColor(Color.SubtitleText)
    }
    .modifier(SettingsSubviewModifier(title: "Help & About"))
    .diagnosedSheet("whatsNew", isPresented: $showUpdate) {
      WhatsNewSheet()
    }
  }

  private var rafaelLink: AttributedString {
    var string = AttributedString("Rafael")
    string.foregroundColor = Color.PrimaryText
    string.link = URL(string: "https://www.x.com/rafsoh")
    return string
  }

  private func open(_ link: String) {
    guard let url = URL(string: link) else { return }
    openURL(url)
  }
}

// MARK: - Sharing

enum ShareSheet {
  /// The system share sheet, over whatever's showing.
  static func present(_ url: URL) {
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
