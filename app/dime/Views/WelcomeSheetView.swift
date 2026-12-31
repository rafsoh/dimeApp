//
//  WelcomeSheetView.swift
//  dime
//
//  Created by Rafael Soh on 22/8/22.
//
//  Onboarding, in place of the home screen until it's done: welcome, accounts, categories, reminders.
//

import SwiftUI
import UserNotifications

struct WelcomeSheetView: View {
    /// Called after the last page.
    let onFinish: () -> Void

    @State private var usesVerticalBar = VerticalBar.isActiveInKeyWindow

    var body: some View {
        Group {
            if #available(iOS 16.0, *) {
                NavigationStack { WelcomePage() }
            } else {
                NavigationView { WelcomePage() }
                    .navigationViewStyle(.stack)
            }
        }
        .tint(Color.PrimaryText)
        .environment(\.finishOnboarding, onFinish)
        .environment(\.usesVerticalBar, usesVerticalBar)
        .readsVerticalBar($usesVerticalBar)
        .background(Color.PrimaryBackground.ignoresSafeArea())
        // A widget or quick action can't cut onboarding short; the home screen opens it afterwards.
        .onOpenURL { url in
            PendingLaunchURL.hold(url)
        }
    }
}

// MARK: - Shared pieces

/// Pushes onboarding's next page.
struct OnboardingDestination<Page: View>: ViewModifier {
    @Binding var isPresented: Bool
    @ViewBuilder let page: () -> Page

    func body(content: Content) -> some View {
        if #available(iOS 16.0, *) {
            content
                .navigationDestination(isPresented: $isPresented, destination: page)
        } else {
            content
                .background {
                    NavigationLink(destination: page(), isActive: $isPresented) {
                        EmptyView()
                    }
                    .hidden()
                }
        }
    }
}

/// Goes straight on to the page `-onboarding` asks for, for screenshots.
private struct OnboardingDebugAdvance: ViewModifier {
    let step: Onboarding.Step
    @Binding var showsNext: Bool

    func body(content: Content) -> some View {
        #if DEBUG
        content.task {
            guard let requested = Onboarding.Step.requested, step < requested else { return }
            try? await Task.sleep(nanoseconds: 800_000_000)
            if !Self.advanced.contains(step.rawValue) {
                Self.advanced.insert(step.rawValue)
                if step == .accounts {
                    Onboarding.passedAccounts()
                }
                showsNext = true
            }
        }
        #else
        content
        #endif
    }

    #if DEBUG
    /// Once per page, so going back stays there.
    private static var advanced: Set<Int> = []
    #endif
}

extension View {
    func onboardingDebugAdvance(from step: Onboarding.Step, showsNext: Binding<Bool>) -> some View {
        modifier(OnboardingDebugAdvance(step: step, showsNext: showsNext))
    }

    /// Keeps a page's content in a readable column on iPad and the unfolded Duo.
    func onboardingColumn(_ width: CGFloat = 560) -> some View {
        frame(maxWidth: width)
            .frame(maxWidth: .infinity)
    }
}

/// The main action of every onboarding page, in the dark glass of the + button and the number pad's check.
struct OnboardingButton: View {
    let title: LocalizedStringKey
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled

    init(_ title: LocalizedStringKey, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.app(.headline))
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .foregroundColor(Color.LightIcon)
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity)
                .frame(height: 50)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .glassBackground(in: Capsule(), tint: Color.DarkBackground, fallback: Color.DarkBackground)
        .opacity(isEnabled ? 1 : 0.4)
    }
}

