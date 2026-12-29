//
//  PlanPage.swift
//  DimeMac
//
//  Budgets as a table under what's left to spend, then goals and debts as cards. The Goals & debts tab shows the
//  cards larger, with each one's monthly amount, next date and what's left.
//

import CoreData
import SwiftUI

struct PlanPage: View {
    @EnvironmentObject private var model: MacModel
    @EnvironmentObject private var data: DataController
    @State private var showsNewBudget = false
    @State private var showsNewGoal = false
    /// Group budgets unfolded to show what each of their categories spent.
    @State private var unfolded: Set<NSManagedObjectID> = []

    var body: some View {
        let _ = model.revision
        let budgets = data.getAllBudgets().filter { $0.category != nil }
        let groupBudgets = data.visibleGroupBudgets()
        let goals = data.accounts(of: .goal)
        let debts = data.accounts(of: .debt)

        VStack(spacing: 0) {
            PageHeader(title: "Plan", subtitle: subtitle(budgets: budgets.count + groupBudgets.count, goals: goals.count, debts: debts.count)) {
                Segmented(options: [(0, "Budgets"), (1, "Goals & debts")], selection: $model.planTab)
                    .clickProbe("planTabs")
                if model.planTab == 0 {
                    Button {
                        showsNewBudget = true
                    } label: {
                        HStack(spacing: 5) {
                            DimeIcon("plus", size: 13)
                            Text("New Budget")
                        }
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .accessibilityIdentifier("newBudget")
                    .clickProbe("newBudget")
                } else {
                    Button {
                        showsNewGoal = true
                    } label: {
                        HStack(spacing: 5) {
                            DimeIcon("plus", size: 13)
                            Text("New Goal or Debt")
                        }
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .accessibilityIdentifier("newGoalOrDebt")
                }
            }

            ScrollView(.vertical, showsIndicators: false) {
                if model.planTab == 0 {
                    if budgets.isEmpty && groupBudgets.isEmpty && mainBudget == nil && goals.isEmpty && debts.isEmpty {
                        EmptyState(symbol: "clock", title: "No budgets yet",
                                   message: "Set a limit for a category, or for all your spending, and Dime shows how much is left each day.") {
                            Button("New Budget") { showsNewBudget = true }.buttonStyle(PrimaryButtonStyle())
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 0) {
                            overview(budgets)
                            budgetTable(budgets, groupBudgets: groupBudgets)
                            if !goals.isEmpty || !debts.isEmpty {
                                goalsSection(goals: goals, debts: debts)
                            }
                        }
                        .padding(.horizontal, 20)
                        .padding(.bottom, 20)
                    }
                } else {
                    goalsTab(goals: goals, debts: debts)
                }
            }
        }
        .onAppear { if data.isStoreLoaded { data.updateBudgetDates() } }
        .sheet(isPresented: $showsNewGoal) {
            NewGoalSheet().environmentObject(data).environmentObject(model)
        }
        .sheet(isPresented: $showsNewBudget) {
            NewBudgetSheet().environmentObject(data).environmentObject(model)
        }
    }

    private var mainBudget: MainBudget? {
        (try? data.container.viewContext.fetch(data.fetchRequestForMainBudget()))?.first
    }

    private func subtitle(budgets: Int, goals: Int, debts: Int) -> String {
        let month = Date().formatted(.dateTime.month(.wide).year())
        if model.planTab == 0 { return "\(month) · \(budgets) budget\(budgets == 1 ? "" : "s")" }
        return "\(goals) goal\(goals == 1 ? "" : "s") · \(debts) debt\(debts == 1 ? "" : "s")"
    }

    // MARK: Budgets

    @ViewBuilder private func overview(_ budgets: [Budget]) -> some View {
        let monthly = budgets.filter { $0.type == 3 }.map(model.figures(for:))
        let overall = mainBudget.map(model.figures(for:))
        let total: Double = overall?.total ?? monthly.reduce(0) { $0 + $1.total }
        let spent: Double = overall?.spent ?? monthly.reduce(0) { $0 + $1.spent }
        let left = total - spent
        let calendar = model.calendar
        let end = mainBudget?.endDate ?? (calendar.dateInterval(of: .month, for: .now)?.end ?? .now)
        let daysLeft = max(1, calendar.dateComponents([.day], from: calendar.startOfDay(for: .now), to: end).day ?? 1)

        if total > 0 {
            HStack(alignment: .bottom, spacing: 40) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(overviewTitle).font(.system(size: 12)).foregroundStyle(DM.secondary)
                    MoneyText(amount: left, currencyCode: model.mainCurrency, sign: left < 0 ? .expense : .none, size: 28, weight: .semibold,
                              colour: left < 0 ? DM.over : DM.ink)
                    Text("\(MoneyText.string(max(left, 0) / Double(daysLeft), currencyCode: model.mainCurrency, showCents: false)) a day for the next \(daysLeft) day\(daysLeft == 1 ? "" : "s")")
                        .font(.system(size: 12)).foregroundStyle(DM.secondary)
                }
                VStack(spacing: 8) {
                    HStack {
                        Text("\(MoneyText.string(spent, currencyCode: model.mainCurrency)) spent")
                        Spacer()
                        Text("\(MoneyText.string(total, currencyCode: model.mainCurrency, showCents: false)) budget")
                    }
                    .font(.system(size: 12)).foregroundStyle(DM.secondary).monospacedDigit()
                    ProgressBar(share: total > 0 ? spent / total : 0, colour: left < 0 ? DM.over : DM.ink, height: 8)
                }
                .padding(.bottom, 6)
            }
            .padding(.top, 4)
            .padding(.bottom, 24)
        }
    }

