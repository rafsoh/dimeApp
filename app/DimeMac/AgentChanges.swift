//
//  AgentChanges.swift
//  DimeMac
//
//  What an AI agent asks to add or edit. The connector (AgentConnector.swift) never writes to the store: it leaves the
//  request in the app group's folder, and the Dime app checks it, saves it as if it had been typed here, so it syncs
//  as usual, and keeps it in a history with Undo. With Dime closed, the connector opens it in the background.
//
//  A request is signed with the hash of the agent's key, so the app knows which agent asked and that nothing was altered
//  on the way. The key itself is never written down.
//

import AppKit
import CoreData
import CryptoKit
import Foundation

struct AgentChange: Codable {
    /// Both for an edit: which transaction, and how it was when the agent read it.
    var id: UUID?
    var version: String?
    var name: String?
    var amount: Double?
    var currency: String?
    var date: String?
    var type: String?
    var category: String?
    var account: String?
    var to_account: String?
}

struct AgentRequest: Codable {
    enum Action: String, Codable { case add, edit }
    let id: UUID
    let made: Date
    let action: Action
    let changes: [AgentChange]
}

struct AgentAnswer: Codable {
    let succeeded: Bool
    /// What went wrong, for the agent.
    let message: String
    let ids: [UUID]
}

extension Transaction {
    /// Changes whenever something an agent can edit does, here or on another device.
    var agentVersion: String {
        let parts = [wrappedNote, String(amount), currencyCode ?? "", String(wrappedDate.timeIntervalSinceReferenceDate), String(income),
                     category?.objectID.uriRepresentation().absoluteString ?? "", account?.objectID.uriRepresentation().absoluteString ?? ""]
        return SHA256.hash(data: Data(parts.joined(separator: "\u{1F}").utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    /// Transfers, balance adjustments and repeating transactions touch more than themselves, so they're edited in Dime.
    var isEditableByAgents: Bool { id != nil && !isTransfer && !isBalanceAdjustment && recurringType == 0 }
}

// MARK: The folder between the two

enum AgentMailbox {
    static let requestExtension = "request"
    static let answerExtension = "answer"
    /// A request older than this is never carried out.
    static let lifetime: TimeInterval = 120

    private struct Envelope: Codable {
        let agent: UUID
        let body: Data
        let signature: Data
    }

    static var folder: URL? {
        guard let group = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: CurrencyConverter.appGroup) else { return nil }
        let folder = group.appendingPathComponent("Agents", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return folder
    }

    static func file(_ id: UUID, _ kind: String, in folder: URL) -> URL {
        folder.appendingPathComponent(id.uuidString).appendingPathExtension(kind)
    }

    static func seal(_ request: AgentRequest, by agent: ConnectedAgent) throws -> Data {
        let body = try JSONEncoder().encode(request)
        let signature = HMAC<SHA256>.authenticationCode(for: body, using: SymmetricKey(data: Data(agent.keyHash.utf8)))
        return try JSONEncoder().encode(Envelope(agent: agent.id, body: body, signature: Data(signature)))
    }

    /// Nil when it's not from a connected agent, or not what that agent wrote.
    static func open(_ data: Data) -> (request: AgentRequest, agent: ConnectedAgent)? {
        guard let envelope = try? JSONDecoder().decode(Envelope.self, from: data),
              let agent = AgentAccess.agents.first(where: { $0.id == envelope.agent }),
              HMAC<SHA256>.isValidAuthenticationCode(envelope.signature, authenticating: envelope.body, using: SymmetricKey(data: Data(agent.keyHash.utf8))),
              let request = try? JSONDecoder().decode(AgentRequest.self, from: envelope.body) else { return nil }
        return (request, agent)
    }

    // The app holds this lock for as long as it runs, which says so better than a list of running apps: the connector
    // is the same app.
    private static func lockFile(in folder: URL) -> Int32 {
        Darwin.open(folder.appendingPathComponent("open.lock").path, O_CREAT | O_RDWR, 0o600)
    }

    static func holdLock(in folder: URL) {
        // Never closed: it's let go when the app ends.
        let file = lockFile(in: folder)
        if file >= 0 { flock(file, LOCK_EX | LOCK_NB) }
    }

    static func isAppOpen(in folder: URL) -> Bool {
        let file = lockFile(in: folder)
        guard file >= 0 else { return false }
        defer { close(file) }
        guard flock(file, LOCK_EX | LOCK_NB) == 0 else { return true }
        flock(file, LOCK_UN)
        return false
    }

    /// The connector's side, not on the main thread: leaves a request for the app and waits for its answer.
    static func send(_ request: AgentRequest, by agent: ConnectedAgent) throws -> AgentAnswer {
        guard let folder else { throw AgentToolError("Dime couldn't find its data on this Mac.") }
        let (question, answer) = (file(request.id, requestExtension, in: folder), file(request.id, answerExtension, in: folder))
        try seal(request, by: agent).write(to: question, options: .atomic)

        if !isAppOpen(in: folder) {
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = false
            configuration.hides = true
            configuration.addsToRecentItems = false
            NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, error in
                if let error { FileHandle.standardError.write(Data("Dime couldn't be opened: \(error)\n".utf8)) }
            }
        }

        func read() -> AgentAnswer? {
            guard let data = try? Data(contentsOf: answer) else { return nil }
            try? FileManager.default.removeItem(at: answer)
            return try? JSONDecoder().decode(AgentAnswer.self, from: data)
        }
        func wait(_ seconds: TimeInterval) -> AgentAnswer? {
            let end = Date.now.addingTimeInterval(seconds)
            while Date.now < end {
                if let answer = read() { return answer }
                Thread.sleep(forTimeInterval: 0.1)
            }
            return nil
        }
        if let answer = wait(45) { return answer }
        // Taking the request back works only if the app hasn't taken it already.
        if (try? FileManager.default.removeItem(at: question)) != nil {
            throw AgentToolError("Dime didn't answer, so nothing was changed. Ask the user to open Dime on this Mac, then try again.")
        }
        if let answer = wait(15) { return answer }
        throw AgentToolError("Dime didn't say whether this was saved. Look for it with search_transactions before trying again, so it isn't added twice.")
    }
}

// MARK: History

/// What one request changed, with what's needed to take it back.
struct AgentHistoryEntry: Codable, Identifiable {
    struct Values: Codable {
        let note: String
        let amount: Double
        let currency: String?
        let date: Date
        let category: URL?
        let account: URL?
    }

    struct Item: Codable {
        let transaction: UUID
        let title: String
        /// What changed, "4.50 → 5.00", for an edit.
        let detail: String
        /// Nil for one that was added.
        let before: Values?
        /// How it was left, to tell whether it changed since.
        let version: String
    }

    let id: UUID
    let agentID: UUID
    let agent: String
    let date: Date
    let action: AgentRequest.Action
    let items: [Item]
    var isUndone = false
}

// MARK: The app's side

@MainActor
final class AgentChanges: ObservableObject {
    static let shared = AgentChanges(data: .shared)

    static let mostAtOnce = 10
    static let mostPerHour = 50
    private static let mostKept = 200

    @Published private(set) var history: [AgentHistoryEntry] = []

    private let data: DataController
    private var context: NSManagedObjectContext { data.container.viewContext }
    private var watcher: DispatchSourceFileSystemObject?
    private let historyFile: URL?

    init(data: DataController) {
        self.data = data
        // The demo's changes go with its made-up data.
        historyFile = MacDemo.isRequested ? nil : (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))?
            .appendingPathComponent("AgentHistory.json")
        if let historyFile, let saved = try? Data(contentsOf: historyFile) {
            history = (try? JSONDecoder().decode([AgentHistoryEntry].self, from: saved)) ?? []
        }
    }

    /// Whether an agent opened Dime just now to save something, so it stays out of the way.
    static var isWaitedFor: Bool {
        guard !MacDemo.isRequested, let folder = AgentMailbox.folder else { return false }
        return requests(in: folder).contains { age(of: $0) < AgentMailbox.lifetime }
    }

    /// Carries out what agents ask for while the app is open. Once, at launch.
    func start() {
        guard watcher == nil, !MacDemo.isRequested, let folder = AgentMailbox.folder else { return }
        AgentMailbox.holdLock(in: folder)
        for file in Self.files(in: folder) where file.pathExtension != "lock" && Self.age(of: file) > 3600 { try? FileManager.default.removeItem(at: file) }

        let descriptor = Darwin.open(folder.path, O_EVTONLY)
        guard descriptor >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: .write, queue: .main)
        source.setEventHandler { MainActor.assumeIsolated { AgentChanges.shared.takeRequests() } }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        watcher = source
        takeRequests()
    }

