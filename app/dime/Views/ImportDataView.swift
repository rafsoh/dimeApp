//
//  ImportDataView.swift
//  dime
//
//  Created by Rafael Soh on 21/8/23.
//

import ConfettiSwiftUI
import CoreData
import SwiftUI
import UniformTypeIdentifiers

private enum ImportStep: Int, Comparable {
    case start, columns, categories, accounts, review, finished

    static func < (lhs: ImportStep, rhs: ImportStep) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

struct ImportDataView: View {
    @Environment(\.dismiss) var dismiss
    @ObservedObject var dataController = DataController.shared

    @AppStorage("currency", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) var currency: String = Locale.current.currencyCode ?? "USD"

    @State private var step = ImportStep.start
    @State private var movingForward = true

    @State private var fileName = ""
    /// What the file holds and where its rows go. The Mac's import uses the same one.
    @State private var session = CSVImportSession()
    @State private var customDateFormat = ""
    @State private var editingCustomFormat = false


    @State private var creatingAccount = false


    @State private var isImporting = false
    @State private var importedCount = 0
    @State private var importFailed = false
    @State private var showsDuplicates = false
    @State private var showsPossibleDuplicates = false
    @State private var confetti = 0

    @State private var choosingFile = false
    @State private var sharingSample = false


    @FocusState private var customFormatFocused: Bool

    private let stepAnimation = Animation.spring(response: 0.42, dampingFraction: 0.88)

    var body: some View {
        ZStack {
            stepContent
                .id(step)
                .transition(.asymmetric(
                    insertion: .move(edge: movingForward ? .trailing : .leading).combined(with: .opacity),
                    removal: .move(edge: movingForward ? .leading : .trailing).combined(with: .opacity)
                ))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .tabHeader {
            header
                .padding(.top, 20)
                .padding(.bottom, 8)
                .padding(.horizontal, .settingsPageInset)
        }
        .bottomBar {
            bottomButtons
                .padding(.top, 8)
                .padding(.bottom, 8)
                .padding(.horizontal, .settingsPageInset)
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .background(Color.PrimaryBackground)
        .modifier(TransactionSheetPresentation())
        .interactiveDismissDisabled((step != .start && step != .finished) || isImporting)
        .alert("Nothing was imported", isPresented: $importFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Dime couldn't save the transactions. Make sure this device has free storage, then try again.")
        }
        .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.commaSeparatedText, .tabSeparatedText, .plainText]) { result in
            switch result {
            case let .success(url):
                load(url)
            case .failure:
                toast("Couldn't Open File")
            }
        }
        .diagnosedSheet("importSample", isPresented: $sharingSample) {
            if let url = Bundle.main.url(forResource: "sample", withExtension: "csv") {
                ActivityViewController(activityItems: [url])
            }
        }
        .confettiCannon(counter: $confetti, num: 50, openingAngle: Angle(degrees: 0), closingAngle: Angle(degrees: 360), radius: 200)
        .sideBarSheet {
            SideBarCloseItem(isBack: step != .start && step != .finished, isShown: !isImporting) { goBack() }
        }
    }

    // MARK: - Chrome

    var header: some View {
        HStack {
            if !isImporting {
                GlassIconButton(systemName: step == .start || step == .finished ? "xmark" : "chevron.backward", accessibilityLabel: step == .start || step == .finished ? "Close" : "Back") {
                    goBack()
                }
                .hiddenInSideBar()
            }

            Spacer()

            if let index = steps.firstIndex(of: step) {
                StepLabel(current: index + 1, total: steps.count)
            }
        }
        .frame(height: 44)
    }

    @ViewBuilder var bottomButtons: some View {
        switch step {
        case .start:
            VStack(spacing: 10) {
                PrimaryImportButton(title: "Choose CSV File") {
                    choosingFile = true
                }

                ConfirmationCancelButton("Get a Sample File") {
                    sharingSample = true
                }
            }
        case .columns:
            PrimaryImportButton(title: "Continue") {
                confirmColumns()
            }
        case .categories:
            PrimaryImportButton(title: "Continue") {
                if showsAccountsStep {
                    advance(to: .accounts)
                } else {
                    session.findDuplicates(in: dataController, mainCurrency: currency)
                    advance(to: .review)
                }
            }
        case .accounts:
            PrimaryImportButton(title: "Continue") {
                session.findDuplicates(in: dataController, mainCurrency: currency)
                advance(to: .review)
            }
        case .review:
            let count = rowsToImport.count
            PrimaryImportButton(title: "Import \(count) Transactions", enabled: count > 0) {
                runImport()
            }
        case .finished:
            if !isImporting {
                PrimaryImportButton(title: "Done") {
                    dismiss()
                }
                .transition(.opacity)
            }
        }
    }

    @ViewBuilder var stepContent: some View {
        switch step {
        case .start:
            startStep
        case .columns:
            columnsStep
        case .categories:
            categoriesStep
        case .accounts:
            accountsStep
        case .review:
            reviewStep
        case .finished:
            finishedStep
        }
    }