    private func budgetTable(_ budgets: [Budget], groupBudgets: [(budget: GroupBudget, group: CategoryGroup, members: [Category])]) -> some View {
        // Narrower columns in a narrow window, so the progress bars keep room to mean something.
        let isNarrow = model.isPageNarrow
        let (name, resetsWidth, amounts, leftWidth): (CGFloat, CGFloat, CGFloat, CGFloat) = isNarrow ? (150, 76, 170, 112) : (220, 100, 220, 120)
        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                Text("Budget").frame(width: name, alignment: .leading)
                if !model.isPageTiny { Text("Resets").frame(width: resetsWidth, alignment: .leading) }
                Text("Progress").frame(maxWidth: .infinity, alignment: .leading)
                Text("Spent").frame(width: amounts, alignment: .trailing)
                Text("Left").frame(width: leftWidth, alignment: .trailing)
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(DM.secondary)
            .padding(.horizontal, 8)
            .frame(height: 28)
            .overlay(alignment: .bottom) { Rectangle().fill(DM.line).frame(height: 1) }
            Color.clear.frame(height: 8)

            ForEach(budgets, id: \.objectID) { budget in
                let figures = model.figures(for: budget)
                let left = figures.left
                let spent = figures.spent
                let over = figures.isOver
                HStack(spacing: 0) {
                    HStack(spacing: 10) {
                        EmojiTile(emoji: budget.wrappedEmoji, colour: budget.wrappedColour)
                        Text(budget.wrappedName).lineLimit(1)
                    }
                    .frame(width: name, alignment: .leading)
                    if !model.isPageTiny {
                        Text(resets(budget.type)).foregroundStyle(DM.secondary).frame(width: resetsWidth, alignment: .leading)
                    }
                    ProgressBar(share: figures.total > 0 ? spent / figures.total : 0, colour: over ? DM.over : DM.ink)
                        .frame(maxWidth: 240)
                        .padding(.trailing, isNarrow ? 8 : 0)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    HStack(spacing: 4) {
                        MoneyText(amount: spent, currencyCode: model.mainCurrency)
                        Text("of").foregroundStyle(DM.secondary)
                        MoneyText(amount: figures.total, currencyCode: model.mainCurrency, allowsCents: false)
                    }
                    .fixedSize()
                    .frame(width: amounts, alignment: .trailing)
                    Text(over ? "\(MoneyText.string(-left, currencyCode: model.mainCurrency)) over" : "\(MoneyText.string(left, currencyCode: model.mainCurrency)) left")
                        .monospacedDigit()
                        .foregroundStyle(over ? DM.over : DM.secondary)
                        .frame(width: leftWidth, alignment: .trailing)
                }
                .font(.system(size: 13))
                .padding(.horizontal, 8)
                .frame(height: 36)
            }

            // A group's budget unfolds to what each of its categories spent. Only on the Mac: the iPhone taps in.
            ForEach(groupBudgets, id: \.budget.objectID) { entry in
                let result = model.figures(for: entry.budget, members: entry.members)
                let figures = result.figures
                let open = unfolded.contains(entry.budget.objectID)
                let colour = entry.group.wrappedColour(members: entry.members)
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        if open { unfolded.remove(entry.budget.objectID) } else { unfolded.insert(entry.budget.objectID) }
                    }
                } label: {
                    HStack(spacing: 0) {
                        HStack(spacing: 10) {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Color(dimeColour: colour).opacity(0.2))
                                .frame(width: 20, height: 20)
                                .overlay(Image(systemName: "folder.fill").font(.system(size: 10, weight: .semibold)).foregroundStyle(Color(dimeColour: colour)))
                            Text(entry.group.wrappedName).lineLimit(1)
                                .accessibilityLabel(Text("\(entry.group.wrappedName), group"))
                            Image(systemName: open ? "chevron.down" : "chevron.forward").font(.system(size: 10, weight: .semibold)).foregroundStyle(DM.secondary).accessibilityHidden(true)
                        }
                        .frame(width: name, alignment: .leading)
                        if !model.isPageTiny {
                            Text(resets(entry.budget.type)).foregroundStyle(DM.secondary).frame(width: resetsWidth, alignment: .leading)
                        }
                        ProgressBar(share: figures.total > 0 ? figures.spent / figures.total : 0, colour: figures.isOver ? DM.over : DM.ink)
                            .frame(maxWidth: 240)
                            .padding(.trailing, isNarrow ? 8 : 0)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        HStack(spacing: 4) {
                            MoneyText(amount: figures.spent, currencyCode: model.mainCurrency)
                            Text("of").foregroundStyle(DM.secondary)
                            MoneyText(amount: figures.total, currencyCode: model.mainCurrency, allowsCents: false)
                        }
                        .fixedSize()
                        .frame(width: amounts, alignment: .trailing)
                        Text(figures.isOver ? "\(MoneyText.string(-figures.left, currencyCode: model.mainCurrency)) over" : "\(MoneyText.string(figures.left, currencyCode: model.mainCurrency)) left")
                            .monospacedDigit()
                            .foregroundStyle(figures.isOver ? DM.over : DM.secondary)
                            .frame(width: leftWidth, alignment: .trailing)
                    }
                    .font(.system(size: 13))
                    .padding(.horizontal, 8)
                    .frame(height: 36)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityValue(Text(open ? "Expanded" : "Collapsed"))
                .accessibilityAddTraits(.isButton)

