//
//  ReceiptScanner.swift
//  dime
//
//  Feature Lab: logs the expenses on a photo of a receipt. Vision reads the text on the iPhone, and the
//  on-device Apple Intelligence model picks out each receipt's business, total, date and category.
//

import CoreData
import Foundation
import ImageIO
import os
import SwiftUI
import UIKit
import Vision
#if canImport(FoundationModels)
import FoundationModels
#endif

/// One expense as the model read it, before it's checked against the receipt's text.
struct ReceiptReading: Equatable {
    var merchant: String
    var total: Double
    /// An ISO 4217 code, or "unknown".
    var currency: String
    /// YYYY-MM-DD, or "unknown".
    var date: String
    /// One of the options' names, or nil for none.
    var category: String?
}

/// An expense ready to log.
struct ReceiptDraft: Equatable {
    var note: String
    var amount: Double
    /// Nil logs it in the main currency.
    var currencyCode: String?
    /// Nil logs it now.
    var date: Date?
    var categoryName: String?
}

/// Picks out the expenses in a receipt's text.
protocol ReceiptReader {
    func read(_ text: String, options: [AutoCategoryOption]) async throws -> [ReceiptReading]
}

final class ReceiptScanner: ObservableObject {
    static let shared = ReceiptScanner()

    /// The Feature Lab switch.
    static let enabledKey = "scanReceipts"

    enum Failure: Equatable {
        /// The photo has no receipt on it, or none with a total that can be found in its text.
        case noReceipt
        /// The model couldn't answer, maybe for now: busy, or Dime went to the background.
        case couldNotRead
    }

    enum Phase: Equatable {
        /// Vision is finding the text.
        case reading
        /// The model is picking out the expenses.
        case extracting
        case failed(Failure)
    }

    struct Job: Identifiable, Equatable {
        let id: UUID
        var phase: Phase

        var isFailed: Bool {
            if case .failed = phase {
                return true
            }

            return false
        }
    }

    /// Receipts being read, newest first, each shown as a row at the top of the log.
    @Published private(set) var jobs: [Job] = []

    /// Transactions just logged from a receipt, which glimmer for a moment as they take over from its row.
    @Published private(set) var revealing: Set<NSManagedObjectID> = []

    /// Each job's photo, kept for trying again until it's done.
    private var photos: [UUID: UIImage] = [:]

    /// Each job's latest run, so a run that failed before it was tried again doesn't clear the new one away.
    private var runs: [UUID: UUID] = [:]

    private let defaults: UserDefaults?
    private let makeReader: () -> ReceiptReader?
    private let minimumGlimmer: TimeInterval
    /// How long a failed row stays before it's cleared away.
    private let failureLifetime: TimeInterval
    private let logger = Logger(subsystem: "com.rafaelsoh.dime", category: "ReceiptScanner")

    init(
        defaults: UserDefaults? = UserDefaults(suiteName: "group.com.rafaelsoh.dime"),
        minimumGlimmer: TimeInterval = 1.4,
        failureLifetime: TimeInterval = 10,
        makeReader: @escaping () -> ReceiptReader? = ReceiptScanner.systemReader
    ) {
        self.defaults = defaults
        self.minimumGlimmer = minimumGlimmer
        self.failureLifetime = failureLifetime
        self.makeReader = makeReader
    }

    // MARK: Availability

    var isSwitchedOn: Bool {
        defaults?.bool(forKey: Self.enabledKey) == true
    }

    /// The Feature Lab switch is on and Apple Intelligence can be used right now, so the + button offers it.
    var canScan: Bool {
        isSwitchedOn && AutoCategorizer.availability == .available
    }

    /// Apple Intelligence, when it can be used right now.
    static func systemReader() -> ReceiptReader? {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *), AutoCategorizer.availability == .available {
            return AppleIntelligenceReceiptReader()
        }
        #endif

