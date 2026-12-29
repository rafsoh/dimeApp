//
//  SettingsView.swift
//  DimeMac
//
//  The Settings window: General, Appearance, Categories, Reminders and Data, with iCloud in Data. Settings Dime shares between devices
//  live in the app group's defaults, as on the iPhone.
//

import AppKit
import CoreData
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers
import UserNotifications

/// Dime > Settings… (⌘,).
struct OpenSettingsButton: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Settings…") { openWindow(id: SettingsView.windowID) }
            .keyboardShortcut(",", modifiers: .command)
        Button("Manage Categories…") {
            UserDefaults.standard.set(SettingsView.categoriesTab, forKey: SettingsView.tabKey)
            openWindow(id: SettingsView.windowID)
        }
    }
}

struct SettingsView: View {
    static let windowID = "settings"
    /// Kept in defaults, so "Manage Categories…" can open its tab and Settings reopens where it was.
    static let tabKey = "macSettingsTab"
    static let categoriesTab = 2
    static let dataTab = 4
    @AppStorage(SettingsView.tabKey) private var tab = 0

    private let tabs: [(name: String, icon: String)] = [
        ("General", "gearshape"), ("Appearance", "circle.lefthalf.filled"), ("Categories", "tag"), ("Reminders", "bell"), ("Data", "icloud"),
    ]

    var body: some View {
        VStack(spacing: 0) {
            // No title bar, title or hairline: the tabs sit beside the window buttons, on one plain background. The
            // window keeps its title (the current tab) for VoiceOver and the Window menu.
            ViewThatFits(in: .horizontal) {
                tabBar(showsIcons: true)
                // Longer languages drop the icons.
                tabBar(showsIcons: false)
            }
            .padding(.leading, 84)
            .padding(.trailing, 12)
            .frame(maxWidth: .infinity)
            .frame(height: DM.topBar)

            Group {
                switch tab {
                case 1: SettingsPage { AppearanceSettings() }
                case Self.categoriesTab: CategoriesSettings()
                case 3: SettingsPage { ReminderSettings() }
                case Self.dataTab: SettingsPage { DataSettings() }
                default: SettingsPage { GeneralSettings() }
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
        // Up into the title bar first, so the page still reaches the window's bottom edge.
        .ignoresSafeArea(.container, edges: .top)
        .frame(width: 640, height: 620)
        // Behind the whole window, title bar area included, so no strip of window colour shows at either edge.
        .background(DM.background.ignoresSafeArea())
        .navigationTitle(LocalizedStringKey(tabs[tabs.indices.contains(tab) ? tab : 0].name))
        .background(SettingsWindowConfigurator())
        .focusEffectDisabled()
    }

    private func tabBar(showsIcons: Bool) -> some View {
        HStack(spacing: 2) {
            ForEach(tabs.indices, id: \.self) { index in
                SettingsTab(name: tabs[index].name, icon: showsIcons ? tabs[index].icon : nil, isOn: tab == index) { tab = index }
            }
        }
        .fixedSize()
    }
}

private struct SettingsTab: View {
    let name: String
    let icon: String?
    let isOn: Bool
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let icon { DimeIcon(icon, size: 16) }
                Text(LocalizedStringKey(name)).dmText(.body, .medium).lineLimit(1)
            }
            .foregroundStyle(isOn ? DM.ink : DM.secondary)
            .padding(.horizontal, 10)
            .frame(height: DM.controlHeight)
            .background(isOn ? DM.selection : (isHovered ? DM.hover : .clear), in: RoundedRectangle(cornerRadius: DM.radius, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .animation(DMMotion.hover, value: isHovered)
        .accessibilityLabel(LocalizedStringKey(name))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// A titled group of rows on a filled panel, with no border.
struct SettingsGroup<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(LocalizedStringKey(title)).dmText(.detail, .medium).foregroundStyle(DM.secondary).padding(.leading, DM.rowInset)
            VStack(spacing: 0) { content }
                .padding(.horizontal, DM.rowInset)
                .background(DM.panel, in: RoundedRectangle(cornerRadius: DM.panelRadius, style: .continuous))
        }
    }
}

struct SettingsRow<Control: View>: View {
    let title: String
    var detail: String = ""
    @ViewBuilder var control: Control
    @DMMetric private var height = DM.row

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 0) {
                Text(LocalizedStringKey(title)).dmText(.body)
                if !detail.isEmpty {
                    Text(LocalizedStringKey(detail)).dmText(.detail).foregroundStyle(DM.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.vertical, detail.isEmpty ? 0 : 8)
            Spacer(minLength: 16)
            control
        }
        .frame(minHeight: height)
    }
}

/// A tab's groups, scrolling when they're taller than the window.
private struct SettingsPage<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 24) { content }
                .padding(.horizontal, 40)
                .padding(.top, 12)
                .padding(.bottom, 24)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .toggleStyle(DimeSwitchStyle())
        }
        .dmScrollEdge()
    }
}