                if open {
                    ForEach(result.split, id: \.category.objectID) { part in
                        HStack(spacing: 10) {
                            EmojiTile(emoji: part.category.wrappedEmoji, colour: part.category.wrappedColour)
                            Text(part.category.wrappedName).lineLimit(1)
                            Spacer(minLength: 8)
                            MoneyText(amount: part.spent, currencyCode: model.mainCurrency).fixedSize()
                        }
                        .font(.system(size: 13))
                        .padding(.leading, 38)
                        .padding(.trailing, 8)
                        .frame(height: 30)
                    }
                    if result.split.isEmpty {
                        Text("Nothing spent yet.").font(.system(size: 12)).foregroundStyle(DM.secondary)
                            .padding(.leading, 38).frame(height: 30)
                    }
                }
            }
        }
    }

    /// The overall budget's own period: "Left to spend this week" for a weekly one.
    private var overviewTitle: String {
        switch mainBudget?.type ?? 3 {
        case 1: return "Left to spend today"
        case 2: return "Left to spend this week"
        case 4: return "Left to spend this year"
        default: return "Left to spend in \(Date().formatted(.dateTime.month(.wide)))"
        }
    }

    private func resets(_ type: Int16) -> String {
        switch type {
        case 1: return "Daily"
        case 2: return "Weekly"
        case 3: return "Monthly"
        case 4: return "Yearly"
        default: return "—"
        }
    }

    // MARK: Goals and debts

    private func goalsSection(goals: [Account], debts: [Account]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("Goals and debts").font(.system(size: 13, weight: .semibold))
                Spacer()
                Text(monthlySummary(goals: goals, debts: debts)).font(.system(size: 12)).foregroundStyle(DM.secondary)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 230), spacing: 12)], spacing: 12) {
                ForEach(goals + debts, id: \.objectID) { account in
                    GoalCard(account: account, detailed: false)
                }
            }
        }
        .padding(.top, 28)
    }

    private func goalsTab(goals: [Account], debts: [Account]) -> some View {
        Group {
            if goals.isEmpty && debts.isEmpty {
                EmptyState(symbol: "target", title: "No goals or debts yet",
                           message: "Save toward something, or pay something off. Goals and debts you add here show up on your iPhone too.") {
                    Button("New Goal or Debt") { showsNewGoal = true }.buttonStyle(PrimaryButtonStyle())
                }
            } else {
                VStack(alignment: .leading, spacing: 20) {
                    if !goals.isEmpty { cardGrid("Goals", goals) }
                    if !debts.isEmpty { cardGrid("Debts", debts) }
                }
                .padding(.top, 12)
                .padding(.horizontal, 20)
                .padding(.bottom, 20)
            }
        }
    }

    private func cardGrid(_ title: String, _ accounts: [Account]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.system(size: 13, weight: .semibold))
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                ForEach(accounts, id: \.objectID) { account in
                    GoalCard(account: account, detailed: true)
                }
            }
        }
    }

    private func monthlySummary(goals: [Account], debts: [Account]) -> String {
        let paying = debts.reduce(0) { $0 + $1.paymentAmount }
        var parts: [String] = []
        if !goals.isEmpty { parts.append("\(goals.count) goal\(goals.count == 1 ? "" : "s")") }
        if paying > 0 { parts.append("paying \(MoneyText.string(paying, currencyCode: model.mainCurrency, showCents: false)) a month") }
        return parts.joined(separator: " · ")
    }
}