        return nil
    }

    // MARK: Jobs

    /// Starts reading the photo, with a row for it at the top of the log.
    @MainActor
    @discardableResult
    func scan(_ photo: UIImage) -> Task<Void, Never> {
        let job = Job(id: UUID(), phase: .reading)
        photos[job.id] = photo

        withAnimation(.spring(response: 0.5, dampingFraction: 0.85)) {
            jobs.insert(job, at: 0)
        }

        return run(job.id, photo: photo)
    }

    /// Reads the photo of a failed job again.
    @MainActor
    func retry(_ id: UUID) {
        guard let photo = photos[id] else {
            dismiss(id)
            return
        }

        update(id, to: .reading)
        run(id, photo: photo)
    }

    /// Takes a failed job's row away.
    @MainActor
    func dismiss(_ id: UUID) {
        photos[id] = nil
        runs[id] = nil

        withAnimation(.spring(response: 0.45, dampingFraction: 0.9)) {
            jobs.removeAll { $0.id == id }
        }
    }

    @MainActor
    @discardableResult
    private func run(_ id: UUID, photo: UIImage) -> Task<Void, Never> {
        let runID = UUID()
        runs[id] = runID

        return Task { @MainActor in
            // A few seconds' grace, so leaving Dime straight away doesn't stop the model halfway.
            var backgroundTask = UIBackgroundTaskIdentifier.invalid
            backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Read receipt") {
                UIApplication.shared.endBackgroundTask(backgroundTask)
                backgroundTask = .invalid
            }

            defer {
                if backgroundTask != .invalid {
                    UIApplication.shared.endBackgroundTask(backgroundTask)
                }
            }

            let started = Date()
            let outcome = await read(id, photo: photo)

            // A quick answer still glimmers long enough to see, when someone's looking.
            let remaining = minimumGlimmer - Date().timeIntervalSince(started)
            if remaining > 0, UIApplication.shared.applicationState == .active {
                try? await Task.sleep(nanoseconds: UInt64(remaining * 1_000_000_000))
            }

            guard jobs.contains(where: { $0.id == id }), runs[id] == runID else {
                return
            }

            switch outcome {
            case let .success(drafts):
                log(drafts, replacing: id)
            case let .failure(failure):
                update(id, to: .failed(failure))
                UINotificationFeedbackGenerator.ifHapticsOn(defaults)?.notificationOccurred(.error)

                if UIAccessibility.isVoiceOverRunning {
                    UIAccessibility.post(notification: .announcement, argument: ReceiptScanRow.title(for: .failed(failure)))
                }

                // Left a while to be noticed, then cleared away, unless it's being tried again.
                DispatchQueue.main.asyncAfter(deadline: .now() + failureLifetime) { [self] in
                    if runs[id] == runID, jobs.first(where: { $0.id == id })?.isFailed == true {
                        dismiss(id)
                    }
                }
            }
        }
    }

    private enum Outcome {
        case success([ReceiptDraft])
        case failure(Failure)
    }

    @MainActor
    private func read(_ id: UUID, photo: UIImage) async -> Outcome {
        let text: String

        do {
            text = try await ReceiptTextRecognizer.text(in: photo)
        } catch {
            logger.info("Couldn't find text on a receipt: \(String(describing: error), privacy: .public)")
            return .failure(.noReceipt)
        }

        guard ReceiptParsing.hasText(text) else {
            return .failure(.noReceipt)
        }

        update(id, to: .extracting)

        guard let reader = makeReader() else {
            return .failure(.couldNotRead)
        }

        let context = DataController.shared.container.viewContext
        // The model's context is small and a receipt's text is long, so each category gets one example.
        let options = AutoCategorizer.candidates(income: false, in: context).map { candidate in
            AutoCategoryOption(name: candidate.option.name, emoji: candidate.option.emoji, examples: Array(candidate.option.examples.prefix(1)))
        }

        let readings: [ReceiptReading]

        do {
            readings = try await reader.read(ReceiptParsing.trimmedForModel(text), options: options)
        } catch {
            logger.info("Couldn't read a receipt: \(String(describing: error), privacy: .public)")
            return .failure(.couldNotRead)
        }

        let drafts = ReceiptParsing.drafts(
            from: readings,
            text: text,
            categoryNames: options.map(\.name),
            mainCurrency: DataController.shared.currencyForNewTransaction()
        )

        return drafts.isEmpty ? .failure(.noReceipt) : .success(drafts)
    }

    @MainActor
    private func update(_ id: UUID, to phase: Phase) {
        guard let index = jobs.firstIndex(where: { $0.id == id }) else {
            return
        }

        withAnimation(.easeInOut(duration: 0.3)) {
            jobs[index].phase = phase
        }
    }

    /// Logs the receipt's expenses where its row was, and lets them glimmer as they arrive.
    @MainActor
    private func log(_ drafts: [ReceiptDraft], replacing id: UUID) {
        let dataController = DataController.shared
        let context = dataController.container.viewContext
        let categories = AutoCategorizer.candidates(income: false, in: context)
        let now = Date.now
        var logged: [Transaction] = []

        photos[id] = nil
        runs[id] = nil

        withAnimation(.spring(response: 0.5, dampingFraction: 0.85)) {
            for draft in drafts {
                let category = draft.categoryName
                    .flatMap { name in categories.first { $0.option.name == name } }
                    .flatMap { try? context.existingObject(with: $0.objectID) as? Category }

                let transaction = dataController.insertTransaction(
                    note: draft.note,
                    category: category,
                    income: false,
                    amount: draft.amount,
                    currencyCode: draft.currencyCode,
                    date: draft.date ?? now
                )

                logged.append(transaction)
            }

            dataController.save()

            jobs.removeAll { $0.id == id }
            revealing.formUnion(logged.map(\.objectID))
        }

        if drafts.contains(where: { $0.currencyCode != nil }) {
            dataController.refreshExchangeRates()
        }

        // One the model couldn't file is offered to Auto-Categorise, when that's on, as if logged by hand.
        for transaction in logged where transaction.category == nil {
            AutoCategorizer.shared.categoriseIfNeeded([transaction])
        }

        UINotificationFeedbackGenerator.ifHapticsOn(defaults)?.notificationOccurred(.success)

        if UIAccessibility.isVoiceOverRunning {
            let names = logged.map(\.wrappedNote).joined(separator: ", ")
            UIAccessibility.post(notification: .announcement, argument: String(localized: "Logged \(names)"))
        }

        let ids = Set(logged.map(\.objectID))
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [self] in
            withAnimation(.easeInOut(duration: 0.6)) {
                revealing.subtract(ids)
            }
        }
    }
}

