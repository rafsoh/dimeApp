//
//  DayPicture.swift
//  DimeMac
//
//  One day of the Log as a picture to keep or send, from its heading's right-click menu: the iPhone's Save as Photo. It
//  has the transactions the Log is showing for that day, in the app's light or dark look.
//

import SwiftUI
import UniformTypeIdentifiers

struct DayPicture: View {
    let title: String
    let net: Double
    let currencyCode: String
    let transactions: [Transaction]
    let titleOf: (Transaction) -> String

    static let width: CGFloat = 480

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                Text(verbatim: title).dmText(.heading)
                Spacer(minLength: 0)
                MoneyText(amount: net, currencyCode: currencyCode, sign: net < 0 ? .expense : (net > 0 ? .income : .none),
                          colour: DM.secondary, style: .body)
            }
            Rectangle().fill(DM.line).frame(height: 1).padding(.top, 8).padding(.bottom, 8)
            ForEach(transactions, id: \.objectID) { transaction in
                HStack(spacing: 12) {
                    LogTile(transaction: transaction)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: titleOf(transaction)).dmText(.body, .medium).foregroundStyle(DM.ink)
                        Text(verbatim: transaction.wrappedDate.formatted(date: .omitted, time: .shortened))
                            .dmText(.detail).foregroundStyle(DM.secondary)
                    }
                    Spacer(minLength: 16)
                    LogAmount(transaction: transaction).layoutPriority(1)
                }
                .padding(.vertical, 8)
            }
        }
        .lineLimit(1)
        .foregroundStyle(DM.ink)
        .padding(32)
        .frame(width: Self.width)
        .background(DM.background)
    }

    /// The picture as PNG, sharp enough to send to a phone.
    @MainActor static func png(of day: LogDay, model: MacModel) -> Data? {
        let picture = DayPicture(title: day.day.formatted(.dateTime.weekday(.wide).day().month(.wide).year()).sentenceCased,
                                 net: model.earned(day.transactions) - model.spent(day.transactions),
                                 currencyCode: model.mainCurrency, transactions: day.transactions, titleOf: model.title)
        let appearance = model.mainWindow?.effectiveAppearance ?? NSApp.effectiveAppearance
        let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        var data: Data?
        // Drawn away from any window, so it has to be told which look the colours are for.
        appearance.performAsCurrentDrawingAppearance {
            let renderer = ImageRenderer(content: picture.environmentObject(model).environment(\.colorScheme, isDark ? .dark : .light))
            renderer.scale = 3
            data = renderer.cgImage.flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
        }
        return data
    }

    /// Asks where to keep it.
    @MainActor static func save(_ day: LogDay, model: MacModel) {
        guard let data = png(of: day, model: model) else {
            NSSound.beep()
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        let date = model.calendar.dateComponents([.year, .month, .day], from: day.day)
        panel.nameFieldStringValue = String(format: "Dime %04d-%02d-%02d.png", date.year ?? 0, date.month ?? 0, date.day ?? 0)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            NSApp.presentError(error)
        }
    }
}
