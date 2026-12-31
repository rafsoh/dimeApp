//
//  ImportSheet.swift
//  DimeMac
//
//  Imports a CSV file: match its columns, its categories and its accounts, look it over, import. Reading the file,
//  finding duplicates and adding the rows are the iPhone's CSVImportSession.
//

import CoreData
import SwiftUI
import UniformTypeIdentifiers

/// The Import row in Settings, and the sheet it opens.
struct ImportRow: View {
    @EnvironmentObject private var data: DataController
    @State private var file: OpenedFile?
    @State private var problem: String?

    struct OpenedFile: Identifiable {
        let id = UUID()
        let name: String
        let session: CSVImportSession
    }

    var body: some View {
        SettingsRow(title: String(localized: "Import transactions"), detail: String(localized: "From a CSV file, such as one from your bank or another app. You check everything before it’s added.")) {
            Button("Import CSV", action: choose).buttonStyle(SecondaryButtonStyle())
        }
        .sheet(item: $file) { file in
            ImportSheet(fileName: file.name, session: file.session)
        }
        .alert("Couldn’t import this file", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(problem ?? "")
        }
    }

    private func choose() {
        #if DEBUG
        // Click tests can't use the system's open panel. Only with the demo's in-memory store.
        if MacDemo.isRequested, ProcessInfo.processInfo.arguments.contains("-macImportSample") {
            open(Self.sample, named: "Sample.csv")
            return
        }
        #endif
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.commaSeparatedText, .tabSeparatedText, .plainText]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let contents = try? Data(contentsOf: url), let text = CSVTable.text(from: contents) else {
            problem = String(localized: "Dime couldn’t read it.")
            return
        }
        open(text, named: url.lastPathComponent)
    }

    private func open(_ text: String, named name: String) {
        guard let table = CSVTable.parse(text) else {
            problem = String(localized: "There are no transactions in it. Dime reads CSV files with a date and an amount on each line.")
            return
        }
        var session = CSVImportSession()
        session.load(table, from: data)
        file = OpenedFile(name: name, session: session)
    }

    #if DEBUG
    private static let sample = """
    Date,Note,Amount,Category,Type,Account
    2026-01-05,Test bakery,4.50,Import test food,Expense,Import test card
    2026-01-06,Test cinema,12.00,Import test fun,Expense,Import test card
    2026-01-07,Test salary,900.00,Import test pay,Income,Import test card
    """
    #endif
}

struct ImportSheet: View {
    private enum Step { case columns, categories, accounts, review, finished }

    let fileName: String

    @EnvironmentObject private var data: DataController
    @EnvironmentObject private var model: MacModel
    @ObservedObject private var status = DataController.shared.syncStatus
    @Environment(\.dismiss) private var dismiss
    @State private var session: CSVImportSession
    @State private var step = Step.columns
    @State private var usesCustomFormat = false
    @State private var customFormat = ""
    @State private var isImporting = false
    @State private var importedCount = 0
    @State private var importFailed = false
    @State private var showsSkipped = false
    @State private var showsPossible = false
    /// Goes up when iCloud's entries are in, which nothing here would otherwise notice.
    @State private var arrivals = 0

    init(fileName: String, session: CSVImportSession) {
        self.fileName = fileName
        _session = State(initialValue: session)
    }