private extension UINotificationFeedbackGenerator {
    /// A generator, unless haptics are turned off in Settings.
    static func ifHapticsOn(_ defaults: UserDefaults?) -> UINotificationFeedbackGenerator? {
        guard (defaults?.object(forKey: "haptics") as? Int ?? 1) != 0, UIApplication.shared.applicationState == .active else {
            return nil
        }

        return UINotificationFeedbackGenerator()
    }
}

// MARK: - Text

/// A run of text Vision found, with its box in normalised image coordinates (origin at the bottom left).
struct ReceiptTextPiece: Equatable {
    let text: String
    let box: CGRect
}

enum ReceiptTextRecognizer {
    enum RecognitionError: Error {
        case noImage
    }

    /// The photo's text, a line of the receipt per line.
    static func text(in photo: UIImage) async throws -> String {
        guard let image = photo.cgImage else {
            throw RecognitionError.noImage
        }

        let orientation = CGImagePropertyOrientation(photo.imageOrientation)

        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.usesLanguageCorrection = true

                if #available(iOS 16.0, *) {
                    request.automaticallyDetectsLanguage = true
                }

                let handler = VNImageRequestHandler(cgImage: image, orientation: orientation)

                do {
                    try handler.perform([request])

                    let pieces = (request.results ?? []).compactMap { observation -> ReceiptTextPiece? in
                        guard let candidate = observation.topCandidates(1).first else {
                            return nil
                        }

                        return ReceiptTextPiece(text: candidate.string, box: observation.boundingBox)
                    }

                    continuation.resume(returning: ReceiptParsing.lines(from: pieces))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }
}

extension CGImagePropertyOrientation {
    init(_ orientation: UIImage.Orientation) {
        switch orientation {
        case .up: self = .up
        case .upMirrored: self = .upMirrored
        case .down: self = .down
        case .downMirrored: self = .downMirrored
        case .left: self = .left
        case .leftMirrored: self = .leftMirrored
        case .right: self = .right
        case .rightMirrored: self = .rightMirrored
        @unknown default: self = .up
        }
    }
}

// MARK: - Checking what the model read