struct GoalCard: View {
    @ObservedObject var account: Account
    let detailed: Bool
    @EnvironmentObject private var model: MacModel

    var body: some View {
        let converter = model.converter
        let currency = account.currency(mainCurrency: model.mainCurrency)
        Panel {
            HStack(alignment: .top, spacing: 10) {
                SymbolTile(symbol: account.wrappedSymbol, size: 32)
                VStack(alignment: .leading, spacing: 1) {
                    Text(account.wrappedName).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Text(kindLine).font(.system(size: 12)).foregroundStyle(DM.secondary).lineLimit(1)
                }
                .layoutPriority(1)
                Spacer(minLength: 4)
                Text("\(Int((share * 100).rounded()))%").font(.system(size: 12)).foregroundStyle(DM.secondary).monospacedDigit().fixedSize()
            }
            if account.isDebt {
                let status = account.debtStatus(using: converter)
                amountLine(status.borrowed - status.owed, of: status.borrowed, currency: currency)
                ProgressBar(share: status.paidShare)
                Text(status.isPaidOff ? "Paid off" : "\(MoneyText.string(status.owed, currencyCode: currency, showCents: false)) left"
                     + (status.payment > 0 ? " · \(MoneyText.string(status.payment, currencyCode: currency, showCents: false)) a month" : ""))
                    .font(.system(size: 12)).foregroundStyle(DM.secondary).lineLimit(1).padding(.top, 10)
            } else {
                let progress = account.goalProgress(using: converter)
                amountLine(progress.repeatsMonthly ? progress.savedThisMonth : progress.saved, of: progress.target, currency: currency,
                           suffix: progress.repeatsMonthly ? "this month" : "")
                ProgressBar(share: progress.share)
                Text(progress.isReached ? "Reached" : (progress.hasTarget ? "\(MoneyText.string(progress.remaining, currencyCode: currency, showCents: false)) to go" : "No target"))
                    .font(.system(size: 12)).foregroundStyle(DM.secondary).padding(.top, 10)
            }
        }
    }

