//
//  ExportCSV.swift
//  dime
//
//  Transactions as CSV, on iPhone, iPad and Mac: which period to export, and the file itself.
//

import CoreData
import Foundation

/// The span of history an export covers.
enum ExportPeriod: Hashable {
    case all
    case year(Int)
    case month(year: Int, month: Int)

    var year: Int? {
        switch self {
        case .all:
            return nil
        case let .year(year), let .month(year, _):
            return year
        }
    }

    func contains(year: Int, month: Int) -> Bool {
        switch self {
        case .all:
            return true
        case let .year(selected):
            return selected == year
        case let .month(selectedYear, selectedMonth):
            return selectedYear == year && selectedMonth == month
        }
    }
}

/// How many transactions fall in each month, grouped on the Gregorian calendar so every year has 12 months.
struct ExportCatalog {
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = .current
        calendar.timeZone = .current
        return calendar
    }()

    private var counts: [Int: [Int: Int]] = [:]

    init(dates: [Date] = []) {
        for date in dates {
            let parts = Self.calendar.dateComponents([.year, .month], from: date)
            guard let year = parts.year, let month = parts.month else { continue }
            counts[year, default: [:]][month, default: 0] += 1
        }
    }

    var isEmpty: Bool {
        counts.isEmpty
    }

    /// Newest first.
    var years: [Int] {
        counts.keys.sorted(by: >)
    }

    func count(year: Int, month: Int) -> Int {
        counts[year]?[month] ?? 0
    }

    func count(in period: ExportPeriod) -> Int {
        switch period {
        case .all:
            return counts.values.reduce(0) { $0 + $1.values.reduce(0, +) }
        case let .year(year):
            return counts[year]?.values.reduce(0, +) ?? 0
        case let .month(year, month):
            return count(year: year, month: month)
        }
    }

    /// The first day of the earliest and latest months in `period` that have transactions.
    func span(in period: ExportPeriod) -> (first: Date, last: Date)? {
        let months = counts.flatMap { year, months in
            months.keys.filter { period.contains(year: year, month: $0) }.map { year * 12 + $0 - 1 }
        }
        guard let first = months.min(), let last = months.max() else { return nil }
        let date = { (index: Int) in
            Self.calendar.date(from: DateComponents(year: index / 12, month: index % 12 + 1, day: 1)) ?? .now
        }
        return (date(first), date(last))
    }

    static func includes(_ date: Date, in period: ExportPeriod) -> Bool {
        let parts = calendar.dateComponents([.year, .month], from: date)
        guard let year = parts.year, let month = parts.month else { return false }
        return period.contains(year: year, month: month)
    }
}

/// CSV the importer already knows how to read. Dates use a fixed numeric
/// format (`yyyy-MM-dd HH:mm:ss Z`) so a later import can recover the same instant.
enum ExportCSV {
    static let dateFormat = "yyyy-MM-dd HH:mm:ss Z"

    /// `name` as a file's. Some languages write dates with slashes ("21/09"), which would read as folders.
    static func fileName(_ name: String) -> String {
        String(name.map { $0 == "/" || $0 == ":" ? "-" : $0 }) + ".csv"
    }

    /// What an export adds beyond its rows, for the export sheet to say.
    struct Conversion: Equatable {
        /// The currency of the Primary Amount column.
        let primaryCurrency: String
        /// Whether a row is in another currency, which adds the Primary Amount and Primary Currency columns.
        var includesPrimaryAmounts = false
        /// Rows in another currency without a cached rate, whose Primary Amount is left blank.
        var missingRateCount = 0
    }

    static func conversion(for transactions: [Transaction], converter: CurrencyConverter) -> Conversion {
        var conversion = Conversion(primaryCurrency: converter.mainCurrency)
        for transaction in transactions where !converter.isMainCurrency(transaction.currencyCode) {
            conversion.includesPrimaryAmounts = true
            if primaryAmount(of: transaction, converter: converter) == nil {
                conversion.missingRateCount += 1
            }
        }
        return conversion
    }