struct GeneralSettings: View {
    @AppStorage("currency", store: dimeDefaults) private var currency: String = Locale.current.currency?.identifier ?? "USD"
    @AppStorage("showCents", store: dimeDefaults) private var showCents = true
    @AppStorage("firstWeekday", store: dimeDefaults) private var firstWeekday = 0

    @AppStorage("showUpcomingTransactions", store: dimeDefaults) private var showsUpcoming = true
    @AppStorage("showUpcomingTransactionsWhenUpcoming", store: dimeDefaults) private var limitsUpcoming = false

    /// All seven days, as the iPhone offers. Until one is chosen on any device, the Mac's own shows.
    private var weekStartOptions: [(Int, String)] {
        let days = Calendar.current.standaloneWeekdaySymbols
        return days.indices.map { ($0 + 1, days[$0].localizedCapitalized) }
    }

    @AppStorage("macShowsMenuBarExtra") private var showsMenuBar = true
    @AppStorage("macHidesMenuBarAmount") private var hidesAmount = false
    @State private var opensAtLogin = SMAppService.mainApp.status == .enabled
    @ObservedObject private var changeManager = MainCurrencyChangeManager.shared
    /// A currency picked while there are transactions: they're asked, as on the iPhone, whether to relabel or convert.
    @State private var proposedCurrency: String?
    @State private var changeError: String?

    private var setOnAnotherDevice: Bool { MacCurrency.isSetOnAnotherDevice }