/// Everything between the photo's text and the log that doesn't need the model, so it can be tested anywhere.
enum ReceiptParsing {
    /// The most expenses one photo is taken to hold: a few receipts, or a screen of a statement.
    static let maximumReceipts = 12

    /// The longest text the model is given. Its context is small; the business is at the top and the total
    /// near the bottom, so a long receipt loses its middle.
    static let maximumTextLength = 3000

    /// Puts pieces that share a line side by side, top to bottom, so a label stays next to its amount.
    static func lines(from pieces: [ReceiptTextPiece]) -> String {
        let sorted = pieces.sorted { $0.box.midY > $1.box.midY }
        var lines: [[ReceiptTextPiece]] = []

        for piece in sorted {
            if let last = lines.last?.last {
                let tolerance = min(piece.box.height, last.box.height) * 0.5

                if abs(piece.box.midY - last.box.midY) <= tolerance {
                    lines[lines.count - 1].append(piece)
                    continue
                }
            }

            lines.append([piece])
        }

        return lines
            .map { line in line.sorted { $0.box.minX < $1.box.minX }.map(\.text).joined(separator: "  ") }
            .joined(separator: "\n")
    }

    /// Whether there's anything to read: a few letters and at least one number.
    static func hasText(_ text: String) -> Bool {
        let letters = text.unicodeScalars.filter { CharacterSet.letters.contains($0) }.count
        let digits = text.unicodeScalars.contains { CharacterSet.decimalDigits.contains($0) }
        return letters >= 3 && digits
    }

    static func trimmedForModel(_ text: String) -> String {
        guard text.count > maximumTextLength else {
            return text
        }

        let head = text.prefix(maximumTextLength * 2 / 5)
        let tail = text.suffix(maximumTextLength * 3 / 5)
        return head + "\n…\n" + tail
    }

    /// The expenses to log: each reading whose total is printed on the receipt, with a currency and date only
    /// where the receipt bears them out.
    static func drafts(from readings: [ReceiptReading], text: String, categoryNames: [String], mainCurrency: String, now: Date = .now, calendar: Calendar = .current) -> [ReceiptDraft] {
        let printed = amounts(in: text)
        var drafts: [ReceiptDraft] = []

        for reading in readings.prefix(maximumReceipts) {
            let amount = (reading.total * 100).rounded() / 100

            // A total the model worked out, or made up, rather than read is left out.
            guard amount > 0, amount < 10_000_000, printed.contains(where: { abs($0 - amount) < 0.005 }) else {
                continue
            }

            let draft = ReceiptDraft(
                note: note(from: reading.merchant),
                amount: amount,
                currencyCode: currency(reading.currency, in: text, mainCurrency: mainCurrency),
                date: date(reading.date, in: text, now: now, calendar: calendar),
                categoryName: reading.category.flatMap { categoryNames.contains($0) ? $0 : nil }
            )

            // The same expense read twice, but not the same coffee bought on two days of a statement.
            guard !drafts.contains(where: { $0.note == draft.note && $0.amount == draft.amount && $0.date == draft.date }) else {
                continue
            }

            drafts.append(draft)
        }

        return drafts
    }

