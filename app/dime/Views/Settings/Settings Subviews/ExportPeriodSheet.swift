//
//  ExportPeriodSheet.swift
//  dime
//

import CoreData
import Foundation
import SwiftUI

private struct ExportSheetHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// Picks all of the history, a year, or a single month, then hands the CSV to the share sheet.
struct ExportPeriodSheet: View {
    let onExport: (URL) -> Void

    @ObservedObject private var dataController = DataController.shared
    @Environment(\.dismiss) private var dismiss

    @State private var transactions: [Transaction] = []
    @State private var converter = CurrencyConverter(mainCurrency: CurrencyConverter.currentMainCurrency())
    @State private var conversion: ExportCSV.Conversion?
    @State private var catalog = ExportCatalog()
    @State private var period: ExportPeriod = .all
    @State private var contentHeight: CGFloat = 0

    private let monthColumns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 4)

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
    private var detents: Set<PresentationDetent> {
        if contentHeight == 0 {
            return [.height(320)]
        } else if contentHeight > UIScreen.main.bounds.height * 0.9 {
            return [.large]
        } else {
            return [.height(contentHeight)]
        }
    }

    private var content: some View {
        VStack(spacing: 0) {
            HStack {
                GlassIconButton(systemName: "xmark", accessibilityLabel: "Close") {
                    dismiss()
                }
                .hiddenInSideBar()

                Spacer()
            }
            .frame(height: 44)
            .overlay {
                CategoryEditorTitle(title: "Export Data")
                    .accessibilityAddTraits(.isHeader)
            }
            .padding(.horizontal, 20)

            if catalog.isEmpty {
                emptyState
            } else {
                picker
            }
        }
        .padding(.top, 20)
        .padding(.bottom, 16)
        .fixedSize(horizontal: false, vertical: true)
        .background {
            GeometryReader { proxy in
                Color.clear.preference(key: ExportSheetHeightKey.self, value: proxy.size.height)
            }
        }
        .onPreferenceChange(ExportSheetHeightKey.self) { height in
            contentHeight = height
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .sheetBackground()
        .onAppear(perform: load)
        .sideBarSheet {
            SideBarCloseItem { dismiss() }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "tray")
                .font(.system(size: 40, weight: .regular))
                .accessibilityHidden(true)

            Text("No transactions to export")
                .font(.app(.title3, weight: .medium))
                .multilineTextAlignment(.center)
        }
        .foregroundColor(Color.SubtitleText)
        .frame(maxWidth: .infinity)
        .padding(.top, 36)
        .padding(.bottom, 40)
        .accessibilityElement(children: .combine)
    }

    private var picker: some View {
        VStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    chip(String(localized: "All time"), isSelected: period == .all) {
                        select(.all)
                    }

                    ForEach(catalog.years, id: \.self) { year in
                        chip(String(year), isSelected: period.year == year) {
                            select(.year(year))
                        }
                    }
                }
                .padding(.horizontal, 20)
            }
            .padding(.top, 24)

            if let year = period.year {
                LazyVGrid(columns: monthColumns, spacing: 8) {
                    ForEach(1 ... 12, id: \.self) { month in
                        monthCell(year: year, month: month)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 16)
                .transition(.opacity)
            }

            Text(summary)
                .font(.app(.subheadline, weight: .medium))
                .foregroundColor(Color.SubtitleText)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 20)
                .padding(.top, 24)

            conversionNote

            Button(action: export) {
                Text("Export")
                    .font(.app(.body, weight: .semibold))
                    .foregroundColor(Color.LightIcon)
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .glassBackground(in: Capsule(), tint: Color.DarkBackground, fallback: Color.DarkBackground)
            .padding(.horizontal, 20)
            .padding(.top, 12)
        }
    }

    /// Only for a period with another currency in it; an export in the primary currency alone is as it always was.
    @ViewBuilder
    private var conversionNote: some View {
        if let conversion, conversion.includesPrimaryAmounts {
            VStack(spacing: 4) {
                Text("Includes amounts converted to \(conversion.primaryCurrency) using each transaction's date.")

                if conversion.missingRateCount > 0 {
                    Text("\(conversion.missingRateCount) transactions have no cached rate and will leave Primary Amount blank. Refresh rates in Settings › Exchange Rates.")
                }
            }
            .font(.app(.footnote))
            .foregroundColor(Color.SubtitleText)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .transition(.opacity)
        }
    }

    private var includedTransactions: [Transaction] {
        transactions.filter { ExportCatalog.includes($0.wrappedDate, in: period) }
    }

    private func chip(_ title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.app(.body).weight(isSelected ? .semibold : .medium))
                .monospacedDigit()
                .foregroundColor(isSelected ? Color.LightIcon : Color.PrimaryText)
                .lineLimit(1)
                .padding(.horizontal, 16)
                .frame(height: 40)
                .background(Capsule().fill(isSelected ? Color.DarkBackground : Color.PrimaryText.opacity(0.08)))
                .contentShape(Capsule())
        }
        .buttonStyle(BouncyButton(duration: 0.15, scale: 0.95))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func monthCell(year: Int, month: Int) -> some View {
        let count = catalog.count(year: year, month: month)
        let isIncluded = count > 0 && period.contains(year: year, month: month)
        let isPicked = period == .month(year: year, month: month)
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)

        return Button {
            select(isPicked ? .year(year) : .month(year: year, month: month))
        } label: {
            Text(ExportCatalog.calendar.shortMonthSymbols[month - 1])
                .font(.app(.body).weight(isIncluded ? .semibold : .regular))
                .foregroundColor(isIncluded ? Color.PrimaryText : Color.SubtitleText)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity)
                .frame(height: 48)
                .background(shape.fill(Color.PrimaryText.opacity(isIncluded ? 0.16 : 0.05)))
                .overlay {
                    if isPicked {
                        shape.strokeBorder(Color.PrimaryText, lineWidth: 2)
                    }
                }
                .contentShape(shape)
        }
        .buttonStyle(BouncyButton(duration: 0.15, scale: 0.95))
        .disabled(count == 0)
        .opacity(count == 0 ? 0.4 : 1)
        .accessibilityLabel(Text(monthTitle(ExportCatalog.calendar.date(from: DateComponents(year: year, month: month, day: 1)) ?? .now)) + Text(", ") + Text(transactionCount(count)))
        .accessibilityAddTraits(isIncluded ? .isSelected : [])
    }

    private var summary: String {
        let count = transactionCount(catalog.count(in: period))
        guard let span = catalog.span(in: period) else { return count }
        if span.first == span.last {
            return "\(count) · \(monthTitle(span.first))"
        }
        let formatter = DateIntervalFormatter()
        formatter.calendar = ExportCatalog.calendar
        formatter.locale = .current
        formatter.dateTemplate = "MMMMyyyy"
        return "\(count) · \(formatter.string(from: span.first, to: span.last))"
    }

    private func monthTitle(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = ExportCatalog.calendar
        formatter.locale = .current
        formatter.setLocalizedDateFormatFromTemplate("MMMMyyyy")
        return formatter.string(from: date)
    }

    private func transactionCount(_ count: Int) -> String {
        String.localizedStringWithFormat(
            NSLocalizedString("%lld transactions", comment: "How many transactions an export period contains"),
            count
        )
    }

    private func fileName(for period: ExportPeriod) -> String {
        switch period {
        case .all:
            return "dime-export"
        case let .year(year):
            return "dime-export-\(year)"
        case let .month(year, month):
            return String(format: "dime-export-%d-%02d", year, month)
        }
    }

    private func select(_ newPeriod: ExportPeriod) {
        guard newPeriod != period else { return }
        UISelectionFeedbackGenerator().selectionChanged()
        withAnimation(.easeOut(duration: 0.2)) {
            period = newPeriod
            conversion = ExportCSV.conversion(for: includedTransactions, converter: converter)
        }
    }

    private func load() {
        guard transactions.isEmpty else { return }
        transactions = dataController.results(for: dataController.fetchRequestForExport())
        converter = CurrencyConverter.current()
        conversion = ExportCSV.conversion(for: includedTransactions, converter: converter)
        catalog = ExportCatalog(dates: transactions.map(\.wrappedDate))
    }

    private func export() {
        let included = includedTransactions
        guard !included.isEmpty, let url = ExportCSV.write(ExportCSV.text(for: included, converter: converter), named: fileName(for: period)) else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        onExport(url)
        dismiss()
    }
}