/// A plain second choice under the main action.
private struct OnboardingLink: View {
    let title: LocalizedStringKey
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.app(.body, weight: .semibold))
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .foregroundColor(Color.SubtitleText)
                .frame(maxWidth: .infinity)
                .frame(height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Welcome

private struct WelcomePage: View {
    private struct Feature {
        let icon: String
        let colour: Color
        let title: LocalizedStringKey
        let subtitle: LocalizedStringKey
    }

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var showsAccounts = false
    @State private var showsFeatures = false
    @State private var importing = false
    @State private var transactionsBeforeImport = 0

    private let features = [
        Feature(icon: "list.bullet.rectangle.fill", colour: Color(hex: "#EC7A58"), title: "Log in seconds", subtitle: "Type an amount and pick a category. Apple Pay can even log for you."),
        Feature(icon: "chart.bar.xaxis", colour: Color(hex: "#279AF4"), title: "See where it goes", subtitle: "Spending by day, category and account, over any period."),
        Feature(icon: "target", colour: Color.IncomeGreen, title: "Plan ahead", subtitle: "Budgets, savings goals and debts, in any currency.")
    ]

    /// On a big screen the buttons stay with the text rather than at the far bottom edge.
    private var isWide: Bool {
        horizontalSizeClass == .regular
    }

    var body: some View {
        GeometryReader { proxy in
            ScrollView(showsIndicators: false) {
                VStack(spacing: 0) {
                    Spacer(minLength: 24)

                    title

                    featureList
                        .padding(.top, 44)

                    privacyLine
                        .padding(.top, 28)

                    if isWide {
                        buttons
                            .padding(.top, 32)
                    }

                    Spacer(minLength: 24)
                }
                .padding(.horizontal, 28)
                .onboardingColumn(420)
                // Centred when it fits, and scrolls when it doesn't, such as with large text.
                .frame(minHeight: max(0, proxy.size.height - (isWide ? 0 : buttonsHeight)))
            }
            .bottomBar {
                if !isWide {
                    buttons
                        .padding(.horizontal, 28)
                        .padding(.top, 8)
                        .padding(.bottom, 8)
                }
            }
        }
        .background(Color.PrimaryBackground.ignoresSafeArea())
        .settingsNavigationBar(hidden: true)
        .modifier(OnboardingDestination(isPresented: $showsAccounts) {
            AccountsView(mode: .welcome)
        })
        .onboardingDebugAdvance(from: .welcome, showsNext: $showsAccounts)
        .onAppear {
            showsFeatures = true
        }
        .diagnosedSheet("welcomeImport", isPresented: $importing, onDismiss: {
            // Closing the import without importing leaves the welcome page as it was.
            if DataController.shared.transactionCount() > transactionsBeforeImport {
                showsAccounts = true
            }
        }) {
            ImportDataView()
                .environmentObject(DataController.shared)
        }
    }

    /// The bottom bar: the button, the link under it, and their padding.
    private let buttonsHeight: CGFloat = 8 + 50 + 10 + 44 + 8

    private var title: some View {
        VStack(spacing: 6) {
            Image("AppIcon1_EG")
                .resizable()
                .frame(width: 92, height: 92)
                .clipShape(RoundedRectangle(cornerRadius: 21, style: .continuous))
                .shadow(color: Color.black.opacity(0.25), radius: 16, y: 8)
                .padding(.bottom, 16)
                .accessibilityHidden(true)

            Text("dime_name")
                .font(.app(.largeTitle, weight: .bold))
                .foregroundColor(Color.PrimaryText)
                .accessibilityAddTraits(.isHeader)

            Text("The simple, private expense tracker")
                .font(.app(.body))
                .foregroundColor(Color.SubtitleText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .multilineTextAlignment(.center)
    }

    private var featureList: some View {
        VStack(alignment: .leading, spacing: 26) {
            ForEach(features.indices, id: \.self) { index in
                featureRow(features[index])
                    .opacity(showsFeatures ? 1 : 0)
                    .offset(x: showsFeatures || reduceMotion ? 0 : -16)
                    .animation(.easeOut(duration: 0.4).delay(0.15 * Double(index + 1)), value: showsFeatures)
            }
        }
        .padding(.horizontal, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func featureRow(_ feature: Feature) -> some View {
        HStack(alignment: .top, spacing: 15) {
            Image(systemName: feature.icon)
                .font(.system(size: 22, weight: .medium))
                .foregroundColor(feature.colour)
                .frame(width: 48, height: 48)
                .background(feature.colour.opacity(colorScheme == .dark ? 0.26 : 0.14), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                Text(feature.title)
                    .font(.app(.title3, weight: .semibold))
                    .foregroundColor(Color.PrimaryText)

                Text(feature.subtitle)
                    .font(.app(.body))
                    .foregroundColor(Color.SubtitleText)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private var privacyLine: some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Image(systemName: "lock.fill")
                .font(.app(.footnote, weight: .medium))
                .accessibilityHidden(true)

            Text("No sign-up, no ads. Your data stays yours.")
                .font(.app(.subheadline, weight: .medium))
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundColor(Color.SubtitleText)
    }

    private var buttons: some View {
        VStack(spacing: 10) {
            OnboardingButton("Get Started") {
                showsAccounts = true
            }

            // Someone switching from another app can bring their history in first. The accounts and categories
            // steps that follow then show what the import made, to tidy up. A plain link, so it never looks more
            // like the way forward than Get Started.
            OnboardingLink(title: "Import from Another App") {
                transactionsBeforeImport = DataController.shared.transactionCount()
                importing = true
            }
        }
    }
}

// MARK: - Categories

/// Suggested categories as chips to switch on and off, a few on from the start, with the person's own among them.
struct OnboardingCategoriesView: View {
    @FetchRequest(sortDescriptors: [SortDescriptor(\.order)]) private var categories: FetchedResults<Category>
    @AppStorage("incomeTracking", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) private var incomeTracking: Bool = true
    @ObservedObject private var dataController = DataController.shared

    /// Categories of their own switched off here, kept so they can be switched back on.
    @State private var removed: [Chip] = []
    /// The order of the person's own categories when one was last switched, so it stays put as it goes off and on.
    @State private var ownOrder: [Bool: [String]] = [:]
    @State private var newCategory = false
    @State private var newIsIncome = false
    @State private var toEdit: Category?
    @State private var toDelete: Category?
    @State private var showsReminders = false

    private struct Chip: Identifiable {
        let id: String
        let name: String
        let emoji: String
        let colour: String?
        let income: Bool
        var category: Category?
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 20) {
                section("Expenses", income: false)

                if incomeTracking {
                    section("Income", income: true)
                }
            }
            .padding(.horizontal, .settingsPageInset)
            .padding(.top, 24)
            .padding(.bottom, 16)
            .onboardingColumn()
        }
        .bottomBar {
            OnboardingButton("Continue") {
                showsReminders = true
            }
            .padding(.horizontal, .settingsPageInset)
            .padding(.vertical, 8)
            .onboardingColumn()
        }
        .background(Color.PrimaryBackground.ignoresSafeArea())
        .settingsNavigationBar(hidden: false)
        .navigationTitle(Text("Categories"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    newCategory = true
                } label: {
                    Label("New Category", systemImage: "plus")
                }
            }
        }
        .modifier(OnboardingDestination(isPresented: $showsReminders) {
            OnboardingRemindersView()
        })
        .onboardingDebugAdvance(from: .categories, showsNext: $showsReminders)
        .diagnosedSheet("newCategory", isPresented: $newCategory) {
            if #available(iOS 16.0, *) {
                NewCategoryAlert(income: $newIsIncome, bottomSpacers: false)
                    .presentationDetents([.height(300)])
                    .presentationDragIndicator(.hidden)
            } else {
                NewCategoryAlert(income: $newIsIncome, bottomSpacers: true)
            }
        }
        .diagnosedSheet("editCategory", item: $toEdit) { category in
            if #available(iOS 16.0, *) {
                EditCategoryAlert(toEdit: category, bottomSpacers: false)
                    .presentationDetents([.height(300)])
                    .presentationDragIndicator(.hidden)
            } else {
                EditCategoryAlert(toEdit: category, bottomSpacers: true)
            }
        }
        .diagnosedSheet("deleteCategory", item: $toDelete) { category in
            DeleteCategoryAlert(toDelete: category, deleted: .constant(false))
        }
    }

    private func section(_ title: LocalizedStringKey, income: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            SettingsSectionHeader(title)

            Group {
                if #available(iOS 16.0, *) {
                    SentenceFlowLayout(spacing: 8, lineSpacing: 8) {
                        chipViews(income: income)
                    }
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 8, alignment: .leading)], alignment: .leading, spacing: 8) {
                        chipViews(income: income)
                    }
                }
            }
            // A new category's chip settles in. Switching one changes no ids, so nothing around it moves.
            .animation(.spring(response: 0.38, dampingFraction: 0.86), value: chips(income: income).map(\.id))
        }
    }

    private func chipViews(income: Bool) -> some View {
        ForEach(chips(income: income)) { chip in
            OnboardingCategoryChip(name: chip.name, emoji: chip.emoji, colour: chip.colour, isOn: chip.category != nil) {
                toggle(chip)
            }
            .contextMenu {
                if let category = chip.category {
                    Button {
                        toEdit = category
                    } label: {
                        Label("Edit", systemImage: "pencil")
                    }
                }
            }
        }
    }

    /// The suggestions, each on when there's a category like it, then the person's other categories. A chip keeps
    /// its place when it's switched.
    private func chips(income: Bool) -> [Chip] {
        var remaining = categories.filter { $0.income == income && !$0.isDeleted }
        var chips: [Chip] = []

        for suggestion in income ? SuggestedCategory.incomes : SuggestedCategory.expenses {
            let name = NSLocalizedString(suggestion.name, comment: "category name")
            let id = "suggestion-" + suggestion.name

            if let index = remaining.firstIndex(where: { $0.wrappedEmoji == suggestion.emoji || $0.wrappedName == name }) {
                let category = remaining.remove(at: index)
                chips.append(Chip(id: id, name: category.wrappedName, emoji: category.wrappedEmoji, colour: category.wrappedColour, income: income, category: category))
            } else {
                chips.append(Chip(id: id, name: name, emoji: suggestion.emoji, colour: nil, income: income))
            }
        }

        let own = remaining.map { category in
            Chip(id: ownID(category), name: category.wrappedName, emoji: category.wrappedEmoji, colour: category.wrappedColour, income: income, category: category)
        }
        let taken = Set(own.map(\.id))
        let order: [String] = ownOrder[income] ?? []
        let ownAndOff: [Chip] = own + removed.filter { $0.income == income && !taken.contains($0.id) }
        // Known ones in their kept places, then the rest as they come.
        let kept: [Chip] = order.compactMap { id in ownAndOff.first { $0.id == id } }
        let others: [Chip] = ownAndOff.filter { !order.contains($0.id) }
        return chips + kept + others
    }

    private func ownID(_ category: Category) -> String {
        "own-" + category.wrappedEmoji + category.wrappedName
    }

    private func toggle(_ chip: Chip) {
        guard let category = chip.category else {
            guard dataController.categoryCheck(name: chip.name, emoji: chip.emoji, income: chip.income).error == .none else { return }

            // The chip animates its own change: a fetch request's update can arrive outside `withAnimation`.
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            Onboarding.addCategory(name: chip.name, emoji: chip.emoji, colour: chip.colour ?? startingColour(chip), income: chip.income, in: dataController.container.viewContext)
            dataController.save()
            removed.removeAll { $0.id == chip.id }
            return
        }

        // A second tap can land before the first one's change is drawn.
        guard !category.isGone else { return }

        // An import can have filled it already, and then it's worth asking what happens to those.
        guard category.transactionCount == 0 else {
            toDelete = category
            return
        }

        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        if chip.id.hasPrefix("own-") {
            ownOrder[chip.income] = chips(income: chip.income).map(\.id).filter { $0.hasPrefix("own-") }
            var off = chip
            off.category = nil
            removed.append(off)
        }
        dataController.deleteCategory(category, fate: .move(to: nil))
    }

    /// A starting category switched off and on again comes back in its own colour, unless that's been taken.
    private func startingColour(_ chip: Chip) -> String? {
        guard !chip.income,
              let colour = Onboarding.startingExpenses.first(where: { "suggestion-" + $0.name == chip.id })?.colour,
              !categories.contains(where: { !$0.income && $0.wrappedColour == colour })
        else { return nil }
        return colour
    }
}