    private var currencies: [(String, String)] {
        Set(Locale.commonISOCurrencyCodes).union([currency])
            .map { ($0, "\(Locale.current.localizedString(forCurrencyCode: $0) ?? $0) (\($0))") }
            .sorted { $0.1.localizedCaseInsensitiveCompare($1.1) == .orderedAscending }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            SettingsGroup(title: "Money") {
                if setOnAnotherDevice {
                    SettingsRow(title: "Primary currency", detail: "Totals and Insights use this. It’s set on your iPhone, and changes here when you change it there.") {
                        Text("\(Locale.current.localizedString(forCurrencyCode: currency) ?? currency) (\(currency))")
                            .dmText(.body)
                    }
                } else {
                    // No other device has set one: someone using Dime only on this Mac picks it here.
                    SettingsRow(title: "Primary currency") {
                        HStack(spacing: 8) {
                            if changeManager.isWorking { ProgressView().controlSize(.small) }
                            MenuField(options: currencies, selection: Binding(get: { currency }, set: pick))
                                .fixedSize()
                                .disabled(changeManager.isWorking)
                        }
                    }
                }
                SettingsRow(title: "Show cents") { Toggle("Show cents", isOn: $showCents).labelsHidden() }
                IncomeTrackingRow()
            }
            SettingsGroup(title: "Periods") {
                SettingsRow(title: "Week starts on") {
                    MenuField(options: weekStartOptions, selection: Binding(get: { (1 ... 7).contains(firstWeekday) ? firstWeekday : Calendar.current.firstWeekday },
                                                                         set: { PeriodStarts.choose($0, for: .week) }))
                        .fixedSize()
                }
                MonthStartRow()
            }
            SettingsGroup(title: "Log") {
                SettingsRow(title: "Show upcoming transactions") {
                    Toggle("Show upcoming transactions", isOn: $showsUpcoming).labelsHidden()
                }
                SettingsRow(title: "Only the next 14 days") {
                    Toggle("Only the next 14 days", isOn: $limitsUpcoming).labelsHidden().disabled(!showsUpcoming)
                }
            }
            SettingsGroup(title: "This Mac") {
                SettingsRow(title: "Quick Add in the menu bar") {
                    Toggle("Quick Add in the menu bar", isOn: $showsMenuBar).labelsHidden()
                }
                SettingsRow(title: "Show today’s spending beside it") {
                    Toggle("Show today’s spending beside it", isOn: Binding(get: { !hidesAmount }, set: { hidesAmount = !$0 })).labelsHidden()
                        .disabled(!showsMenuBar)
                }
                QuickAddShortcutRow()
                SettingsRow(title: "Open at login") {
                    Toggle("Open at login", isOn: Binding(get: { opensAtLogin }, set: { on in
                        do {
                            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                        } catch {}
                        opensAtLogin = SMAppService.mainApp.status == .enabled
                    }))
                    .labelsHidden()
                }
            }
            QuickAddTemplatesGroup()
            AppLockRows()
        }
        .confirmationDialog(Text("Change your primary currency?"),
                            isPresented: Binding(get: { proposedCurrency != nil }, set: { if !$0 { proposedCurrency = nil } }),
                            titleVisibility: .visible, presenting: proposedCurrency) { code in
            Button("My transactions were actually in \(code)") { change(to: code, kind: .relabel) }
            Button("Convert to \(code)") { change(to: code, kind: .convert) }
            Button("Cancel", role: .cancel) {}
        } message: { code in
            Text("Relabelling keeps every amount as it is and treats your \(currency) transactions as \(code). Converting keeps them in \(currency) and shows them in \(code) at each day's rate. Budgets and templates keep their amounts. Dime backs up your data first.")
        }
        .alert(Text("Currency not changed"),
               isPresented: Binding(get: { changeError != nil }, set: { if !$0 { changeError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(changeError ?? "")
        }
    }
}

extension GeneralSettings {
    /// With nothing logged yet the currency just changes. Otherwise it goes through the iPhone's change, which backs
    /// up first and relabels or converts the amounts, so budgets and old transactions keep their meaning.
    private func pick(_ code: String) {
        guard code != currency, !changeManager.isWorking else { return }
        if changeManager.changeDuringSetup(to: code) {
            MacCurrency.didChange(to: code)
        } else {
            proposedCurrency = code
        }
    }

    private func change(to code: String, kind: MainCurrencyChangePlan.Kind) {
        changeManager.change(to: code, kind: kind) { result in
            switch result {
            case .success:
                MacCurrency.didChange(to: code)
            case .failure(let error):
                changeError = message(for: error)
            }
        }
    }

    private func message(for error: MainCurrencyChangeManager.ChangeError) -> String {
        switch error {
        case .busy: return String(localized: "Dime is still finishing your last currency change. Try again in a moment.")
        case .waitingForICloud: return String(localized: "Dime is still catching up with iCloud. Try again once it's up to date.")
        case .backupFailed: return String(localized: "Dime couldn't back up your data first, so nothing was changed. Please try again.")
        case .failed: return String(localized: "Dime couldn't finish changing your currency. Nothing was lost, and it will finish the next time you open Dime.")
        }
    }
}

struct AppearanceSettings: View {
    @AppStorage("colourScheme", store: dimeDefaults) private var colourScheme = 0
    @AppStorage(DMScale.key, store: dimeDefaults) private var textScale = 1.0

    var body: some View {
        SettingsGroup(title: "Look") {
            SettingsRow(title: "Theme") {
                Segmented(options: [(0, "System"), (1, "Light"), (2, "Dark")], selection: $colourScheme)
            }
            SettingsRow(title: "Text size") {
                // The letters keep their size and the slider its place while the text around it changes, so the knob
                // stays under the pointer.
                HStack(spacing: 10) {
                    Text(verbatim: "A").font(.system(size: 11, weight: .medium, design: .rounded)).foregroundStyle(DM.secondary)
                    TextSizeSlider(scale: $textScale)
                    Text(verbatim: "A").font(.system(size: 18, weight: .medium, design: .rounded)).foregroundStyle(DM.ink)
                }
                .fixedSize()
                .environment(\.layoutDirection, .leftToRight)
                .accessibilityElement(children: .combine)
            }
        }
        FontRows()
    }
}

/// Follows the mouse from the moment it's pressed. The Settings window moves when its background is dragged, and takes
/// drags from SwiftUI's own gestures; an AppKit view can say that it doesn't move the window.
private struct DragSurface: NSViewRepresentable {
    let onMove: (CGFloat) -> Void

    final class Surface: NSView {
        var onMove: (CGFloat) -> Void = { _ in }
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) { follow(event) }
        override func mouseDragged(with event: NSEvent) { follow(event) }
        override func isAccessibilityElement() -> Bool { false }

        private func follow(_ event: NSEvent) { onMove(convert(event.locationInWindow, from: nil).x) }
    }

    func makeNSView(context: Context) -> Surface { Surface() }

    func updateNSView(_ view: Surface, context: Context) { view.onMove = onMove }
}

/// Seven sizes on a line, standard at the third. It snaps, so the same size is easy to come back to.
private struct TextSizeSlider: View {
    @Binding var scale: Double
    private static let steps: [Double] = [0.86, 0.93, 1, 1.1, 1.2, 1.3, 1.4]
    private static let width: CGFloat = 160
    private static let knob: CGFloat = 8

