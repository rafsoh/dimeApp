//
//  ExportSheet.swift
//  DimeMac
//
//  Settings > Data > Export Data: everything, a year or a month as a CSV file. The file is the iPhone's own, with
//  amounts converted to the primary currency when more than one currency is in it.
//

import AppKit
import CoreData
import SwiftUI
import UniformTypeIdentifiers

struct ExportRow: View {
    @State private var showsSheet = false
    @State private var message = ""

    var body: some View {
        SettingsRow(title: String(localized: "Export Data"), detail: message.isEmpty ? String(localized: "Everything, a year or a month as a CSV file, to open in Numbers or Excel. It isn’t a backup: goals, debts, budgets and repeats aren’t in it.") : message) {
            Button("Export CSV…") { showsSheet = true }
                .buttonStyle(SecondaryButtonStyle())
                .accessibilityIdentifier("exportCSV")
        }
        .sheet(isPresented: $showsSheet) { ExportSheet { message = $0 } }
    }
}

struct ExportSheet: View {
    /// Says how it went, for Settings to show.
    let onExport: (String) -> Void

    @EnvironmentObject private var data: DataController
    @Environment(\.dismiss) private var dismiss

    @State private var transactions: [Transaction] = []
    @State private var converter = CurrencyConverter(mainCurrency: CurrencyConverter.currentMainCurrency())
    @State private var catalog = ExportCatalog()
    @State private var conversion: ExportCSV.Conversion?
    /// Nil for all time.
    @State private var year: Int?
    /// 1 to 12, or 0 for the whole year.
    @State private var month = 0
    @State private var problem: String?
    @State private var isLoaded = false

    private var period: ExportPeriod {
        guard let year else { return .all }
        return month == 0 ? .year(year) : .month(year: year, month: month)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Export Data").dmText(.heading).padding(.bottom, 16)
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                row("Year") {
                    MenuField(options: [(Int?.none, String(localized: "All time"))] + catalog.years.map { (Optional($0), String($0)) }, selection: $year)
                        .accessibilityIdentifier("exportYear")
                }
                row("Month") {
                    MenuField(options: months, selection: $month)
                        .disabled(year == nil)
                        .accessibilityIdentifier("exportMonth")
                }
            }
            // Always as tall as its longest text, so the buttons stay where they are.
            VStack(alignment: .leading, spacing: 4) {
                Text(summary).foregroundStyle(DM.ink)
                Text(problem ?? note).foregroundStyle(problem == nil ? DM.secondary : DM.over)
            }
            .dmText(.detail)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, minHeight: 84, alignment: .topLeading)
            .padding(.leading, 76)
            .padding(.top, 12)
            HStack(spacing: 8) {
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(SecondaryButtonStyle()).keyboardShortcut(.cancelAction)
                Button("Export CSV…", action: export)
                    .buttonStyle(PrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
                    .disabled(catalog.count(in: period) == 0)
            }
        }
        .dmSheet(width: 400)
        .onAppear(perform: load)
        .onChange(of: year) { _, year in
            // The month stays when the new year has something in it too.
            if let year, month > 0, catalog.count(year: year, month: month) > 0 { return update() }
            month = 0
            update()
        }
        .onChange(of: month) { update() }
    }

    private func row<Content: View>(_ label: LocalizedStringKey, @ViewBuilder content: () -> Content) -> some View {
        GridRow {
            Text(label).dmText(.detail).foregroundStyle(DM.secondary)
                .frame(width: 64, alignment: .trailing)
                .gridColumnAlignment(.trailing)
            content().frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// The whole year, then only the months with something in them.
    private var months: [(Int, String)] {
        var options = [(0, String(localized: "Whole year"))]
        if let year {
            let names = ExportCatalog.calendar.standaloneMonthSymbols
            options += (1 ... 12).filter { catalog.count(year: year, month: $0) > 0 }.map { ($0, names[$0 - 1]) }
        }
        return options
    }

    private var summary: String {
        guard isLoaded else { return " " }
        guard !catalog.isEmpty else { return String(localized: "No transactions to export") }
        return String(localized: "\(catalog.count(in: period)) transactions")
    }

    /// Only when there's another currency in the period: an export in the primary one alone has no extra columns.
    private var note: String {
        guard let conversion, conversion.includesPrimaryAmounts else { return " " }
        let converted = String(localized: "Includes amounts converted to \(conversion.primaryCurrency) using each transaction's date.")
        guard conversion.missingRateCount > 0 else { return converted }
        return converted + "\n" + String(localized: "No exchange rate yet for \(conversion.missingRateCount) transactions, so their Primary Amount is left blank.")
    }

    private var included: [Transaction] {
        transactions.filter { !$0.isGone && ExportCatalog.includes($0.wrappedDate, in: period) }
    }

    private func load() {
        guard !isLoaded else { return }
        do {
            transactions = try data.container.viewContext.fetch(data.fetchRequestForExport())
        } catch {
            problem = String(localized: "Couldn’t export: \(error.localizedDescription)")
            return
        }
        converter = CurrencyConverter.current()
        catalog = ExportCatalog(dates: transactions.map(\.wrappedDate))
        isLoaded = true
        update()
    }

    private func update() {
        problem = nil
        conversion = ExportCSV.conversion(for: included, converter: converter)
    }

    private var fileName: String {
        switch period {
        case .all: return "Dime \(Date().formatted(.iso8601.year().month().day()))"
        case let .year(year): return "Dime \(year)"
        case let .month(year, month): return "Dime " + String(format: "%d-%02d", year, month)
        }
    }

    private func export() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = fileName + ".csv"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        // Read again after the panel: something may have been deleted on another device while it was open.
        let rows = included
        do {
            try ExportCSV.text(for: rows, converter: converter).write(to: url, atomically: true, encoding: .utf8)
            onExport(String(localized: "Exported \(rows.count) transactions."))
            dismiss()
        } catch {
            problem = String(localized: "Couldn’t export: \(error.localizedDescription)")
        }
    }
}