    private var share: Double {
        account.isDebt ? account.debtStatus(using: model.converter).paidShare : account.goalProgress(using: model.converter).share
    }

    private var kindLine: String {
        if account.isDebt {
            return account.interestRate > 0 ? "Debt · \(String(format: "%.1f", account.interestRate))% interest" : "Debt"
        }
        if let date = account.targetDate {
            return "Goal · by \(date.formatted(.dateTime.month(.abbreviated).year()))"
        }
        return account.repeatsMonthly ? "Goal · every month" : "Goal · no deadline"
    }

    private func amountLine(_ value: Double, of target: Double, currency: String, suffix: String = "") -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            MoneyText(amount: max(value, 0), currencyCode: currency, size: 20, weight: .semibold, allowsCents: false)
                .fixedSize()
            if target > 0 {
                Text("of \(MoneyText.string(target, currencyCode: currency, showCents: false))\(suffix.isEmpty ? "" : " " + suffix)").font(.system(size: 13)).foregroundStyle(DM.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .padding(.top, 14)
        .padding(.bottom, 8)
    }
}

/// A category budget: which category, how much, and how often it resets.
struct NewBudgetSheet: View {
    @EnvironmentObject private var data: DataController
    @EnvironmentObject private var model: MacModel
    @Environment(\.dismiss) private var dismiss
    @State private var categoryID: NSManagedObjectID?
    @State private var amountText = ""
    @State private var type: Int16 = 3

    var body: some View {
        let categories = data.getAllCategories(income: false).filter { $0.budget == nil }
        VStack(alignment: .leading, spacing: 16) {
            Text("New Budget").font(.system(size: 15, weight: .semibold))
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                GridRow {
                    Text("Category").font(.system(size: 12)).foregroundStyle(DM.secondary).gridColumnAlignment(.trailing)
                    Picker("Category", selection: $categoryID) {
                        Text("Choose…").tag(NSManagedObjectID?.none)
                        ForEach(categories, id: \.objectID) { category in
                            Text("\(category.wrappedEmoji)  \(category.wrappedName)").tag(Optional(category.objectID))
                        }
                    }
                    .labelsHidden()
                }
                GridRow {
                    Text("Amount").font(.system(size: 12)).foregroundStyle(DM.secondary)
                    TextField("400", text: $amountText).textFieldStyle(.roundedBorder).sanitizingAmount($amountText)
                }
                GridRow {
                    Text("Resets").font(.system(size: 12)).foregroundStyle(DM.secondary)
                    Picker("Resets", selection: $type) {
                        Text("Daily").tag(Int16(1))
                        Text("Weekly").tag(Int16(2))
                        Text("Monthly").tag(Int16(3))
                        Text("Yearly").tag(Int16(4))
                    }
                    .labelsHidden()
                }
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(SecondaryButtonStyle()).keyboardShortcut(.cancelAction)
                Button("Add Budget", action: save).buttonStyle(PrimaryButtonStyle()).keyboardShortcut(.defaultAction)
                    .disabled(categoryID == nil || (AmountInput.parse(amountText) ?? 0) <= 0)
            }
        }
        .padding(20)
        .frame(width: 380)
    }