    private static func files(in folder: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
    }

    private static func requests(in folder: URL) -> [URL] {
        files(in: folder).filter { $0.pathExtension == AgentMailbox.requestExtension }
    }

    private static func age(of file: URL) -> TimeInterval {
        ((try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate).map { Date.now.timeIntervalSince($0) } ?? 0
    }

    private func takeRequests() {
        data.whenStoreOpened { [weak self] in
            MainActor.assumeIsolated {
                guard let self, let folder = AgentMailbox.folder else { return }
                for file in Self.requests(in: folder) { self.take(file, in: folder) }
            }
        }
    }

    private func take(_ file: URL, in folder: URL) {
        // Removed before it's carried out, so it can't happen twice, and only if the agent hasn't taken it back.
        guard let sealed = try? Data(contentsOf: file), (try? FileManager.default.removeItem(at: file)) != nil,
              let (request, agent) = AgentMailbox.open(sealed), file.deletingPathExtension().lastPathComponent == request.id.uuidString,
              abs(request.made.timeIntervalSinceNow) < AgentMailbox.lifetime else { return }
        let answer = self.answer(request, from: agent)
        try? JSONEncoder().encode(answer).write(to: AgentMailbox.file(request.id, AgentMailbox.answerExtension, in: folder), options: .atomic)
    }

    func answer(_ request: AgentRequest, from agent: ConnectedAgent) -> AgentAnswer {
        do {
            let entry = try carryOut(request, from: agent)
            history.insert(entry, at: 0)
            saveHistory()
            return AgentAnswer(succeeded: true, message: "", ids: entry.items.map(\.transaction))
        } catch {
            return AgentAnswer(succeeded: false, message: (error as? AgentToolError)?.message ?? "Dime couldn't save this. Nothing was changed.", ids: [])
        }
    }

    #if DEBUG
    /// `-demoAgents` (with `-macDemo`) shows Settings > Agents with two agents and what one of them changed: an edit, an
    /// add that was undone, and one the person changed since.
    func fillDemo() {
        guard MacDemo.isRequested, CommandLine.arguments.contains("-demoAgents"), history.isEmpty,
              let agent = AgentAccess.agents.first(where: { $0.canWrite == true }) else { return }
        func ask(_ action: AgentRequest.Action, _ changes: [AgentChange]) -> [UUID] {
            answer(AgentRequest(id: UUID(), made: .now, action: action, changes: changes), from: agent).ids
        }
        let changed = ask(.add, [AgentChange(name: "Ferry tickets", amount: 18, category: "Transport")])
        if let id = changed.first, let transaction = try? transaction(id) {
            transaction.amount = 21
            data.save()
        }
        _ = ask(.add, [AgentChange(name: "Bakery", amount: 6.4, category: "Food"), AgentChange(name: "Flowers", amount: 24, category: "Shopping")])
        if let entry = history.first { undo(entry) }
        let added = ask(.add, [AgentChange(name: "Book shop", amount: 12.5, category: "Shopping")])
        if let id = added.first, let version = (try? transaction(id))?.agentVersion {
            _ = ask(.edit, [AgentChange(id: id, version: version, name: "Second-hand books", amount: 15)])
        }
        print("DEMO AGENTS: \(history.map { "\($0.action) undone \($0.isUndone) can undo \(canUndo($0)) \($0.items.map(\.detail))" })")
        fflush(stdout)
    }
    #endif

    // MARK: Carrying out

    /// Everything is checked before anything changes, and saved at once: all of a request happens, or none of it.
    private func carryOut(_ request: AgentRequest, from agent: ConnectedAgent) throws -> AgentHistoryEntry {
        guard agent.canWrite == true else {
            throw AgentToolError("The user lets this agent read Dime, not change it. They can change that in Dime, in Settings, then Agents.")
        }
        guard data.isStoreLoaded, MacDemo.isRequested || dimeDefaults?.bool(forKey: MacOnboarding.doneKey) == true else {
            throw AgentToolError("Dime isn't set up on this Mac yet. Ask the user to open it.")
        }
        guard dimeDefaults?.data(forKey: MainCurrencyChangeManager.pendingPlanKey) == nil else {
            throw AgentToolError("Dime is changing its primary currency. Try again later.")
        }
        guard !request.changes.isEmpty else { throw AgentToolError("There is nothing to change.") }
        guard request.changes.count <= Self.mostAtOnce else { throw AgentToolError("At most \(Self.mostAtOnce) transactions can be changed at once.") }
        let lastHour = history.filter { $0.agentID == agent.id && $0.date > Date.now.addingTimeInterval(-3600) }.reduce(0) { $0 + $1.items.count }
        guard lastHour + request.changes.count <= Self.mostPerHour else {
            throw AgentToolError("An agent can change at most \(Self.mostPerHour) transactions an hour. Nothing was changed. Tell the user, and try again later.")
        }

        let items = request.action == .add ? try add(request.changes) : try edit(request.changes)
        return AgentHistoryEntry(id: request.id, agentID: agent.id, agent: agent.name, date: .now, action: request.action, items: items)
    }

    private func add(_ changes: [AgentChange]) throws -> [AgentHistoryEntry.Item] {
        let inserts = try changes.map { change -> () -> Transaction in
            guard let raw = change.amount else { throw AgentToolError("Each transaction needs an amount.") }
            let amount = try checked(amount: raw)
            let name = try checked(name: change.name ?? "")
            let date = try change.date.map(checked(date:)) ?? .now
            let account = try change.account.map(self.account(named:)) ?? .main
            let currency = try change.currency.map(checked(currency:)) ?? data.currencyForNewTransaction(in: account)
            let data = data
            switch change.type ?? "expense" {
            case "transfer":
                guard let other = change.to_account else { throw AgentToolError("A transfer needs to_account.") }
                let destination = try self.account(named: other)
                guard destination.key != account.key else { throw AgentToolError("A transfer needs two different accounts.") }
                guard change.category == nil else { throw AgentToolError("A transfer has no category.") }
                return { data.stageTransfer(from: account, to: destination, amount: amount, currencyCode: currency, date: date, note: name).outgoing }
            case "expense", "income":
                guard change.to_account == nil else { throw AgentToolError("Only a transfer has to_account.") }
                let income = change.type == "income"
                let category = try change.category.flatMap { try self.category(named: $0, income: income) }
                return {
                    data.insertTransaction(note: name, category: category, income: income, amount: amount, currencyCode: currency, account: account.account, date: date)
                }
            default:
                throw AgentToolError("type must be one of: expense, income, transfer.")
            }
        }

        let existing = context.insertedObjects
        let added = inserts.map { $0() }
        guard data.saveChanges() else {
            // Interest logged with a payment included.
            for object in context.insertedObjects.subtracting(existing) { context.delete(object) }
            throw AgentToolError("Dime couldn't save this. Nothing was added.")
        }
        return added.map { AgentHistoryEntry.Item(transaction: $0.id ?? UUID(), title: $0.displayTitle, detail: amountText($0), before: nil, version: $0.agentVersion) }
    }

    private func edit(_ changes: [AgentChange]) throws -> [AgentHistoryEntry.Item] {
        guard Set(changes.map(\.id)).count == changes.count else { throw AgentToolError("Each transaction can be in a request once.") }
        let edits = try changes.map { change -> (transaction: Transaction, apply: () -> Void) in
            guard let id = change.id, let version = change.version else { throw AgentToolError("Each change needs the id and version from search_transactions.") }
            guard let transaction = try self.transaction(id) else { throw AgentToolError("There is no transaction with the id \(id.uuidString). It may have been deleted.") }
            guard transaction.isEditableByAgents else { throw AgentToolError("Transfers, balance adjustments and repeating transactions can only be edited in Dime itself.") }
            guard transaction.agentVersion == version else {
                throw AgentToolError("\"\(transaction.displayTitle)\" changed since it was read. Search for it again first. Nothing was changed.")
            }
            guard change.type == nil, change.to_account == nil else { throw AgentToolError("An edit can't change the type.") }
            let name = try change.name.map(checked(name:))
            let amount = try change.amount.map(checked(amount:))
            let currency = try change.currency.map(checked(currency:))
            let date = try change.date.map(checked(date:))
            let account = try change.account.map(self.account(named:))
            let category = try change.category.map { try self.category(named: $0, income: transaction.income) }
            let data = data
            return (transaction, {
                if let name { transaction.note = name }
                if let amount { transaction.amount = amount }
                if let currency { transaction.currencyCode = currency }
                if let date { data.setDate(date, on: transaction) }
                if let account { transaction.account = account.account }
                if let category { transaction.category = category }
            })
        }

        let before = edits.map { (values: self.values($0.transaction), text: facts($0.transaction), snapshot: ObjectSnapshot($0.transaction)) }
        edits.forEach { $0.apply() }
        guard data.saveChanges() else {
            for (edit, before) in zip(edits, before) { before.snapshot.apply(to: edit.transaction, in: context) }
            throw AgentToolError("Dime couldn't save this. Nothing was changed.")
        }
        return zip(edits, before).map { edit, before -> AgentHistoryEntry.Item in
            let changed = zip(before.text, facts(edit.transaction)).filter { $0 != $1 }.map { "\($0.isolated) → \($1.isolated)" }
            return AgentHistoryEntry.Item(transaction: edit.transaction.id ?? UUID(), title: edit.transaction.displayTitle, detail: changed.joined(separator: ", "),
                         before: before.values, version: edit.transaction.agentVersion)
        }
    }

    // MARK: Checking

    private func checked(amount: Double) throws -> Double {
        guard amount.isFinite, amount > 0, amount < 1_000_000_000_000 else { throw AgentToolError("amount must be more than 0. Use type for the direction.") }
        return amount
    }

    private func checked(name: String) throws -> String {
        // One line of ordinary text: nothing hidden in a name can be passed on to whoever reads it next.
        let hidden = CharacterSet.controlCharacters.subtracting(CharacterSet(charactersIn: "\u{200C}\u{200D}"))
        guard name.count <= 200, name.rangeOfCharacter(from: hidden) == nil, name.rangeOfCharacter(from: .newlines) == nil else {
            throw AgentToolError("name must be one line of at most 200 characters.")
        }
        return name.trimmingCharacters(in: .whitespaces)
    }

    private func checked(currency: String) throws -> String {
        guard let code = Currency.knownCode(currency) else { throw AgentToolError("currency must be a code such as USD.") }
        return code
    }

    private func checked(date text: String) throws -> Date {
        guard let date = AgentTools.moment(text) else { throw AgentToolError("date must be such as 2026-03-31 or 2026-03-31 18:30.") }
        guard let oldest = Calendar.current.date(byAdding: .year, value: -50, to: .now), let latest = Calendar.current.date(byAdding: .year, value: 5, to: .now),
              (oldest ... latest).contains(date) else { throw AgentToolError("date is too far away.") }
        return date
    }

    private func account(named name: String) throws -> AccountChoice {
        let request = NSFetchRequest<Account>(entityName: "Account")
        let choices = [.main] + Account.sortedForDisplay(try context.fetch(request).filter { !$0.isGone && $0.closedAt == nil }).map(AccountChoice.account)
        let found = choices.filter { AgentTools.same($0.name, name) }
        guard !found.isEmpty else { throw AgentToolError("There is no open account called \"\(name)\". There are: \(choices.map(\.name).joined(separator: ", ")).") }
        guard found.count == 1 else { throw AgentToolError("More than one account is called \"\(name)\".") }
        return found[0]
    }

    /// Nil for "No Category".
    private func category(named name: String, income: Bool) throws -> Category? {
        if AgentTools.same(name, Uncategorised.name) || AgentTools.same(name, "No Category") { return nil }
        let choices = CategoryGroups.resolve(in: context).flattenedCategories.filter { $0.income == income }
        let found = choices.filter { AgentTools.same($0.wrappedName, name) }
        guard !found.isEmpty else {
            throw AgentToolError("There is no \(income ? "income" : "expense") category called \"\(name)\". There are: \(choices.map(\.wrappedName).joined(separator: ", ")).")
        }
        guard found.count == 1 else { throw AgentToolError("More than one category is called \"\(name)\".") }
        return found[0]
    }

    /// Nil when it's gone, or when sync left copies of it and it isn't clear which is meant.
    private func transaction(_ id: UUID) throws -> Transaction? {
        let request = NSFetchRequest<Transaction>(entityName: "Transaction")
        request.predicate = NSPredicate(format: "id == %@", id as CVarArg)
        let found = try context.fetch(request).filter { !$0.isGone }
        return found.count == 1 ? found[0] : nil
    }

    private func values(_ transaction: Transaction) -> AgentHistoryEntry.Values {
        .init(note: transaction.wrappedNote, amount: transaction.amount, currency: transaction.currencyCode, date: transaction.wrappedDate,
              category: transaction.category?.objectID.uriRepresentation(), account: transaction.account?.objectID.uriRepresentation())
    }

    private func amountText(_ transaction: Transaction) -> String {
        MoneyText.string(transaction.wrappedAmount, currencyCode: transaction.currencyCode ?? data.mainCurrency)
    }

    /// What the history shows of a transaction, always in this order.
    private func facts(_ transaction: Transaction) -> [String] {
        [transaction.displayTitle, amountText(transaction), transaction.wrappedDate.formatted(date: .abbreviated, time: .shortened),
         transaction.wrappedCategoryName, transaction.accountName]
    }

    // MARK: Undo

    /// Not once any of it was changed or deleted since: putting old values back would lose that.
    func canUndo(_ entry: AgentHistoryEntry) -> Bool {
        !entry.isUndone && entry.items.allSatisfy { item in (try? transaction(item.transaction))?.agentVersion == item.version }
    }

    func undo(_ entry: AgentHistoryEntry) {
        guard canUndo(entry), let index = history.firstIndex(where: { $0.id == entry.id }) else { return }
        for item in entry.items {
            guard let transaction = try? self.transaction(item.transaction) else { continue }
            guard let before = item.before else {
                data.deleteTransaction(transaction)
                continue
            }
            transaction.note = before.note
            transaction.amount = before.amount
            transaction.currencyCode = before.currency
            data.setDate(before.date, on: transaction)
            // One deleted since leaves it as the agent did.
            if before.category == nil { transaction.category = nil } else if let category: Category = object(before.category) { transaction.category = category }
            if before.account == nil { transaction.account = nil } else if let account: Account = object(before.account) { transaction.account = account }
        }
        if context.hasChanges, !data.saveChanges() { return }
        history[index].isUndone = true
        saveHistory()
    }

    private func object<Object: NSManagedObject>(_ uri: URL?) -> Object? {
        guard let uri, let id = data.container.persistentStoreCoordinator.managedObjectID(forURIRepresentation: uri),
              let object = try? context.existingObject(with: id), !object.isGone else { return nil }
        return object as? Object
    }

    private func saveHistory() {
        history = Array(history.prefix(Self.mostKept))
        guard let historyFile, let saved = try? JSONEncoder().encode(history) else { return }
        try? saved.write(to: historyFile, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: historyFile.path)
    }
}

extension String {
    /// Keeps its own reading direction, so "12.50 $ → 15.00 $" stays in order in Arabic and Hebrew, and nothing in a name an
    /// agent chose can reorder the words around it.
    var isolated: String { "\u{2068}\(self)\u{2069}" }
}