private struct OnboardingCategoryChip: View {
    let name: String
    let emoji: String
    let colour: String?
    let isOn: Bool
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Kept once the chip is off, so its colour fades away rather than turning grey first.
    @State private var lastColour: String?

    private var tint: Color {
        guard let colour = colour ?? lastColour else { return Color.SubtitleText }
        return colour == Onboarding.incomeColour || colour == "IncomeGreen" ? Color.IncomeGreen : Color(hex: colour)
    }

    private var switchAnimation: Animation {
        reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.34, dampingFraction: 0.78)
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Text(emoji)
                    .font(.app(.body))

                Text(name)
                    .font(.app(.body, weight: .medium))
                    .foregroundColor(Color.PrimaryText)
                    .lineLimit(1)

                symbol
            }
            .padding(.leading, 12)
            .padding(.trailing, 13)
            .frame(minHeight: 42)
            .background {
                // The grey fades out as the colour fades in over it, so neither shows through at the ends.
                ZStack {
                    Capsule()
                        .fill(colorScheme == .dark ? Color.SettingsBackground : Color.SecondaryBackground)
                        .opacity(isOn ? 0 : 1)

                    Capsule()
                        .fill(tint.opacity(colorScheme == .dark ? 0.24 : 0.17))
                        // The colour is only known once it's on: it shouldn't blend in from grey.
                        .animation(nil, value: tint)
                        .opacity(isOn ? 1 : 0)
                }
            }
            .contentShape(Capsule())
            .animation(switchAnimation, value: isOn)
        }
        .buttonStyle(OnboardingChipButtonStyle())
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(name))
        .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
        .onAppear {
            lastColour = colour ?? lastColour
        }
        .onChange(of: colour) { newColour in
            if let newColour {
                lastColour = newColour
            }
        }
    }

    /// The plus turns and shrinks away as the check grows in its place.
    private var symbol: some View {
        ZStack {
            Image(systemName: "plus")
                .foregroundColor(Color.SubtitleText)
                .rotationEffect(.degrees(isOn && !reduceMotion ? 90 : 0))
                .scaleEffect(isOn && !reduceMotion ? 0.4 : 1)
                .opacity(isOn ? 0 : 1)

            Image(systemName: "checkmark")
                .foregroundColor(tint)
                .brightness(colorScheme == .light ? -0.08 : 0)
                .animation(nil, value: tint)
                .scaleEffect(isOn || reduceMotion ? 1 : 0.4)
                .opacity(isOn ? 1 : 0)
        }
        .font(.app(.footnote, weight: .semibold))
        // One width for both, so switching a chip never moves the ones after it.
        .frame(width: 16)
    }
}