    private func save() {
        guard let id = categoryID, let category = try? data.container.viewContext.existingObject(with: id) as? Category,
              let amount = AmountInput.parse(amountText), amount > 0 else { return }
        let calendar = model.calendar // Weeks start on the day chosen in Settings, as on the iPhone.
        let today = calendar.startOfDay(for: .now)
        let start: Date
        switch type {
        case 2: start = calendar.dateInterval(of: .weekOfYear, for: today)?.start ?? today
        case 3: start = calendar.dateInterval(of: .month, for: today)?.start ?? today
        case 4: start = calendar.dateInterval(of: .year, for: today)?.start ?? today
        default: start = today
        }
        let budget = Budget(context: data.container.viewContext)
        budget.category = category
        budget.startDate = start
        budget.amount = amount
        budget.dateCreated = .now
        budget.type = type
        budget.id = UUID()
        data.save()
        dismiss()
    }
}

/// A new goal (save up to an amount, or an amount every month) or debt (what's owed, the rate, the monthly payment).
struct NewGoalSheet: View {
    @EnvironmentObject private var data: DataController
    @EnvironmentObject private var model: MacModel
    @Environment(\.dismiss) private var dismiss
    @State private var isDebt = false
    @State private var name = ""
    @State private var symbol = "target"
    @State private var amount = ""
    @State private var monthly = false
    @State private var rate = ""
    @State private var payment = ""

    private static let goalSymbols = ["target", "airplane", "house", "car", "gift", "graduationcap", "heart", "umbrella"]
    private static let debtSymbols = ["creditcard", "car", "house", "graduationcap", "building.columns", "banknote"]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Spacer()
                Segmented(options: [(false, "Goal"), (true, "Debt")], selection: $isDebt)
                Spacer()
            }
            row("Name") { BoxedTextField(placeholder: isDebt ? "Car loan" : "Japan trip", text: $name) }
            row("Icon") {
                HStack(spacing: 6) {
                    ForEach(isDebt ? Self.debtSymbols : Self.goalSymbols, id: \.self) { item in
                        Button { symbol = item } label: {
                            DimeIcon(item, size: 15)
                                .foregroundStyle(symbol == item ? DM.inkReversed : DM.secondary)
                                .frame(width: 30, height: 28)
                                .background(symbol == item ? DM.ink : DM.track, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(item)
                    }
                }
            }
            if isDebt {
                row("Owed") { BoxedTextField(placeholder: "0", text: $amount).sanitizingAmount($amount) }
                row("Interest") { BoxedTextField(placeholder: "% a year, optional", text: $rate).sanitizingAmount($rate) }
                row("Payment") { BoxedTextField(placeholder: "A month, optional", text: $payment).sanitizingAmount($payment) }
            } else {
                row("Target") { BoxedTextField(placeholder: "0", text: $amount).sanitizingAmount($amount) }
                row("") {
                    Toggle("Save this much every month", isOn: $monthly).toggleStyle(.checkbox).tint(DM.ink)
                }
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(SecondaryButtonStyle()).keyboardShortcut(.cancelAction)
                Button(isDebt ? "Add Debt" : "Add Goal", action: add)
                    .buttonStyle(PrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || number(amount) <= 0)
            }
            .padding(.top, 6)
        }
        .padding(20)
        .frame(width: 420)
        .onChange(of: isDebt) { symbol = isDebt ? "creditcard" : "target" }
    }

    private func row<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 12) {
            Text(label).font(.system(size: 13)).foregroundStyle(DM.secondary).frame(width: 64, alignment: .trailing)
            content()
        }
    }

    private func number(_ text: String) -> Double {
        AmountInput.parse(text) ?? 0
    }

    private func add() {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        let account: Account
        if isDebt {
            account = data.addDebt(named: trimmed, symbol: symbol, owed: number(amount), yearlyRate: number(rate), payment: number(payment))
        } else {
            account = data.addGoal(named: trimmed, symbol: symbol, target: number(amount), repeatsMonthly: monthly, deadline: nil, alreadySaved: 0)
        }
        MacCurrency.stamp(account, with: model.mainCurrency)
        data.save()
        dismiss()
    }
}