    private var index: Int { Self.steps.indices.min { abs(Self.steps[$0] - scale) < abs(Self.steps[$1] - scale) } ?? 2 }
    private var gap: CGFloat { (Self.width - Self.knob) / CGFloat(Self.steps.count - 1) }

    var body: some View {
        ZStack(alignment: .leading) {
            Capsule().fill(DM.fillPressed).frame(height: 4)
            ForEach(Self.steps.indices, id: \.self) { step in
                Circle().fill(DM.fillPressed).frame(width: 8, height: 8).offset(x: CGFloat(step) * gap)
            }
            RoundedRectangle(cornerRadius: DM.barRadius, style: .continuous).fill(DM.ink)
                .frame(width: Self.knob, height: 20)
                .offset(x: CGFloat(index) * gap)
        }
        .frame(width: Self.width, height: DM.controlHeight)
        .overlay {
            DragSurface { x in choose(Int(((x - Self.knob / 2) / gap).rounded())) }
        }
        .accessibilityElement()
        .accessibilityLabel("Text size")
        .accessibilityValue(Self.steps[index].formatted(.percent.precision(.fractionLength(0))))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: choose(index + 1)
            case .decrement: choose(index - 1)
            @unknown default: break
            }
        }
    }

    private func choose(_ step: Int) {
        let value = Self.steps[min(max(step, 0), Self.steps.count - 1)]
        if value != scale { scale = value }
    }
}

struct ICloudSettings: View {
    @ObservedObject private var syncStatus = DataController.shared.syncStatus
    // Kept on this Mac only, like the iPhone's own switch. It takes effect the next time Dime opens.
    @AppStorage(DataController.iCloudSyncEnabledKey, store: UserDefaults(suiteName: "group.com.rafaelsoh.dime"))
    private var syncsWithICloud = true
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            SettingsGroup(title: "iCloud") {
                SettingsRow(title: "Sync with iCloud", detail: "Your iPhone, iPad and Mac share the same data. A change takes effect the next time you open Dime.") {
                    Toggle("Sync with iCloud", isOn: $syncsWithICloud).labelsHidden()
                }
                SettingsRow(title: "Status") {
                    HStack(spacing: 6) {
                        Circle().fill(statusColour).frame(width: 8, height: 8)
                        Text(statusText).dmText(.body).foregroundStyle(DM.secondary)
                    }
                }
                SettingsRow(title: "Last synced") {
                    Text(syncStatus.lastSynced.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? String(localized: "Not yet"))
                        .dmText(.body).foregroundStyle(DM.secondary)
                }
            }
            SettingsGroup(title: "Troubleshooting") {
                SettingsRow(title: "Store check", detail: "Shows whether this Mac reaches the same data as your iPhone.") {
                    Button("Open…") { openWindow(id: "store-check") }.buttonStyle(SecondaryButtonStyle())
                }
            }
        }
    }

    private var statusText: String {
        switch syncStatus.summary {
        // Just turned on: it starts with the next launch.
        case .off: return syncsWithICloud ? String(localized: "Starts when you reopen Dime") : String(localized: "Off")
        case .waiting: return String(localized: "Waiting")
        case .syncing: return String(localized: "Syncing")
        case .upToDate: return String(localized: "Up to date")
        case let .problem(problem): return problem.message
        }
    }

    private var statusColour: Color {
        switch syncStatus.summary {
        case .upToDate, .syncing: return DM.income
        case .problem: return DM.over
        default: return DM.tertiary
        }
    }
}