    // MARK: - Start

    var startStep: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 24) {
                StepTitle(title: "Import Transactions", subtitle: "Bring in your history from a spreadsheet or another app. Dime reads CSV files and works out the columns for you.")

                VStack(alignment: .leading, spacing: 18) {
                    RequirementRow(systemImage: ImportField.date.systemImage, title: "Date", subtitle: "Any common format, with or without a time.")
                    RequirementRow(systemImage: ImportField.amount.systemImage, title: "Amount", subtitle: "Currency symbols, separators and negative amounts are fine.")
                    RequirementRow(systemImage: ImportField.category.systemImage, title: "Category", subtitle: "Matched to your categories, or created for you.")
                    RequirementRow(systemImage: ImportField.note.systemImage, title: "Note", subtitle: "Optional.")

                    // Accounts stay out of sight until there's one besides Main.
                    if dataController.accountCount() > 0 {
                        RequirementRow(systemImage: ImportField.account.systemImage, title: "Account", subtitle: "Optional. Matched to your accounts, or you pick one for the whole file.")
                    }
                }
            }
            .padding(.top, 16)
            .padding(.bottom, 20)
            .padding(.horizontal, .settingsPageInset)
        }
    }

    // MARK: - Columns

    var columnsStep: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 24) {
                StepTitle(title: "Match Columns", subtitle: "Dime matched the columns in \(fileName). Tap a column to change it.")

                VStack(spacing: 0) {
                    ForEach(ImportField.allCases, id: \.self) { field in
                        columnRow(field)

                        if field != ImportField.allCases.last {
                            Divider()
                        }
                    }
                }
                .settingsSectionRows()

                if mapping[.date] != nil {
                    dateFormatSection
                }
            }
            .padding(.top, 16)
            .padding(.bottom, 20)
            .padding(.horizontal, .settingsPageInset)
        }
        .scrollDismissesKeyboardInteractively()
    }

    func columnRow(_ field: ImportField) -> some View {
        let selection = Binding<Int?>(
            get: { mapping[field] },
            set: { newValue in
                mapping[field] = newValue
                columnsChanged(dateColumnChanged: field == .date)
            }
        )

        return HStack(spacing: 12) {
            FieldIcon(systemImage: field.systemImage)

            VStack(alignment: .leading, spacing: 2) {
                Text(LocalizedStringKey(field.title))
                    .font(.app(.body, weight: .medium))
                    .foregroundColor(Color.PrimaryText)

                if let column = selection.wrappedValue, let sample = sampleValue(in: column) {
                    Text(sample)
                        .font(.app(.footnote))
                        .foregroundColor(Color.SubtitleText)
                        .lineLimit(1)
                } else {
                    Text(field.isRequired ? "Required" : "Optional")
                        .font(.app(.footnote))
                        .foregroundColor(field.isRequired ? Color.AlertRed : Color.SubtitleText)
                }
            }

            Spacer(minLength: 8)

            Menu {
                Picker(selection: selection) {
                    if !field.isRequired {
                        Text("None").tag(Int?.none)
                    }

                    if let table {
                        ForEach(0 ..< table.columnCount, id: \.self) { column in
                            Text(columnMenuTitle(column)).tag(Int?.some(column))
                        }
                    }
                } label: {
                    EmptyView()
                }
            } label: {
                MenuChip(title: selection.wrappedValue.map { table?.headers[$0] ?? "" } ?? (field.isRequired ? NSLocalizedString("Choose", comment: "pick a column") : NSLocalizedString("None", comment: "no column picked")), dimmed: selection.wrappedValue == nil)
            }
        }
        .importRowHeight()
    }

    var dateFormatSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Date Format")
                            .font(.app(.body, weight: .medium))
                            .foregroundColor(Color.PrimaryText)

                        if let sample = dateSample {
                            if let reading = ImportParsing.date(sample, format: dateFormat) {
                                Text("Reads as \(reading.formatted(.dateTime.day().month(.abbreviated).year()))")
                                    .font(.app(.footnote))
                                    .foregroundColor(Color.SubtitleText)
                                    .lineLimit(1)
                            } else {
                                Text("Dime can't read \(sample)")
                                    .font(.app(.footnote))
                                    .foregroundColor(Color.AlertRed)
                                    .lineLimit(1)
                            }
                        }
                    }

                    Spacer(minLength: 8)

                    Menu {
                        ForEach(dateFormatOptions, id: \.self) { format in
                            Button {
                                editingCustomFormat = false
                                setDateFormat(format)
                            } label: {
                                if format == dateFormat && !editingCustomFormat {
                                    Label(dateFormatMenuTitle(format), systemImage: "checkmark")
                                } else {
                                    Text(dateFormatMenuTitle(format))
                                }
                            }
                        }

                        Button {
                            customDateFormat = dateFormat
                            editingCustomFormat = true
                            customFormatFocused = true
                        } label: {
                            Label("Custom Format", systemImage: "pencil")
                        }
                    } label: {
                        MenuChip(title: editingCustomFormat ? NSLocalizedString("Custom", comment: "a custom date format") : dateFormat, dimmed: false)
                    }
                }
                .importRowHeight()

                if editingCustomFormat || dateFormatOptions.isEmpty {
                    Divider()

                    TextField("e.g. dd/MM/yyyy HH:mm", text: $customDateFormat)
                        .font(.app(.body, weight: .medium))
                        .foregroundColor(Color.PrimaryText)
                        .disableAutocorrection(true)
                        .textInputAutocapitalization(.never)
                        .focused($customFormatFocused)
                        .importRowHeight()
                        .onChange(of: customDateFormat) { newValue in
                            setDateFormat(newValue.trimmingCharacters(in: .whitespaces))
                        }
                }
            }
            .settingsSectionRows()

            if editingCustomFormat || dateFormatOptions.isEmpty {
                Text("Use d for day, M for month, y for year, H for hour and m for minute, with the same separators as the file.")
                    .font(.app(.footnote))
                    .foregroundColor(Color.SubtitleText)
                    .padding(.horizontal, .settingsRowInset)
            }
        }
    }

    // MARK: - Categories

    var categoriesStep: some View {
        let keys = parsed.categoryKeys

        return ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 24) {
                StepTitle(title: "Link Categories", subtitle: "Each category in your file is linked to one in Dime. Anything new is created for you, and you can edit it later.")

                VStack(spacing: 0) {
                    ForEach(keys.indices, id: \.self) { index in
                        categoryRow(keys[index].key, count: keys[index].count)

                        if index < keys.count - 1 {
                            Divider()
                        }
                    }
                }
                .settingsSectionRows()
            }
            .padding(.top, 16)
            .padding(.bottom, 20)
            .padding(.horizontal, .settingsPageInset)
        }
    }

    func categoryRow(_ key: ImportCategoryKey, count: Int) -> some View {
        let income = income(for: key)
        let current = choice(for: key)

        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(key.name.isEmpty ? Uncategorised.name : key.name)
                    .font(.app(.body, weight: .medium))
                    .foregroundColor(Color.PrimaryText)
                    .lineLimit(1)

                HStack(spacing: 4) {
                    Text(count == 1 ? "1 transaction" : "\(count) transactions")

                    Text("·")

                    if key.income == nil {
                        Menu {
                            Picker(selection: Binding(get: { income }, set: { incomeOverrides[key] = $0 })) {
                                Text("Expense").tag(false)
                                Text("Income").tag(true)
                            } label: {
                                EmptyView()
                            }
                        } label: {
                            HStack(spacing: 3) {
                                Text(income ? "Income" : "Expense")
                                Image(systemName: "chevron.up.chevron.down")
                                    .font(.app(.caption2, weight: .semibold))
                            }
                            .foregroundColor(Color.PrimaryText)
                        }
                    } else {
                        Text(income ? "Income" : "Expense")
                    }
                }
                .font(.app(.footnote))
                .foregroundColor(Color.SubtitleText)
                .lineLimit(1)
            }

            Spacer(minLength: 8)

            Menu {
                if !key.name.isEmpty {
                    Button {
                        choices[key] = .create
                    } label: {
                        if current == .create {
                            Label("New Category", systemImage: "checkmark")
                        } else {
                            Label("New Category", systemImage: "plus")
                        }
                    }
                }

                Button {
                    choices[key] = .uncategorised
                } label: {
                    if current == .uncategorised {
                        Label("No Category", systemImage: "checkmark")
                    } else {
                        Label("No Category", systemImage: Uncategorised.symbol(income: income))
                    }
                }

                Section(income ? "Income Categories" : "Expense Categories") {
                    ForEach(categories.filter { $0.income == income }, id: \.self) { category in
                        Button {
                            choices[key] = .existing(category)
                        } label: {
                            if current == .existing(category) {
                                Label(category.fullName, systemImage: "checkmark")
                            } else {
                                Text(category.fullName)
                            }
                        }
                    }
                }
            } label: {
                CategoryChip(choice: current, name: key.name, income: income)
            }
        }
        .importRowHeight()
    }

    // MARK: - Accounts

    var accountsStep: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 24) {
                if linksAccounts {
                    StepTitle(title: "Link Accounts", subtitle: "Each account in your file is linked to one in Dime. Anything new is created for you, and you can edit it later.")

                    let names = parsed.accountNames

                    VStack(spacing: 0) {
                        ForEach(names.indices, id: \.self) { index in
                            accountRow(names[index].name, count: names[index].count)

                            if index < names.count - 1 {
                                Divider()
                            }
                        }
                    }
                    .settingsSectionRows()
                } else {
                    StepTitle(title: "Choose Account", subtitle: "Your file doesn't say which account these transactions are in. Pick the one they go into.")

                    VStack(spacing: 0) {
                        ForEach(accountOptions) { choice in
                            destinationRow(choice)

                            Divider()
                        }

                        newAccountRow
                    }
                    .settingsSectionRows()
                }
            }
            .padding(.top, 16)
            .padding(.bottom, 20)
            .padding(.horizontal, .settingsPageInset)
        }
        .diagnosedSheet("importCreateAccount", isPresented: $creatingAccount) {
            AccountEditorSheet(target: .new) { created in
                accounts = dataController.accounts()
                destination = created
            }
            .environmentObject(dataController)
        }
    }

    /// One account name from the file, and the account in Dime it goes into.
    func accountRow(_ name: String, count: Int) -> some View {
        let current = accountChoice(for: name)
        let key = ImportedRow.normalizedAccountName(name)

        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Group {
                    if name.isEmpty {
                        Text("No Account")
                    } else {
                        Text(verbatim: name)
                    }
                }
                .font(.app(.body, weight: .medium))
                .foregroundColor(Color.PrimaryText)
                .lineLimit(1)

                Text(count == 1 ? "1 transaction" : "\(count) transactions")
                    .font(.app(.footnote))
                    .foregroundColor(Color.SubtitleText)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            Menu {
                // A row without an account name can't name a new account.
                if !name.isEmpty {
                    Button {
                        accountLinks[key] = .create
                    } label: {
                        Label("New Account", systemImage: current == .create ? "checkmark" : "plus")
                    }
                }

                Section("Accounts") {
                    ForEach(accountOptions) { choice in
                        Button {
                            accountLinks[key] = .existing(choice)
                        } label: {
                            Label(choice.name, systemImage: current == .existing(choice) ? "checkmark" : AccountIcons.displayable(choice.symbol))
                        }
                    }
                }
            } label: {
                AccountChip(choice: current, name: name)
            }
        }
        .importRowHeight()
    }

    /// An account every row can go into, for a file that doesn't name accounts.
    func destinationRow(_ choice: AccountChoice) -> some View {
        let isSelected = choice == destination

        return Button {
            UISelectionFeedbackGenerator().selectionChanged()
            destination = choice
        } label: {
            HStack(spacing: 12) {
                AccountIconView(symbol: choice.symbol)
                    .font(.app(.body, weight: .medium))
                    .foregroundColor(Color.SubtitleText)
                    .frame(width: 26)

                Text(choice.name)
                    .font(.app(.body, weight: .medium))
                    .foregroundColor(Color.PrimaryText)
                    .lineLimit(1)

                Spacer(minLength: 8)

                Image(systemName: "checkmark")
                    .font(.app(.body, weight: .bold))
                    .foregroundColor(Color.PrimaryText)
                    .opacity(isSelected ? 1 : 0)
            }
            .importRowHeight()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    var newAccountRow: some View {
        Button {
            creatingAccount = true
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "plus")
                    .font(.app(.body, weight: .semibold))
                    .foregroundColor(Color.SubtitleText)
                    .frame(width: 26)

                Text("New Account")
                    .font(.app(.body, weight: .medium))
                    .foregroundColor(Color.PrimaryText)

                Spacer(minLength: 8)
            }
            .importRowHeight()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Review

    var reviewStep: some View {
        let rows = rowsToImport
        let converter = CurrencyConverter.current()
        // Transfers move money between accounts, so they're neither expenses nor income here either.
        let transfers = ImportedRow.transferPairs(in: rows)
        let transferRows = Set(transfers.flatMap { [$0.outgoing, $0.incoming] })
        // A leg without its other half, or a transfer that doesn't say which way it went, is imported as it reads.
        let unpairedTransfers = rows.indices.filter { rows[$0].isTransferLeg && !transferRows.contains($0) }.count
        let counted = rows.enumerated().filter { !transferRows.contains($0.offset) }.map(\.element)
        let expenseTotal = converter.total(of: counted.filter { !income(for: $0) }.map { $0.money(income: false, currency: session.currency(of: $0, mainCurrency: currency)) })
        let incomeTotal = converter.total(of: counted.filter { income(for: $0) }.map { $0.money(income: true, currency: session.currency(of: $0, mainCurrency: currency)) })
        let expenses = expenseTotal.value
        let incomes = incomeTotal.value
        let newCategories = parsed.categoryKeys.filter { choice(for: $0.key) == .create }.count
        let newAccounts = linksAccounts ? parsed.accountNames.filter { accountChoice(for: $0.name) == .create }.count : 0

        return ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 24) {
                StepTitle(title: "Review Import", subtitle: "Here's what will be added to Dime.")

                // Rows still on their way from iCloud aren't here to be found as duplicates. Said rather than blocking,
                // so an import still works offline. The same check a restore makes (see RestoreReadiness).
                if dataController.syncStatus.restoreReadiness(isGateOpen: dataController.isDataCurrentWithICloud).answer == .waiting {
                    Text("iCloud hasn't finished syncing yet, so entries that are still on their way may appear twice.")
                        .font(.app(.footnote))
                        .foregroundColor(Color.SubtitleText)
                        .padding(.horizontal, .settingsRowInset)
                }

                VStack(spacing: 0) {
                    SummaryRow(title: "Transactions", value: "\(rows.count)", color: Color.PrimaryText)

                    if let first = rows.map(\.date).min(), let last = rows.map(\.date).max() {
                        Divider()
                        SummaryRow(title: "Dates", value: dateRange(first, last), color: Color.PrimaryText)
                    }

                    Divider()
                    SummaryRow(title: "Expenses", value: expenseTotal.report.marking(formatted(expenses, income: nil)), color: Color.PrimaryText)
                    Divider()
                    SummaryRow(title: "Income", value: incomeTotal.report.marking(formatted(incomes, income: nil)), color: Color.IncomeGreen)
                    Divider()
                    SummaryRow(title: "New Categories", value: "\(newCategories)", color: Color.PrimaryText)

                    if !transfers.isEmpty {
                        Divider()
                        SummaryRow(title: "Transfers", value: "\(transfers.count)", color: Color.PrimaryText)
                    }

                    if linksAccounts {
                        Divider()
                        SummaryRow(title: "New Accounts", value: "\(newAccounts)", color: Color.PrimaryText)
                    } else if showsAccountsStep {
                        Divider()
                        SummaryRow(title: "Account", value: destination.name, color: Color.PrimaryText)
                    }

                    if !duplicateRows.isEmpty {
                        Divider()

                        Toggle(isOn: $session.skipDuplicates.animation()) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Skip Duplicates")
                                    .font(.app(.body, weight: .medium))
                                    .foregroundColor(Color.PrimaryText)

                                Text("\(duplicateRows.count) transactions are already in Dime")
                                    .font(.app(.footnote))
                                    .foregroundColor(Color.SubtitleText)
                            }
                        }
                        .tint(.green)
                        .importRowHeight()

                        matchedRows(duplicateRows, isShown: $showsDuplicates)
                    }

                    if !session.possibleDuplicateRows.isEmpty {
                        Divider()

                        Toggle(isOn: $session.skipPossibleDuplicates.animation()) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Skip Possible Duplicates")
                                    .font(.app(.body, weight: .medium))
                                    .foregroundColor(Color.PrimaryText)

                                Text("Found in other accounts: \(session.possibleDuplicateRows.count)")
                                    .font(.app(.footnote))
                                    .foregroundColor(Color.SubtitleText)
                            }
                        }
                        .tint(.green)
                        .importRowHeight()

                        matchedRows(session.possibleDuplicateRows, isShown: $showsPossibleDuplicates)
                    }
                }
                .settingsSectionRows()

                if parsed.skippedCount > 0 || unpairedTransfers > 0 {
                    VStack(alignment: .leading, spacing: 4) {
                        if unpairedTransfers > 0 {
                            Text("\(unpairedTransfers) transfers have no matching other leg and will be imported as expenses or income.")
                        }

                        ForEach(ImportSkipReason.allCases.filter { (parsed.skipped[$0] ?? 0) > 0 }, id: \.self) { reason in
                            let count = parsed.skipped[reason] ?? 0
                            Text("\(count) rows \(NSLocalizedString(reason.description, comment: "")) will be skipped.")
                        }
                    }
                    .font(.app(.footnote))
                    .foregroundColor(Color.SubtitleText)
                    .padding(.horizontal, .settingsRowInset)
                    .padding(.top, -16)
                }
            }
            .padding(.top, 16)
            .padding(.bottom, 20)
            .padding(.horizontal, .settingsPageInset)
        }
    }

    /// The rows a switch above skips, so a real purchase among them can be spotted before importing.
    @ViewBuilder private func matchedRows(_ indices: Set<Int>, isShown: Binding<Bool>) -> some View {
        let rows = indices.sorted().filter { parsed.rows.indices.contains($0) }.map { parsed.rows[$0] }
        let shown = rows.prefix(100)

        Divider()

        Button {
            withAnimation(.easeInOut(duration: 0.2)) { isShown.wrappedValue.toggle() }
        } label: {
            HStack {
                Text("View Transactions")
                    .font(.app(.body, weight: .medium))
                    .foregroundColor(Color.PrimaryText)

                Spacer(minLength: 8)

                Image(systemName: "chevron.down")
                    .font(.app(.footnote, weight: .semibold))
                    .foregroundColor(Color.SubtitleText)
                    .rotationEffect(.degrees(isShown.wrappedValue ? 180 : 0))
                    .accessibilityHidden(true)
            }
            .importRowHeight()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(isShown.wrappedValue ? Text("Shown") : Text("Hidden"))

        if isShown.wrappedValue {
            VStack(spacing: 8) {
                ForEach(shown.indices, id: \.self) { index in
                    let row = shown[index]
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: row.note.isEmpty ? row.categoryName : row.note)
                                .foregroundColor(Color.PrimaryText)
                                .lineLimit(1)

                            Text(row.date.formatted(date: .abbreviated, time: .omitted))
                                .foregroundColor(Color.SubtitleText)
                        }

                        Spacer(minLength: 8)

                        Text(verbatim: MoneyFormatter.string(row.amount, currencyCode: session.currency(of: row, mainCurrency: currency)))
                            .foregroundColor(Color.PrimaryText)
                            .monospacedDigit()
                    }
                    .accessibilityElement(children: .combine)
                }

                if rows.count > shown.count {
                    Text(verbatim: "+\(rows.count - shown.count)")
                        .foregroundColor(Color.SubtitleText)
                }
            }
            .font(.app(.footnote))
            .padding(.bottom, 12)
        }
    }

    // MARK: - Finished

    var finishedStep: some View {
        VStack(spacing: 16) {
            if isImporting {
                ProgressView()
                    .controlSize(.large)

                Text("Importing")
                    .font(.app(.title2, weight: .semibold))
                    .foregroundColor(Color.SubtitleText)
            } else {
                Image(systemName: "checkmark")
                    .font(.app(size: 30, weight: .semibold))
                    .foregroundColor(Color.IncomeGreen)
                    .frame(width: 72, height: 72)
                    .glassBackground(in: Circle(), tint: Color.IncomeGreen.opacity(0.25), interactive: false, fallback: Color.IncomeGreen.opacity(0.23))

                VStack(spacing: 6) {
                    Text("Import Complete")
                        .font(.app(.title2, weight: .semibold))
                        .foregroundColor(Color.PrimaryText)

                    Text("\(importedCount) transactions were added to Dime.")
                        .font(.app(.body))
                        .foregroundColor(Color.SubtitleText)
                        .multilineTextAlignment(.center)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, .settingsPageInset)
        .accessibilityElement(children: .combine)
    }

    // MARK: - Navigation

    private func advance(to next: ImportStep) {
        hideKeyboard()
        movingForward = true
        withAnimation(stepAnimation) {
            step = next
        }
    }

    func goBack() {
        hideKeyboard()
        switch step {
        case .start, .finished:
            dismiss()
        case .columns:
            movingForward = false
            withAnimation(stepAnimation) {
                step = .start
            }
        case .categories:
            movingForward = false
            withAnimation(stepAnimation) {
                step = .columns
            }
        case .accounts:
            movingForward = false
            withAnimation(stepAnimation) {
                step = .categories
            }
        case .review:
            movingForward = false
            withAnimation(stepAnimation) {
                step = showsAccountsStep ? .accounts : .categories
            }
        }
    }

    func toast(_ title: String) {
        Toasts.shared.showProblem(title, systemImage: "exclamationmark.triangle.fill")
        UINotificationFeedbackGenerator().notificationOccurred(.error)
    }

    // MARK: - Loading

    func load(_ url: URL) {
        let accessing = url.startAccessingSecurityScopedResource()
        defer {
            if accessing {
                url.stopAccessingSecurityScopedResource()
            }
        }

        guard let data = try? Data(contentsOf: url) else {
            toast("Couldn't Open File")
            return
        }

        guard let text = CSVTable.text(from: data) else {
            toast("Couldn't Read File")
            return
        }

        guard let table = CSVTable.parse(text) else {
            toast("No Transactions Found")
            return
        }

        fileName = url.lastPathComponent
        editingCustomFormat = false
        session.load(table, from: dataController)

        advance(to: .columns)
    }

    func columnsChanged(dateColumnChanged: Bool) {
        if dateColumnChanged {
            editingCustomFormat = false
            detectDateFormat()
        }
        reparse()
    }

    func confirmColumns() {
        if let missing = ImportField.allCases.first(where: { $0.isRequired && mapping[$0] == nil }) {
            toast(String(format: NSLocalizedString("Choose a %@ Column", comment: "a column must be picked for a field"), NSLocalizedString(missing.title, comment: "")))
        } else if parsed.rows.isEmpty {
            toast(dateFormat.isEmpty || parsed.skipped[.date] != nil ? "Check the Date Format" : "No Readable Rows")
        } else {
            advance(to: .categories)
        }
    }

    // MARK: - The session

    private var mapping: ColumnMapping {
        get { session.mapping }
        nonmutating set { session.mapping = newValue }
    }

    private var dateFormat: String {
        get { session.dateFormat }
        nonmutating set { session.dateFormat = newValue }
    }

    private var parsed: ImportParseResult {
        get { session.parsed }
        nonmutating set { session.parsed = newValue }
    }

    private var categories: [Category] {
        get { session.categories }
        nonmutating set { session.categories = newValue }
    }

    private var choices: [ImportCategoryKey: ImportCategoryChoice] {
        get { session.choices }
        nonmutating set { session.choices = newValue }
    }

    private var incomeOverrides: [ImportCategoryKey: Bool] {
        get { session.incomeOverrides }
        nonmutating set { session.incomeOverrides = newValue }
    }

    private var accounts: [Account] {
        get { session.accounts }
        nonmutating set { session.accounts = newValue }
    }

    private var accountLinks: [String: ImportAccountChoice] {
        get { session.accountLinks }
        nonmutating set { session.accountLinks = newValue }
    }

    private var destination: AccountChoice {
        get { session.destination }
        nonmutating set { session.destination = newValue }
    }

    private var table: CSVTable? { session.table }
    private var dateFormatOptions: [String] { session.dateFormatOptions }
    private var duplicateRows: Set<Int> { session.duplicateRows }

    private var linksAccounts: Bool { session.linksAccounts }
    private var showsAccountsStep: Bool { session.showsAccountsStep }
    private var accountOptions: [AccountChoice] { session.accountOptions }
    private var rowsToImport: [ImportedRow] { session.rowsToImport }

    private func detectDateFormat() { session.detectDateFormat() }
    private func setDateFormat(_ format: String) { session.setDateFormat(format) }
    private func reparse() { session.reparse() }
    private func income(for key: ImportCategoryKey) -> Bool { session.income(for: key) }
    private func income(for row: ImportedRow) -> Bool { session.income(for: row) }
    private func choice(for key: ImportCategoryKey) -> ImportCategoryChoice { session.choice(for: key) }
    private func accountChoice(for name: String) -> ImportAccountChoice { session.accountChoice(for: name) }

    private var steps: [ImportStep] {
        [.columns, .categories] + (showsAccountsStep ? [.accounts] : []) + [.review]
    }

    // MARK: - Import

    func runImport() {
        // Entries can sync in while this is being looked over. If the answer changed, it's shown before anything is added.
        guard !session.findDuplicates(in: dataController, mainCurrency: currency), !rowsToImport.isEmpty else { return }

        isImporting = true
        advance(to: .finished)

        // Lets the progress view appear before the main thread is busy.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            guard let count = session.run(in: dataController, colours: Color.colorArray) else {
                isImporting = false
                importFailed = true
                advance(to: .review)
                return
            }
            importedCount = count
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            withAnimation(stepAnimation) {
                isImporting = false
            }
            confetti += 1
        }
    }

    // MARK: - Formatting

    func sampleValue(in column: Int) -> String? {
        table?.column(column).first { !$0.isEmpty }
    }

    var dateSample: String? {
        mapping[.date].flatMap { sampleValue(in: $0) }
    }

    func columnMenuTitle(_ column: Int) -> String {
        guard let table else { return "" }
        let header = table.headers[column]
        guard !table.hasHeaderRow, let sample = sampleValue(in: column) else { return header }
        return "\(header) · \(sample)"
    }

    /// Shows how a format reads the sample date, so formats like dd/MM and MM/dd can be told apart.
    func dateFormatMenuTitle(_ format: String) -> String {
        guard let sample = dateSample, let date = ImportParsing.date(sample, format: format) else { return format }
        return "\(date.formatted(.dateTime.day().month(.wide).year())) (\(format))"
    }

    func dateRange(_ first: Date, _ last: Date) -> String {
        if Calendar.current.isDate(first, inSameDayAs: last) {
            return first.formatted(date: .abbreviated, time: .omitted)
        }
        return (first ..< last).formatted(.interval.day().month(.abbreviated).year())
    }

    func formatted(_ amount: Double, income: Bool?) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = currency
        let text = formatter.string(from: NSNumber(value: amount)) ?? "\(amount)"
        switch income {
        case true?:
            return "+" + text
        case false?:
            return "-" + text
        case nil:
            return text
        }
    }
}

