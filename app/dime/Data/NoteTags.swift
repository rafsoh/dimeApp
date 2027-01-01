//
//  NoteTags.swift
//  dime
//
//  Tags are words in a transaction's note that start with #, such as "Ramen #japan". The note is the only place
//  they're kept, so they sync, back up, export and import with it, and there's nothing else to keep in step.
//

import CoreData
import Foundation

/// A tag found in a note. Two are the same whatever their capitals: #Japan is #japan.
struct NoteTag: Hashable, Identifiable {
    /// As written, without the #.
    let name: String
    /// What tells it from other tags.
    let key: String

    init(_ name: String) {
        self.name = name
        key = name.precomposedStringWithCanonicalMapping.lowercased()
    }

    var id: String { key }

    /// "#japan".
    var label: String { "#" + name }

    static func == (lhs: NoteTag, rhs: NoteTag) -> Bool { lhs.key == rhs.key }

    func hash(into hasher: inout Hasher) { hasher.combine(key) }
}

enum NoteTags {
    /// A letter, then letters, digits and underscores, with hyphens only between them. "Invoice #42" isn't a tag, and
    /// neither is the end of a link. ＃ is what Japanese and Chinese keyboards type.
    private static let word = "\\p{L}[\\p{L}\\p{M}\\p{N}_]*(?:-[\\p{L}\\p{M}\\p{N}_]+)*"
    private static let before = "(?<![\\p{L}\\p{M}\\p{N}_#＃&/])"
    private static let expression = try? NSRegularExpression(pattern: before + "[#＃](" + word + ")")

    /// Cheap, for log rows, which ask on every redraw: most notes have no tag.
    static func mayHaveTags(_ note: String) -> Bool {
        note.utf8.contains(UInt8(ascii: "#")) || note.contains("＃")
    }

    private static func matches(in note: String) -> [NSTextCheckingResult] {
        guard mayHaveTags(note), let expression else { return [] }
        return expression.matches(in: note, range: NSRange(note.startIndex..., in: note))
    }

    /// Where each tag is, with its #.
    static func ranges(in note: String) -> [Range<String.Index>] {
        matches(in: note).compactMap { Range($0.range, in: note) }
    }

    /// Each tag once, in the order they're written.
    static func tags(in note: String) -> [NoteTag] {
        var seen = Set<NoteTag>()
        return matches(in: note).compactMap { match in
            guard let range = Range(match.range(at: 1), in: note) else { return nil }
            let tag = NoteTag(String(note[range]))
            return seen.insert(tag).inserted ? tag : nil
        }
    }