/// Gives a little under the finger and springs back.
private struct OnboardingChipButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.95 : 1)
            .opacity(configuration.isPressed && reduceMotion ? 0.7 : 1)
            .animation(configuration.isPressed ? .easeOut(duration: 0.12) : .spring(response: 0.32, dampingFraction: 0.62), value: configuration.isPressed)
    }
}

// MARK: - Reminders

struct OnboardingRemindersView: View {
    @Environment(\.finishOnboarding) private var finishOnboarding
    @Environment(\.usesVerticalBar) private var usesVerticalBar
    @Environment(\.colorScheme) private var colorScheme

    // Kept here and saved only when reminders are turned on, so Not Now leaves Settings as it was.
    @State private var dailyReminder = true
    @State private var upcomingCharges = true
    /// The evening, when there's a day's spending to log.
    @State private var option = 2
    @State private var customTime = Date.now
    @State private var isAsking = false

    private var deliveryTime: Date {
        switch option {
        case 1: return Calendar.current.date(bySettingHour: 8, minute: 0, second: 0, of: .now) ?? .now
        case 2: return Calendar.current.date(bySettingHour: 20, minute: 0, second: 0, of: .now) ?? .now
        default: return customTime
        }
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 0) {
                preview
                    .padding(.top, 32)
                    .padding(.bottom, 40)
                    .opacity(dailyReminder ? 1 : 0.4)
                    .animation(.easeInOut(duration: 0.2), value: dailyReminder)

                VStack(spacing: 0) {
                    NotificationToggleRow(title: "Daily Check-in", subtitle: "A nudge to log the day's spending", isOn: $dailyReminder)
                    Divider()
                    NotificationToggleRow(title: "Upcoming Charges", subtitle: "A heads-up before a recurring expense is logged", isOn: $upcomingCharges)
                }
                .settingsSectionRows()

                SettingsSectionHeader("Time")
                    .padding(.top, .settingsHeaderSpacing)

                NotificationTimeRows(option: $option, customTime: $customTime)
            }
            .padding(.horizontal, .settingsPageInset)
            .padding(.bottom, 16)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .onboardingColumn()
        }
        .softBottomEdge()
        .bottomBar {
            VStack(spacing: 4) {
                OnboardingButton("Turn On Reminders", action: turnOn)
                    .disabled(isAsking || !(dailyReminder || upcomingCharges))

                // The Duo's side bar has room for icons, not words.
                if usesVerticalBar {
                    OnboardingLink(title: "Not Now", action: finish)
                }
            }
            .padding(.horizontal, .settingsPageInset)
            .padding(.vertical, 8)
            .onboardingColumn()
        }
        .background(Color.PrimaryBackground.ignoresSafeArea())
        .settingsNavigationBar(hidden: false)
        .navigationTitle(Text("Reminders"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // The condition goes inside the item: `if` in toolbar content needs iOS 16.
            ToolbarItem(placement: .navigationBarTrailing) {
                if !usesVerticalBar {
                    Button("Not Now", action: finish)
                        .font(.app(.body, weight: .semibold))
                        .disabled(isAsking)
                }
            }
        }
    }

    /// The daily check-in as it will arrive.
    private var preview: some View {
        HStack(spacing: 11) {
            Image("AppIcon1_EG")
                .resizable()
                .frame(width: 38, height: 38)
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))

            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("Keep the streak going!")
                        .font(.app(.subheadline, weight: .semibold))
                        .foregroundColor(Color.PrimaryText)

                    Spacer(minLength: 0)

                    Text(deliveryTime.formatted(date: .omitted, time: .shortened))
                        .font(.app(.footnote))
                        .foregroundColor(Color.SubtitleText)
                        .lineLimit(1)
                        .layoutPriority(1)
                }

                Text("Remember to input your expenses today.")
                    .font(.app(.subheadline))
                    .foregroundColor(Color.PrimaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 13)
        .background {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(colorScheme == .dark ? Color.SettingsBackground : Color.white)
                .shadow(color: Color.black.opacity(colorScheme == .dark ? 0 : 0.1), radius: 12, y: 5)
        }
        .accessibilityElement(children: .combine)
    }

    private func turnOn() {
        isAsking = true

        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound]) { granted, _ in
            DispatchQueue.main.async {
                if granted {
                    save()
                } else {
                    // As in Settings: allowing them later in the Settings app turns them on.
                    Onboarding.defaults.set(false, forKey: "notificationsEnabled")
                }
                finish()
            }
        }
    }

    private func save() {
        let defaults = Onboarding.defaults
        defaults.set(dailyReminder, forKey: NotificationScheduler.dailyReminderKey)
        defaults.set(upcomingCharges, forKey: NotificationScheduler.upcomingChargesKey)
        defaults.set(option, forKey: "notificationOption")

        if option == 3 {
            let time = Calendar.current.dateComponents([.hour, .minute], from: customTime)
            defaults.set(time.hour ?? 20, forKey: "customHour")
            defaults.set(time.minute ?? 0, forKey: "customMinute")
        }

        defaults.set(true, forKey: "notificationsEnabled")
        defaults.set(true, forKey: "showNotifications")
        NotificationScheduler.shared.reschedule()
    }

    private func finish() {
        finishOnboarding?()
    }
}