// MARK: - Components

private struct PrimaryImportButton: View {
    let title: LocalizedStringKey
    var enabled = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.app(.headline))
                .foregroundColor(.black)
                .frame(maxWidth: .infinity)
                .frame(height: 50)
                .contentShape(Capsule())
        }
        .whiteGlassButtonStyle()
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.5)
    }
}

private struct StepTitle: View {
    let title: LocalizedStringKey
    let subtitle: LocalizedStringKey

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.app(.title, weight: .semibold))
                .foregroundColor(Color.PrimaryText)
                .accessibilityAddTraits(.isHeader)

            Text(subtitle)
                .font(.app(.body))
                .foregroundColor(Color.SubtitleText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct StepLabel: View {
    let current: Int
    let total: Int

    var body: some View {
        Text("Step \(current)/\(total)")
            .font(.app(.subheadline, weight: .semibold))
            .foregroundColor(Color.PrimaryText)
            .monospacedDigit()
            .padding(.horizontal, 16)
            .frame(height: 44)
            .glassBackground(in: Capsule(), tint: .glassTint, interactive: false)
            .accessibilityLabel(Text("Step \(current) of \(total)"))
    }
}

private struct FieldIcon: View {
    let systemImage: String

    var body: some View {
        Image(systemName: systemImage)
            .font(.app(.body, weight: .medium))
            .foregroundColor(Color.PrimaryText)
            .frame(width: 30, height: 30)
            .glassBackground(in: RoundedRectangle(cornerRadius: 8, style: .continuous), tint: .glassTint, interactive: false)
            .accessibilityHidden(true)
    }
}

private struct RequirementRow: View {
    let systemImage: String
    let title: LocalizedStringKey
    let subtitle: LocalizedStringKey

    var body: some View {
        HStack(alignment: .top, spacing: 15) {
            Image(systemName: systemImage)
                .font(.system(size: 20, weight: .medium))
                .foregroundColor(Color.PrimaryText)
                .frame(width: 44, height: 44)
                .glassBackground(in: RoundedRectangle(cornerRadius: 13, style: .continuous), interactive: false)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.app(.body, weight: .semibold))
                    .foregroundColor(Color.PrimaryText)

                Text(subtitle)
                    .font(.app(.subheadline))
                    .foregroundColor(Color.SubtitleText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 2)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct MenuChip: View {
    let title: String
    let dimmed: Bool

    var body: some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.app(.subheadline, weight: .semibold))
                .foregroundColor(dimmed ? Color.SubtitleText : Color.PrimaryText)
                .lineLimit(1)

            Image(systemName: "chevron.up.chevron.down")
                .font(.app(.caption, weight: .semibold))
                .foregroundColor(Color.SubtitleText)
        }
        .padding(.horizontal, 12)
        .frame(height: 36)
        .glassBackground(in: Capsule(), tint: .glassTint)
        .contentShape(Capsule())
        .frame(maxWidth: 170, alignment: .trailing)
    }
}