    static func text(for transactions: [Transaction], mainCurrency: String = CurrencyConverter.currentMainCurrency()) -> String {
        text(for: transactions, converter: CurrencyConverter(mainCurrency: mainCurrency, rates: ExchangeRateStore.shared))
    }

    /// A file of only primary currency rows keeps the seven columns it always had. Once one row is in another
    /// currency, every row also gets its amount in the primary currency, so the file can be added up.
    static func text(for transactions: [Transaction], converter: CurrencyConverter) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = dateFormat

        let mainCurrency = converter.mainCurrency
        let includesPrimaryAmounts = transactions.contains { !converter.isMainCurrency($0.currencyCode) }

        let groupNames = groupNames(for: transactions)
        var csv = includesPrimaryAmounts ? CSVExport.convertedHeader : CSVExport.header
        if !groupNames.isEmpty {
            csv = String(csv.dropLast()) + ",\(CSVExport.groupColumn)\n"
        }
        for transaction in transactions.sorted(by: { $0.wrappedDate > $1.wrappedDate }) {
            let date = formatter.string(from: transaction.wrappedDate)
            let note = field(transaction.wrappedNote)
            // A transaction without a currency is in the main currency.
            let currencyCode = (transaction.currencyCode ?? mainCurrency).uppercased()
            let amount = CSVExport.amount(transaction.wrappedAmount, currencyCode: currencyCode)
            let category = field(transaction.category?.wrappedName ?? "")
            let type: String
            if transaction.isBalanceAdjustment {
                type = transaction.income ? CSVExport.adjustmentInType : CSVExport.adjustmentOutType
            } else if transaction.isTransfer {
                type = transaction.income ? CSVExport.transferInType : CSVExport.transferOutType
            } else {
                type = transaction.income ? "Income" : "Expense"
            }
            let account = field(transaction.accountName)
            csv += "\(date),\(note),\(amount),\(category),\(type),\(currencyCode),\(account)"
            if includesPrimaryAmounts {
                // Blank without a rate, never the amount copied over as if it were 1:1.
                let primary = primaryAmount(of: transaction, converter: converter).map { CSVExport.amount($0, currencyCode: mainCurrency) } ?? ""
                csv += ",\(primary),\(mainCurrency)"
            }
            if !groupNames.isEmpty {
                csv += "," + field(transaction.category.flatMap { groupNames[$0.objectID] } ?? "")
            }
            csv += "\n"
        }
        return csv
    }

    /// The group each exported transaction's category is in, by category. Empty when none is in a group, so a file
    /// from someone without groups keeps the columns it always had.
    private static func groupNames(for transactions: [Transaction]) -> [NSManagedObjectID: String] {
        guard let context = transactions.first?.managedObjectContext else { return [:] }
        var names: [NSManagedObjectID: String] = [:]
        for income in [false, true] {
            let resolved = CategoryGroups.resolve(in: context, income: income)
            guard resolved.hasGroups else { continue }
            for row in resolved.rows {
                if case let .group(group, members) = row {
                    for member in members { names[member.objectID] = group.wrappedName }
                }
            }
        }
        let used = Set(transactions.compactMap { $0.category?.objectID })
        return names.filter { used.contains($0.key) }
    }

    /// At the rate on the transaction's own date, as Insights and Budgets convert it. Both legs of a transfer move
    /// the same amount in the same currency, so they convert to the same amount.
    private static func primaryAmount(of transaction: Transaction, converter: CurrencyConverter) -> Double? {
        converter.convert(transaction.wrappedAmount, from: transaction.currencyCode, on: transaction.wrappedDate)
    }

    static func write(_ csv: String, named name: String) -> URL? {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name).appendingPathExtension("csv")
        do {
            try csv.write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch {
            return nil
        }
    }

    private static func field(_ value: String) -> String {
        guard value.contains(where: { $0 == "," || $0 == "\"" || $0.isNewline }) else { return value }
        return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}