    /// The business's name, tidied into a short note.
    static func note(from merchant: String) -> String {
        let words = merchant
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: "\"'“”‘’*-–—:.,"))

        guard !words.isEmpty, words.lowercased() != "unknown" else {
            return String(localized: "Receipt")
        }

        return String(words.prefix(40)).trimmingCharacters(in: .whitespaces)
    }

    /// Every amount printed in the text, read both ways when a separator could be either.
    static func amounts(in text: String) -> Set<Double> {
        var found = Set<Double>()
        let separators = CharacterSet(charactersIn: ".,'’ \u{00A0}\u{202F}")
        guard let regex = try? NSRegularExpression(pattern: "\\d+(?:[.,'’ \\u00A0\\u202F]\\d+)*") else {
            return found
        }

        let range = NSRange(text.startIndex..., in: text)

        for match in regex.matches(in: text, range: range) {
            guard let tokenRange = Range(match.range, in: text) else {
                continue
            }

            let token = String(text[tokenRange])

            // "2 12.50" is a quantity and a price, not one number.
            let parts = [token] + token.components(separatedBy: CharacterSet(charactersIn: " \u{00A0}\u{202F}")).filter { !$0.isEmpty }

            for part in Set(parts) {
                found.formUnion(readings(of: part, separators: separators))
            }
        }

        return found
    }

    private static func readings(of token: String, separators: CharacterSet) -> Set<Double> {
        let groups = token.components(separatedBy: separators)

        guard groups.count > 1, let last = groups.last else {
            guard let value = Double(token) else {
                return []
            }

            return [value]
        }

        let whole = groups.dropLast().joined()
        // Any separators before the last one sit between thousands.
        let thousands = groups.dropFirst().dropLast().allSatisfy { $0.count == 3 }
        var values = Set<Double>()

        // "12.50", "12,5", "1.250", "1 234,50": the last separator marks the decimals.
        if last.count <= 3, thousands, let value = Double("\(whole).\(last)") {
            values.insert(value)
        }

        // "1,234", "1.234.567": separators between thousands.
        if last.count == 3, groups.dropFirst().allSatisfy({ $0.count == 3 }), let value = Double(groups.joined()) {
            values.insert(value)
        }

        return values
    }

    /// The reading's currency, if the receipt names it or shows a symbol only it uses, and it isn't the main one.
    static func currency(_ code: String, in text: String, mainCurrency: String) -> String? {
        let code = code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()

        guard code.count == 3, code != mainCurrency.uppercased(), NSLocale.commonISOCurrencyCodes.contains(code) else {
            return nil
        }

        let symbols: [String: String] = [
            "EUR": "€", "GBP": "£", "INR": "₹", "KRW": "₩", "PHP": "₱", "THB": "฿", "VND": "₫",
            "TRY": "₺", "ILS": "₪", "RUB": "₽", "UAH": "₴", "NGN": "₦", "KZT": "₸",
        ]

        if let symbol = symbols[code], text.contains(symbol) {
            return code
        }

        let words = text.uppercased().components(separatedBy: CharacterSet.letters.inverted)
        return words.contains(code) ? code : nil
    }

    /// The reading's date, when the receipt bears it out and it was within the last year. A receipt from today
    /// is logged now instead, and an earlier one at midday.
    static func date(_ value: String, in text: String, now: Date, calendar: Calendar) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd"

        guard let day = formatter.date(from: value.trimmingCharacters(in: .whitespacesAndNewlines)),
              !calendar.isDate(day, inSameDayAs: now),
              day < now,
              let yearAgo = calendar.date(byAdding: .day, value: -366, to: now), day > yearAgo
        else {
            return nil
        }

        // Only a date that's actually on the receipt: the model can misread or invent one.
        guard printedDates(in: text).contains(where: { calendar.isDate($0, inSameDayAs: day) }) else {
            return nil
        }

        return calendar.date(bySettingHour: 12, minute: 0, second: 0, of: day)
    }

    static func printedDates(in text: String) -> [Date] {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue) else {
            return []
        }

        return detector.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap(\.date)
    }
}

// MARK: - Prompt

enum ReceiptPrompt {
    static func instructions(none: String) -> String {
        """
        You read the text recognised from a photo and turn the purchases in it into expenses for a personal \
        finance app. The photo may be of one or more receipts or bills, or a screenshot of a bank or card \
        statement listing several purchases. The text may be out of order, misspelt or cut off.

        Give one expense for each separate purchase:
        - On a receipt or bill, the whole receipt is one purchase: give its final total once, never its items.
        - On a statement or list of transactions, each line with its own business and amount is a separate \
        purchase. Leave out money coming in, such as refunds, salary or transfers in, and leave out balances.

        For each expense, give:
        - merchant: the business's name as a short title, such as "Blue Bottle Coffee". Not its address, a \
        slogan or the cashier's name.
        - total: the amount paid, including tax, tip and discounts, copied exactly from the text. Never a \
        subtotal, a single item, the cash handed over or the change, and never add numbers up yourself.
        - currency: its ISO 4217 code if the text shows it, such as USD, EUR or JPY, otherwise "unknown".
        - date: the date of purchase as YYYY-MM-DD if the text shows it, otherwise "unknown". For a date \
        without a year, use the latest such date that isn't after today.
        - category: the user's category the purchase most clearly belongs to, or "\(none)".

        Give none when the text holds no purchases.
        """
    }