private struct CategoryChip: View {
    let choice: ImportCategoryChoice
    let name: String
    let income: Bool

    var body: some View {
        HStack(spacing: 6) {
            switch choice {
            case let .existing(category):
                let colour = Color(hex: category.wrappedColour)
                Text(category.wrappedEmoji)
                    .font(.app(.footnote))

                Text(category.wrappedName)
                    .font(.app(.subheadline, weight: .semibold))
                    .foregroundColor(colour)
                    .lineLimit(1)
            case .create:
                Text(ImportCategoryDefaults.emoji(for: name, income: income))
                    .font(.app(.footnote))

                Text("New")
                    .font(.app(.subheadline, weight: .semibold))
                    .foregroundColor(Color.PrimaryText)
            case .uncategorised:
                Image(systemName: Uncategorised.symbol(income: income))
                    .font(.app(.footnote, weight: .bold))
                    .foregroundColor(Color(hex: Uncategorised.colour))

                Text("None")
                    .font(.app(.subheadline, weight: .semibold))
                    .foregroundColor(Color.PrimaryText)
            }

            Image(systemName: "chevron.up.chevron.down")
                .font(.app(.caption, weight: .semibold))
                .foregroundColor(Color.SubtitleText)
        }
        .padding(.horizontal, 12)
        .frame(height: 36)
        .background {
            if case let .existing(category) = choice {
                Capsule().fill(Color(hex: category.wrappedColour).opacity(0.18))
            }
        }
        .glassBackground(in: Capsule(), tint: .glassTint)
        .contentShape(Capsule())
        .frame(maxWidth: 170, alignment: .trailing)
    }
}