    private var steps: [Step] { [.columns, .categories] + (session.showsAccountsStep ? [.accounts] : []) + [.review] }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).dmText(.heading)
                Spacer()
                if let index = steps.firstIndex(of: step) {
                    Text("Step \(index + 1) of \(steps.count)").dmText(.detail).foregroundStyle(DM.secondary)
                }
            }
            Text(subtitle).dmText(.body).foregroundStyle(DM.secondary).lineLimit(2)
                .frame(maxWidth: .infinity, minHeight: 34, alignment: .topLeading)
                .padding(.top, 4)
            ScrollView {
                VStack(spacing: 0) { content }.frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.top, 8)
            Rectangle().fill(DM.line).frame(height: 1).padding(.bottom, 14)
            HStack(spacing: 8) {
                if step != .finished, step != .columns {
                    Button("Back", action: back).buttonStyle(SecondaryButtonStyle()).disabled(isImporting)
                }
                Text(problem ?? "").dmText(.detail).foregroundStyle(DM.over).lineLimit(2)
                Spacer(minLength: 8)
                if step != .finished {
                    Button("Cancel") { dismiss() }.buttonStyle(SecondaryButtonStyle()).keyboardShortcut(.cancelAction).disabled(isImporting)
                }
                Button(nextTitle, action: next)
                    .buttonStyle(PrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
                    .disabled(problem != nil || isImporting)
                    .accessibilityIdentifier("importNext")
            }
        }
        .padding(20)
        .frame(width: 600, height: 540)
        .background(DM.background)
        .interactiveDismissDisabled(isImporting)
        .onReceive(NotificationCenter.default.publisher(for: DataController.dataIsCurrentNotification)) { _ in arrivals += 1 }
        // Entries that came in while this waited may be in the file too.
        .onChange(of: isWaitingForICloud) { _, waiting in if !waiting, step == .review { findDuplicates() } }
        .onChange(of: model.revision) { if step == .review, !isImporting { findDuplicates() } }
        .alert("Nothing was imported", isPresented: $importFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Dime couldn’t save the transactions. Make sure this Mac has free space, then try again.")
        }
    }

    private var readiness: RestoreReadiness.Answer {
        _ = arrivals
        return status.restoreReadiness(isGateOpen: data.isDataCurrentWithICloud).answer
    }

    /// Until iCloud's data is in, what's already in Dime can't be told from what's new.
    private var isWaitingForICloud: Bool { readiness == .waiting }

    @discardableResult
    private func findDuplicates() -> Bool {
        session.findDuplicates(in: data, mainCurrency: model.mainCurrency)
    }

    // MARK: Text

    private var title: String {
        switch step {
        case .columns: return String(localized: "Match the columns")
        case .categories: return String(localized: "Match the categories")
        case .accounts: return String(localized: "Match the accounts")
        case .review: return String(localized: "Review the import")
        case .finished: return String(localized: "Import complete")
        }
    }

    private var subtitle: String {
        switch step {
        case .columns: return String(localized: "Which column of “\(fileName)” holds what. Dime made its best guess.")
        case .categories: return String(localized: "Where each category in the file goes. Ones Dime doesn’t have are made for you.")
        case .accounts: return session.linksAccounts
            ? String(localized: "Where each account in the file goes. Ones Dime doesn’t have are made for you.")
            : String(localized: "The file doesn’t name accounts. Choose where its transactions go.")
        case .review: return String(localized: "This is what will be added to Dime, on every device you sync with.")
        case .finished: return String(localized: "\(importedCount) transactions were added to Dime.")
        }
    }

    private var nextTitle: String {
        switch step {
        case .columns, .categories, .accounts: return String(localized: "Continue")
        case .review: return isImporting ? String(localized: "Importing…") : String(localized: "Import \(session.rowsToImport.count)")
        case .finished: return String(localized: "Done")
        }
    }

    /// Why the next step can't be taken yet.
    private var problem: String? {
        switch step {
        case .columns:
            if session.mapping[.date] == nil { return String(localized: "Choose the date column.") }
            if session.mapping[.amount] == nil { return String(localized: "Choose the amount column.") }
            if session.parsed.rows.isEmpty {
                return session.dateFormat.isEmpty || session.parsed.skipped[.date] != nil
                    ? String(localized: "Check the date format.") : String(localized: "None of the rows can be read.")
            }
            return nil
        case .review:
            if isWaitingForICloud { return status.incomingProblem?.message ?? String(localized: "Waiting for iCloud to finish syncing.") }
            return session.rowsToImport.isEmpty ? String(localized: "Everything in this file is already in Dime.") : nil
        case .categories, .accounts, .finished: return nil
        }
    }

    // MARK: Steps

    @ViewBuilder private var content: some View {
        switch step {
        case .columns: columns
        case .categories: categories
        case .accounts: accounts
        case .review: review
        case .finished: EmptyView()
        }
    }

    private func row<Control: View>(_ title: String, detail: String = "", @ViewBuilder control: () -> Control) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).dmText(.body).lineLimit(1)
                if !detail.isEmpty { Text(detail).dmText(.detail).foregroundStyle(DM.secondary).lineLimit(1) }
            }
            Spacer(minLength: 16)
            control()
        }
        .frame(minHeight: 44)
        .padding(.trailing, 4)
    }

    @ViewBuilder private var columns: some View {
        ForEach(ImportField.allCases, id: \.self) { field in
            row(NSLocalizedString(field.title, comment: ""), detail: field == .amount ? amountReading : sample(of: field)) {
                MenuField(options: columnOptions(required: field.isRequired), selection: column(for: field))
                    .frame(width: 240)
                    .accessibilityIdentifier("importColumn-\(field.title)")
            }
            if field == .date, session.mapping[.date] != nil { dateFormatRow }
        }
    }

    private var dateFormatRow: some View {
        row(String(localized: "Date format"), detail: dateReading) {
            VStack(alignment: .trailing, spacing: 6) {
                if !session.dateFormatOptions.isEmpty {
                    MenuField(options: formatOptions, selection: formatSelection).frame(width: 240)
                }
                if usesCustomFormat || session.dateFormatOptions.isEmpty {
                    BoxedTextField(placeholder: "dd/MM/yyyy", text: $customFormat)
                        .frame(width: 240)
                        .onChange(of: customFormat) { session.setDateFormat(customFormat) }
                    Text("Use d for day, M for month, y for year, H for hour and m for minute, with the same separators as the file.")
                        .dmText(.detail).foregroundStyle(DM.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(width: 240, alignment: .leading)
                }
            }
            .padding(.vertical, 8)
        }
    }

    @ViewBuilder private var categories: some View {
        ForEach(session.parsed.categoryKeys, id: \.key) { item in
            row(item.key.name.isEmpty ? String(localized: "No category") : item.key.name, detail: countText(item.count)) {
                HStack(spacing: 8) {
                    // Only when the file doesn't say.
                    if item.key.income == nil {
                        Segmented(options: [(false, String(localized: "Expense")), (true, String(localized: "Income"))],
                                  selection: Binding(get: { session.income(for: item.key) }, set: { session.incomeOverrides[item.key] = $0 }))
                    }
                    MenuField(options: categoryOptions(for: item.key),
                              selection: Binding(get: { session.choice(for: item.key) }, set: { session.choices[item.key] = $0 }))
                        .frame(width: 200)
                }
            }
        }
    }

    @ViewBuilder private var accounts: some View {
        if session.linksAccounts {
            ForEach(session.parsed.accountNames, id: \.name) { item in
                row(item.name.isEmpty ? String(localized: "No account") : item.name, detail: countText(item.count)) {
                    MenuField(options: accountOptions(for: item.name),
                              selection: Binding(get: { session.accountChoice(for: item.name) },
                                                 set: { session.accountLinks[ImportedRow.normalizedAccountName(item.name)] = $0 }))
                        .frame(width: 240)
                }
            }
        } else {
            row(String(localized: "Account"), detail: countText(session.parsed.rows.count)) {
                MenuField(options: session.accountOptions.map { ($0.key, $0.name) },
                          selection: Binding(get: { session.destination.key },
                                             set: { key in session.destination = session.accountOptions.first { $0.key == key } ?? .main }))
                    .frame(width: 240)
            }
        }
    }

    private var review: some View {
        let summary = ImportSummary(session: session, converter: model.converter, mainCurrency: model.mainCurrency)
        return VStack(spacing: 0) {
            value(String(localized: "Transactions"), "\(session.rowsToImport.count)")
            if let dates = summary.dates { value(String(localized: "Dates"), dates) }
            value(String(localized: "Expenses"), MoneyText.string(summary.expenses, currencyCode: model.mainCurrency))
            value(String(localized: "Income"), MoneyText.string(summary.income, currencyCode: model.mainCurrency))
            if summary.isEstimate {
                note(String(localized: "Some amounts have no exchange rate yet, so these totals leave them out. They’re still imported."))
            }
            if summary.transfers > 0 { value(String(localized: "Transfers"), "\(summary.transfers)") }
            if summary.newCategories > 0 { value(String(localized: "New categories"), "\(summary.newCategories)") }
            if summary.newAccounts > 0 { value(String(localized: "New accounts"), "\(summary.newAccounts)") }
            if !session.linksAccounts, session.showsAccountsStep { value(String(localized: "Account"), session.destination.name) }
            if !session.duplicateRows.isEmpty {
                duplicates(session.duplicateRows, title: String(localized: "Skip duplicates"),
                           detail: String(localized: "\(session.duplicateRows.count) are already in Dime."),
                           skips: $session.skipDuplicates, isShown: $showsSkipped)
            }
            if !session.possibleDuplicateRows.isEmpty {
                duplicates(session.possibleDuplicateRows, title: String(localized: "Skip possible duplicates"),
                           detail: String(localized: "\(session.possibleDuplicateRows.count) look like entries in another account."),
                           skips: $session.skipPossibleDuplicates, isShown: $showsPossible)
            }
            if readiness == .mayDuplicate {
                note(String(localized: "This Mac hadn’t finished syncing when iCloud was turned off. If you turn it on again, entries in this file that iCloud already has may appear twice."))
            }
            ForEach(ImportSkipReason.allCases.filter { (session.parsed.skipped[$0] ?? 0) > 0 }, id: \.self) { reason in
                note(String(localized: "\(session.parsed.skipped[reason] ?? 0) left out \(NSLocalizedString(reason.description, comment: "")).",
                            comment: "rows of a file that can't be imported, and why"))
            }
            if summary.unpairedTransfers > 0 {
                note(String(localized: "\(summary.unpairedTransfers) transfers have no matching other half, so they’re added as ordinary expenses or income."))
            }
        }
    }

    /// The switch for rows taken for ones already in Dime, and a list of them, so a real one can be spotted.
    @ViewBuilder private func duplicates(_ indices: Set<Int>, title: String, detail: String, skips: Binding<Bool>, isShown: Binding<Bool>) -> some View {
        row(title, detail: detail) {
            HStack(spacing: 12) {
                Button(isShown.wrappedValue ? String(localized: "Hide") : String(localized: "Show")) { isShown.wrappedValue.toggle() }
                    .buttonStyle(SecondaryButtonStyle())
                Toggle(title, isOn: skips).labelsHidden().toggleStyle(DimeSwitchStyle()).controlSize(.small)
            }
        }
        if isShown.wrappedValue { duplicateRows(indices) }
    }

    @ViewBuilder private func duplicateRows(_ indices: Set<Int>) -> some View {
        let rows = indices.sorted().filter { session.parsed.rows.indices.contains($0) }.map { session.parsed.rows[$0] }
        let shown = rows.prefix(100)
        ForEach(shown.indices, id: \.self) { index in
            let item = shown[index]
            HStack(spacing: 12) {
                Text(item.date.formatted(date: .abbreviated, time: .omitted)).frame(width: 96, alignment: .leading)
                Text(item.note.isEmpty ? item.categoryName : item.note).lineLimit(1)
                Spacer(minLength: 8)
                Text(verbatim: MoneyText.string(item.amount, currencyCode: session.currency(of: item, mainCurrency: model.mainCurrency)))
            }
            .dmText(.detail).foregroundStyle(DM.secondary)
            .frame(minHeight: 24)
            .padding(.trailing, 4)
        }
        if rows.count > shown.count { note(String(localized: "And \(rows.count - shown.count) more.")) }
    }

    private func value(_ title: String, _ text: String) -> some View {
        row(title) { Text(text).dmText(.body, .medium).monospacedDigit() }
    }

    private func note(_ text: String) -> some View {
        Text(text).dmText(.detail).foregroundStyle(DM.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 6)
    }

    // MARK: Options

    private func columnOptions(required: Bool) -> [(Int?, String)] {
        guard let table = session.table else { return [] }
        let columns = (0 ..< table.columnCount).map { (Optional($0), table.headers[$0]) }
        return [(nil, required ? String(localized: "Choose") : String(localized: "None"))] + columns
    }

    private func column(for field: ImportField) -> Binding<Int?> {
        Binding(get: { session.mapping[field] }, set: { column in
            let dateColumn = session.mapping[.date]
            session.mapping[field] = column
            if session.mapping[.date] != dateColumn {
                usesCustomFormat = false
                customFormat = ""
                session.detectDateFormat()
            }
            session.reparse()
        })
    }

    private func sample(of field: ImportField) -> String {
        guard let table = session.table, let column = session.mapping[field] else { return "" }
        return table.column(column).first { !$0.isEmpty } ?? ""
    }

    /// The first amount and how it's read, picking one with a separator, where a wrong reading would show.
    private var amountReading: String {
        guard let table = session.table, let column = session.mapping[.amount] else { return "" }
        let values = table.column(column).filter { !$0.isEmpty }
        guard let sample = values.first(where: { $0.contains(",") || $0.contains(".") }) ?? values.first else { return "" }
        guard let amount = ImportParsing.amount(sample, decimal: ImportParsing.decimalSeparator(in: values)) else {
            return String(localized: "Dime can’t read \(sample)")
        }
        return String(localized: "\(sample) reads as \(amount.formatted(.number.precision(.fractionLength(0 ... 3))))")
    }

    private var dateReading: String {
        let sample = sample(of: .date)
        guard let date = ImportParsing.date(sample, format: session.dateFormat) else { return String(localized: "Dime can’t read \(sample)") }
        return String(localized: "Reads as \(date.formatted(.dateTime.day().month(.wide).year()))")
    }

    /// nil is a format typed by hand.
    private var formatOptions: [(String?, String)] {
        let sample = sample(of: .date)
        return session.dateFormatOptions.map { format -> (String?, String) in
            let reading = ImportParsing.date(sample, format: format)?.formatted(.dateTime.day().month(.wide).year())
            return (format, reading.map { "\(format) · \($0)" } ?? format)
        } + [(nil, String(localized: "Custom"))]
    }

    private var formatSelection: Binding<String?> {
        Binding(get: { usesCustomFormat ? nil : session.dateFormat }, set: { format in
            usesCustomFormat = format == nil
            if let format { session.setDateFormat(format) } else { customFormat = session.dateFormat }
        })
    }

    private func categoryOptions(for key: ImportCategoryKey) -> [(ImportCategoryChoice, String)] {
        let income = session.income(for: key)
        var options: [(ImportCategoryChoice, String)] = []
        if !key.name.isEmpty { options.append((.create, String(localized: "New: \(key.name)"))) }
        options.append((.uncategorised, String(localized: "No category")))
        return options + session.categories.filter { !$0.isGone && $0.income == income }
            .map { (.existing($0), "\($0.wrappedEmoji) \($0.wrappedName)") }
    }

    private func accountOptions(for name: String) -> [(ImportAccountChoice, String)] {
        (name.isEmpty ? [] : [(.create, String(localized: "New: \(name)"))]) + session.accountOptions.map { (.existing($0), $0.name) }
    }

    private func countText(_ count: Int) -> String {
        count == 1 ? String(localized: "1 transaction") : String(localized: "\(count) transactions")
    }

    // MARK: Moving on

    private func back() {
        guard let index = steps.firstIndex(of: step), index > 0 else { return }
        step = steps[index - 1]
    }

    private func next() {
        switch step {
        case .finished:
            dismiss()
        case .review:
            // Once more, just before adding. If the answer changed, it's shown first.
            guard !findDuplicates() else { return }
            isImporting = true
            // Lets the button say so before the main thread is busy.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                let count = session.run(in: data, colours: MacOnboardingCategories.palette)
                isImporting = false
                guard let count else {
                    importFailed = true
                    return
                }
                importedCount = count
                step = .finished
            }
        case .columns, .categories, .accounts:
            guard let index = steps.firstIndex(of: step), index + 1 < steps.count else { return }
            if steps[index + 1] == .review { findDuplicates() }
            step = steps[index + 1]
        }
    }
}