    static func prompt(text: String, options: [AutoCategoryOption], none: String, today: Date = .now) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"

        var lines = ["Today: \(formatter.string(from: today))", "", "Categories:"]

        for option in options {
            var line = "- \(option.name) \(option.emoji)"

            if !option.examples.isEmpty {
                line += " (earlier notes: " + option.examples.map { "\"\($0)\"" }.joined(separator: ", ") + ")"
            }

            lines.append(line)
        }

        lines.append("- \(none)")
        lines.append("")
        lines.append("Text:")
        lines.append("\"\"\"")
        lines.append(text)
        lines.append("\"\"\"")

        return lines.joined(separator: "\n")
    }
}

// MARK: - Apple Intelligence

#if canImport(FoundationModels)
@available(iOS 26.0, *)
struct AppleIntelligenceReceiptReader: ReceiptReader {
    func read(_ text: String, options: [AutoCategoryOption]) async throws -> [ReceiptReading] {
        let none = AutoCategoryPrompt.noneChoice(avoiding: options.map(\.name))
        let session = LanguageModelSession(instructions: ReceiptPrompt.instructions(none: none))

        let string = DynamicGenerationSchema(type: String.self)

        // Guided generation: the category can only be one of the user's, or none.
        let expense = DynamicGenerationSchema(
            name: "ReceiptExpense",
            description: "One purchase",
            properties: [
                DynamicGenerationSchema.Property(name: "merchant", description: "The business's name, as a short title", schema: string),
                DynamicGenerationSchema.Property(name: "total", description: "The final amount paid, exactly as printed", schema: DynamicGenerationSchema(type: Double.self)),
                DynamicGenerationSchema.Property(name: "currency", description: "ISO 4217 code, or unknown", schema: string),
                DynamicGenerationSchema.Property(name: "date", description: "YYYY-MM-DD, or unknown", schema: string),
                DynamicGenerationSchema.Property(
                    name: "category",
                    description: "One of the categories, or \(none) when none clearly fits",
                    schema: DynamicGenerationSchema(name: "ReceiptCategory", anyOf: options.map(\.name) + [none])
                ),
            ]
        )

        let root = DynamicGenerationSchema(
            name: "ReceiptExpenses",
            description: "The purchases in the text",
            properties: [
                DynamicGenerationSchema.Property(
                    name: "expenses",
                    description: "One per separate purchase: per receipt, or per line of a statement; empty when there are none",
                    schema: DynamicGenerationSchema(arrayOf: expense, minimumElements: 0, maximumElements: ReceiptParsing.maximumReceipts)
                ),
            ]
        )

        let schema = try GenerationSchema(root: root, dependencies: [])

        let response = try await session.respond(
            to: ReceiptPrompt.prompt(text: text, options: options, none: none),
            schema: schema,
            options: GenerationOptions(sampling: .greedy)
        )

        let expenses = try response.content.value([GeneratedContent].self, forProperty: "expenses")

        return try expenses.map { content in
            let category = try content.value(String.self, forProperty: "category")

            return ReceiptReading(
                merchant: try content.value(String.self, forProperty: "merchant"),
                total: try content.value(Double.self, forProperty: "total"),
                currency: try content.value(String.self, forProperty: "currency"),
                date: try content.value(String.self, forProperty: "date"),
                category: category == none ? nil : category
            )
        }
    }
}
#endif

#if DEBUG
// MARK: - Screenshots