private struct AccountChip: View {
    let choice: ImportAccountChoice
    let name: String

    var body: some View {
        HStack(spacing: 6) {
            switch choice {
            case let .existing(account):
                AccountIconView(symbol: account.symbol)
                    .font(.app(.footnote, weight: .semibold))
                    .foregroundColor(Color.SubtitleText)

                Text(account.name)
                    .font(.app(.subheadline, weight: .semibold))
                    .foregroundColor(Color.PrimaryText)
                    .lineLimit(1)
            case .create:
                AccountIconView(symbol: AccountIcons.guess(for: name))
                    .font(.app(.footnote, weight: .semibold))
                    .foregroundColor(Color.SubtitleText)

                Text("New")
                    .font(.app(.subheadline, weight: .semibold))
                    .foregroundColor(Color.PrimaryText)
            }

            Image(systemName: "chevron.up.chevron.down")
                .font(.app(.caption, weight: .semibold))
                .foregroundColor(Color.SubtitleText)
        }
        .padding(.horizontal, 12)
        .frame(height: 36)
        .glassBackground(in: Capsule(), tint: .glassTint)
        .contentShape(Capsule())
        .frame(maxWidth: 170, alignment: .trailing)
    }
}

private struct SummaryRow: View {
    let title: LocalizedStringKey
    let value: String
    let color: Color

    var body: some View {
        HStack {
            Text(title)
                .font(.app(.body, weight: .medium))
                .foregroundColor(Color.PrimaryText)

            Spacer(minLength: 8)

            Text(value)
                .font(.app(.body, weight: .semibold))
                .foregroundColor(color)
                .monospacedDigit()
                .lineLimit(1)
        }
        .importRowHeight()
        .accessibilityElement(children: .combine)
    }
}

private extension View {
    /// Settings' row height, with room for rows whose subtitle makes them taller at large text sizes.
    func importRowHeight() -> some View {
        padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: .settingsRowHeight)
    }
}

struct ActivityViewController: UIViewControllerRepresentable {
    var activityItems: [Any]
    var applicationActivities: [UIActivity]?

    func makeUIViewController(context _: UIViewControllerRepresentableContext<ActivityViewController>) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: activityItems, applicationActivities: applicationActivities)
        return controller
    }

    func updateUIViewController(_: UIActivityViewController, context _: UIViewControllerRepresentableContext<ActivityViewController>) {}
}