struct ReminderSettings: View {
    @AppStorage("macDailyReminder") private var dailyReminder = false
    @AppStorage("macDailyReminderTime") private var reminderMinutes = 20 * 60

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            SettingsGroup(title: "Reminders") {
                SettingsRow(title: "Daily reminder", detail: "A nudge to log what you spent.") {
                    Toggle("Daily reminder", isOn: Binding(get: { dailyReminder }, set: { on in
                        dailyReminder = on
                        Self.schedule(on: on, minutes: reminderMinutes)
                    }))
                    .labelsHidden()
                }
                SettingsRow(title: "Time") {
                    MenuField(options: stride(from: 6 * 60, through: 23 * 60, by: 30).map { minutes in
                        (minutes, (Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: .now) ?? .now)
                            .formatted(date: .omitted, time: .shortened))
                    }, selection: Binding(get: { reminderMinutes }, set: { minutes in
                        reminderMinutes = minutes
                        Self.schedule(on: dailyReminder, minutes: minutes)
                    }))
                    .frame(width: 120)
                    .disabled(!dailyReminder)
                }
            }
        }
    }

    static func schedule(on: Bool, minutes: Int) {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: ["mac-daily-reminder"])
        guard on else { return }
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = String(localized: "Log today’s spending")
            content.body = String(localized: "Take a moment to add what you spent today.")
            let trigger = UNCalendarNotificationTrigger(dateMatching: DateComponents(hour: minutes / 60, minute: minutes % 60), repeats: true)
            center.add(UNNotificationRequest(identifier: "mac-daily-reminder", content: content, trigger: trigger))
        }
    }
}

struct DataSettings: View {
    @EnvironmentObject private var data: DataController
    @State private var confirmsErase = false
    @State private var exportMessage = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            ICloudSettings()
            BackupRows()
            SettingsGroup(title: "Import and export") {
                ImportRow()
                SettingsRow(title: "Export everything", detail: exportMessage.isEmpty ? "Every transaction as a CSV file, to open in Numbers or Excel. It isn’t a backup: goals, debts, budgets and repeats aren’t in it." : exportMessage) {
                    Button("Export CSV…", action: export).buttonStyle(SecondaryButtonStyle())
                }
            }
            SettingsGroup(title: "Erase") {
                SettingsRow(title: "Erase all data", detail: "Removes Dime data from every device on this iCloud account.") {
                    Button("Erase…") { confirmsErase = true }.buttonStyle(SecondaryButtonStyle(destructive: true))
                }
            }
        }
        .confirmationDialog("Erase all of Dime’s data?", isPresented: $confirmsErase) {
            Button("Erase Everything", role: .destructive) { data.deleteAll() }
        } message: {
            Text("This removes every transaction, category, budget and account from this Mac and from your other devices. It can’t be undone.")
        }
    }

    private func export() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "Dime \(Date().formatted(.iso8601.year().month().day())).csv"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let transactions = try data.container.viewContext.fetch(data.fetchRequestForExport())
            try DimeCSV.text(for: transactions).write(to: url, atomically: true, encoding: .utf8)
            exportMessage = String(localized: "Exported \(transactions.count) transactions.")
        } catch {
            exportMessage = String(localized: "Couldn’t export: \(error.localizedDescription)")
        }
    }
}