/// Screenshots only. `-receiptDemo <state>` shows a stage of scanning on the simulator, which has neither a
/// camera nor Apple Intelligence: `menu` (the + button's menu), `opening` (the camera partway out of the +
/// button), `camera`, `review`, `reading`, `extracting`, `failed` or `logged`. To be reverted once the
/// screenshots are taken.
enum ReceiptDemo {
    static let state: String? = {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "-receiptDemo"), index + 1 < arguments.count else {
            return nil
        }
        return arguments[index + 1]
    }()

    /// A receipt on a dark table, as the camera might see one.
    static let photo: UIImage = {
        let size = CGSize(width: 1200, height: 1600)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1

        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let cg = context.cgContext
            let colours = [UIColor(red: 0.2, green: 0.16, blue: 0.13, alpha: 1).cgColor, UIColor(red: 0.08, green: 0.07, blue: 0.06, alpha: 1).cgColor]
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colours as CFArray, locations: [0, 1]) {
                cg.drawRadialGradient(gradient, startCenter: CGPoint(x: 600, y: 700), startRadius: 0, endCenter: CGPoint(x: 600, y: 800), endRadius: 1100, options: .drawsAfterEndLocation)
            }

            cg.translateBy(x: 600, y: 820)
            cg.rotate(by: -0.035)

            let paper = CGRect(x: -330, y: -620, width: 660, height: 1240)
            cg.setShadow(offset: CGSize(width: 0, height: 24), blur: 50, color: UIColor.black.withAlphaComponent(0.6).cgColor)
            UIColor(white: 0.97, alpha: 1).setFill()
            cg.fill(paper)
            cg.setShadow(offset: .zero, blur: 0, color: nil)

            func line(_ text: String, _ y: CGFloat, size: CGFloat = 30, weight: UIFont.Weight = .regular, centred: Bool = false, right: String? = nil) {
                let attributes: [NSAttributedString.Key: Any] = [
                    .font: UIFont.monospacedSystemFont(ofSize: size, weight: weight),
                    .foregroundColor: UIColor(white: 0.12, alpha: 1),
                ]
                let string = text as NSString
                let width = string.size(withAttributes: attributes).width
                string.draw(at: CGPoint(x: centred ? -width / 2 : paper.minX + 50, y: paper.minY + y), withAttributes: attributes)

                if let right {
                    let value = right as NSString
                    let valueWidth = value.size(withAttributes: attributes).width
                    value.draw(at: CGPoint(x: paper.maxX - 50 - valueWidth, y: paper.minY + y), withAttributes: attributes)
                }
            }

            line("BLUE BOTTLE", 70, size: 46, weight: .bold, centred: true)
            line("COFFEE", 128, size: 46, weight: .bold, centred: true)
            line("1 Ferry Building, San Francisco", 210, size: 24, centred: true)
            line("29/11/2026  09:41", 250, size: 24, centred: true)
            line("--------------------------------", 310, size: 26)
            line("Flat White", 370, right: "5.50")
            line("Oat Milk", 420, right: "0.75")
            line("Kouign-Amann", 470, right: "5.25")
            line("--------------------------------", 530, size: 26)
            line("Subtotal", 590, right: "11.50")
            line("Tax", 640, right: "1.00")
            line("TOTAL", 720, size: 40, weight: .bold, right: "12.50")
            line("VISA ****4242", 800, size: 26, right: "12.50")
            line("--------------------------------", 870, size: 26)
            line("THANK YOU!", 950, size: 32, weight: .semibold, centred: true)
            line("Order #2417", 1010, size: 24, centred: true)
        }
    }()
}

extension ReceiptScanner {
    @MainActor
    func showScreenshotDemo(_ state: String) {
        switch state {
        case "reading":
            jobs = [Job(id: UUID(), phase: .reading)]
        case "extracting":
            jobs = [Job(id: UUID(), phase: .extracting)]
        case "failed":
            jobs = [Job(id: UUID(), phase: .failed(.couldNotRead))]
        case "logged":
            // As if from a screenshot of a statement: several purchases from one photo.
            let dataController = DataController.shared
            let context = dataController.container.viewContext
            let candidates = AutoCategorizer.candidates(income: false, in: context)

            func category(_ hint: String) -> Category? {
                let candidate = candidates.first { $0.option.name.localizedCaseInsensitiveContains(hint) } ?? candidates.first
                return candidate.flatMap { try? context.existingObject(with: $0.objectID) as? Category }
            }

            let entries: [(note: String, amount: Double, hint: String)] = [
                ("Blue Bottle Coffee", 12.5, "coffee"),
                ("Whole Foods", 64.3, "groceries"),
                ("Uber", 18.2, "transport"),
            ]

            for entry in entries {
                let transaction = dataController.insertTransaction(note: entry.note, category: category(entry.hint), income: false, amount: entry.amount, date: .now)
                dataController.save()
                revealing.insert(transaction.objectID)
            }
        default:
            break
        }
    }
}
#endif