    /// The note without the tags that `isRemoved` picks, and without the gaps they leave.
    static func removing(from note: String, where isRemoved: (NoteTag) -> Bool = { _ in true }) -> String {
        var result = note
        var removed = false
        for range in ranges(in: note).reversed() where isRemoved(NoteTag(String(note[range].dropFirst()))) {
            // Indices come from `note`, so they're carried over as offsets.
            let lower = note.utf16.distance(from: note.startIndex, to: range.lowerBound)
            let length = note.utf16.distance(from: range.lowerBound, to: range.upperBound)
            guard let own = Range(NSRange(location: lower, length: length), in: result) else { continue }
            result.removeSubrange(own)
            removed = true
        }
        guard removed else { return note }
        return result.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    // MARK: Typing

    /// The word being typed: what follows the last space.
    static func lastWord(of note: String) -> String {
        guard let space = note.lastIndex(where: \.isWhitespace) else { return note }
        return String(note[note.index(after: space)...])
    }

    /// `note` with `tag` written at its end. It takes the place of the word being typed when that's the start of it.
    static func adding(_ tag: NoteTag, to note: String) -> String {
        let last = lastWord(of: note)
        let typed = NoteTag(last).key
        var base = note
        if !last.isEmpty, startsTag(last) || tag.key.hasPrefix(typed) {
            base = String(note.dropLast(last.count))
        }
        base = base.trimmingCharacters(in: .whitespacesAndNewlines)
        return (base.isEmpty ? "" : base + " ") + tag.label + " "
    }

    /// Where each tag is, and a # just typed at the end, which is already the start of one.
    static func typedRanges(in note: String) -> [Range<String.Index>] {
        let last = lastWord(of: note)
        guard last.count == 1, startsTag(last) else { return ranges(in: note) }
        return ranges(in: note) + [note.index(before: note.endIndex) ..< note.endIndex]
    }

    static func startsTag(_ word: String) -> Bool {
        word.hasPrefix("#") || word.hasPrefix("＃")
    }

    /// The tags to offer for what's typed so far, out of all of them, latest first.
    struct Offer: Equatable {
        var tags: [NoteTag] = []
        /// Those already in the note, among `tags`.
        var applied: Set<NoteTag> = []
        /// The tag being typed, when it's a new one. Its name is empty just after the #.
        var new: NoteTag?
        /// Nothing is being typed, so there's room for the button that starts a tag.
        var showsAdd = false
    }

    static func offer(for note: String, from all: [NoteTag]) -> Offer {
        let last = lastWord(of: note)
        let finished = tags(in: String(note.dropLast(last.count)))

        if startsTag(last) {
            let typed = NoteTag(String(last.dropFirst()))
            var offer = Offer(tags: all.filter { $0.key.hasPrefix(typed.key) && !finished.contains($0) })
            if all.contains(typed) {
                offer.applied = [typed]
            } else if typed.key.isEmpty {
                offer.new = all.isEmpty ? typed : nil
            } else if tags(in: last) == [typed] {
                offer.new = typed
            }
            return offer
        }

        if !last.isEmpty {
            let typed = NoteTag(last)
            return Offer(tags: all.filter { $0.key.hasPrefix(typed.key) && !finished.contains($0) })
        }

        // The note's own come first, so they can be taken off again.
        return Offer(tags: finished + all.filter { !finished.contains($0) }, applied: Set(finished), showsAdd: true)
    }

    /// A note's words are limited to `limit` characters; its tags don't count towards them. What's over is taken from
    /// the end of the words, never out of a tag.
    static func limited(_ note: String, to limit: Int, total: Int = 200) -> String {
        guard note.count > limit else { return note }
        // Each tag, and the space before it.
        var kept = IndexSet()
        for range in ranges(in: note) {
            var start = note.distance(from: note.startIndex, to: range.lowerBound)
            if start > 0, note[note.index(before: range.lowerBound)].isWhitespace { start -= 1 }
            kept.insert(integersIn: start ..< note.distance(from: note.startIndex, to: range.upperBound))
        }
        var over = note.count - kept.count - limit
        guard over > 0 else { return String(note.prefix(total)) }
        var characters = Array(note)
        for index in characters.indices.reversed() where over > 0 && !kept.contains(index) {
            characters.remove(at: index)
            over -= 1
        }
        return String(String(characters).prefix(total))
    }

    // MARK: Fetching

    /// Transactions whose note has `tag`, and not just one that starts the same, as #japan2027 does.
    static func predicate(for tag: NoteTag) -> NSPredicate {
        let name = NSRegularExpression.escapedPattern(for: tag.key)
        let pattern = "(?si).*" + before + "[#＃]" + name + "(?!-?[\\p{L}\\p{M}\\p{N}_]).*"
        // The plain search goes first: it's quicker, and rules nearly everything out.
        return NSPredicate(format: "note CONTAINS[c] %@ AND note MATCHES %@", tag.key, pattern)
    }

    private static let anyTag = NSPredicate(format: "note CONTAINS '#' OR note CONTAINS '＃'")

    /// Every tag in use, the one logged last first, spelled as it last was.
    static func all(in context: NSManagedObjectContext) -> [NoteTag] {
        let request = NSFetchRequest<NSDictionary>(entityName: "Transaction")
        request.resultType = .dictionaryResultType
        request.propertiesToFetch = ["note"]
        request.predicate = anyTag
        request.sortDescriptors = [NSSortDescriptor(key: "date", ascending: false)]
        var seen = Set<NoteTag>()
        return context.fetchReportingFailure(request).flatMap { row in
            tags(in: row["note"] as? String ?? "").filter { seen.insert($0).inserted }
        }
    }

    /// A tag, how many transactions have it, and what they come to in the main currency: spending less income, without
    /// transfers and balance adjustments.
    struct Summary: Identifiable, Equatable {
        let tag: NoteTag
        var count = 0
        var spent = 0.0

        var id: String { tag.key }
    }

    /// Every tag in use so far, the one logged last first. Future transactions aren't in the log yet, so they're left out.
    static func summaries(in context: NSManagedObjectContext, converter: CurrencyConverter) -> [Summary] {
        let request: NSFetchRequest<Transaction> = Transaction.fetchRequest()
        request.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [anyTag, NSPredicate(format: "date <= %@", Date.now as CVarArg)])
        request.sortDescriptors = [NSSortDescriptor(key: "date", ascending: false)]

        var order: [NoteTag] = []
        var grouped: [NoteTag: [Transaction]] = [:]
        for transaction in context.fetchReportingFailure(request) {
            // A transfer is two records, one for each account.
            if transaction.isTransferBetweenAccounts, transaction.income { continue }
            for tag in tags(in: transaction.wrappedNote) {
                if grouped[tag] == nil { order.append(tag) }
                grouped[tag, default: []].append(transaction)
            }
        }
        return order.map { tag in
            let own = grouped[tag] ?? []
            let money = own.filter { !$0.isTransfer }
            return Summary(tag: tag, count: own.count, spent: -money.total(using: converter, signed: true).value)
        }
    }
}

extension Transaction {
    var tags: [NoteTag] {
        NoteTags.tags(in: wrappedNote)
    }

    /// The note's words, without its tags.
    var noteWithoutTags: String {
        NoteTags.removing(from: wrappedNote)
    }
}