/// The totals on the review step, worked out as on the iPhone: transfers are neither expenses nor income.
private struct ImportSummary {
    let dates: String?
    let expenses: Double
    let income: Double
    let isEstimate: Bool
    let transfers: Int
    let unpairedTransfers: Int
    let newCategories: Int
    let newAccounts: Int

    init(session: CSVImportSession, converter: CurrencyConverter, mainCurrency: String) {
        let rows = session.rowsToImport
        let pairs = ImportedRow.transferPairs(in: rows)
        let paired = Set(pairs.flatMap { [$0.outgoing, $0.incoming] })
        let counted = rows.enumerated().filter { !paired.contains($0.offset) }.map(\.element)
        let expenseTotal = converter.total(of: counted.filter { !session.income(for: $0) }.map { $0.money(income: false, currency: session.currency(of: $0, mainCurrency: mainCurrency)) })
        let incomeTotal = converter.total(of: counted.filter { session.income(for: $0) }.map { $0.money(income: true, currency: session.currency(of: $0, mainCurrency: mainCurrency)) })
        expenses = expenseTotal.value
        income = incomeTotal.value
        isEstimate = !expenseTotal.report.isComplete || !incomeTotal.report.isComplete
        transfers = pairs.count
        unpairedTransfers = rows.indices.filter { rows[$0].isTransferLeg && !paired.contains($0) }.count
        newCategories = session.parsed.categoryKeys.filter { session.choice(for: $0.key) == .create }.count
        newAccounts = session.linksAccounts ? session.parsed.accountNames.filter { session.accountChoice(for: $0.name) == .create }.count : 0
        if let first = rows.map(\.date).min(), let last = rows.map(\.date).max() {
            dates = Calendar.current.isDate(first, inSameDayAs: last)
                ? first.formatted(date: .abbreviated, time: .omitted)
                : (first ..< last).formatted(.interval.day().month(.abbreviated).year())
        } else {
            dates = nil
        }
    }
}
