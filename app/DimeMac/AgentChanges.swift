//
//  AgentChanges.swift
//  DimeMac
//
//  What an AI agent asks to change. The connector (AgentConnector.swift) never writes to the store: it leaves the
//  request in the app group's folder, and the Dime app checks it, saves it as if it had been typed here, so it syncs
//  as usual, and keeps it in a history with Undo. With Dime closed, the connector opens it in the background.
//
//  A few new or edited transactions are saved straight away. Anything else, such as deleting, many at once or a budget,
//  waits for the person's answer (see AgentQuestion.swift). AgentPlans.swift works out what each request would do.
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
    var repeats: String?
    var repeat_every: Int?
    var repeat_ends: String?
    // A budget: what it's for.
    var `for`: String?
    var period: String?
    var rollover: Bool?
    // A goal or a debt, by name.
    var new_name: String?
    var target: Double?
    var deadline: String?
    var monthly: Bool?
    var saved: Double?
    var owed: Double?
    var interest_rate: Double?
    var monthly_payment: Double?
}

struct AgentRequest: Codable {
    enum Action: String, Codable { case add, edit, delete, stop, setBudget, deleteBudget, setGoal, setDebt }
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

    static func failure(_ message: String) -> AgentAnswer { AgentAnswer(succeeded: false, message: message, ids: []) }
}

extension Transaction {
    /// Changes whenever something an agent can see of it does, here or on another device.
    var agentVersion: String {
        var parts = [wrappedNote, String(amount), currencyCode ?? "", String(wrappedDate.timeIntervalSinceReferenceDate), String(income),
                     category?.objectID.uriRepresentation().absoluteString ?? "", account?.objectID.uriRepresentation().absoluteString ?? "",
                     String(recurringType), String(recurringCoefficient), recurrenceEnd.map { String($0.timeIntervalSinceReferenceDate) } ?? ""]
        if let other = transferCounterpart, !other.isGone {
            parts += [String(other.amount), other.account?.objectID.uriRepresentation().absoluteString ?? ""]
        }
        return SHA256.hash(data: Data(parts.joined(separator: "\u{1F}").utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    /// Transfers, balance adjustments and repeating transactions touch more than themselves, so they're edited in Dime.
    var isEditableByAgents: Bool { isDeletableByAgents && !isTransfer }
    /// A transfer goes with its other side. A repeating one is stopped first, so it's clear what happens to the later ones.
    var isDeletableByAgents: Bool { id != nil && !isBalanceAdjustment && recurringType == 0 }
}

// MARK: The folder between the two

enum AgentMailbox {
    static let requestExtension = "request"
    static let answerExtension = "answer"
    /// There while Dime is asking the person.
    static let askingExtension = "asking"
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

    enum Outcome {
        case answered(AgentAnswer)
        /// Dime is asking the person. An agent waits only so long for one answer, so it's told to look again.
        case waiting
    }

    /// The connector's side, not on the main thread: leaves a request for the app and waits for its answer.
    static func send(_ request: AgentRequest, by agent: ConnectedAgent) throws -> Outcome {
        guard let folder else { throw AgentToolError("Dime couldn't find its data on this Mac.") }
        let question = file(request.id, requestExtension, in: folder)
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

        if let outcome = wait(45, for: request.id, in: folder) { return outcome }
        // Taking the request back works only if the app hasn't taken it already.
        if (try? FileManager.default.removeItem(at: question)) != nil {
            throw AgentToolError("Dime didn't answer, so nothing was changed. Ask the user to open Dime on this Mac, then try again.")
        }
        if let outcome = wait(10, for: request.id, in: folder) { return outcome }
        throw AgentToolError("Dime didn't say whether this was saved. Look for it before trying again, so it isn't done twice.")
    }

    /// Waits again for one the person was being asked about.
    static func check(_ id: UUID) throws -> Outcome {
        guard let folder else { throw AgentToolError("Dime couldn't find its data on this Mac.") }
        if isAppOpen(in: folder), let outcome = wait(45, for: id, in: folder) { return outcome }
        if let answer = read(id, in: folder) { return .answered(answer) }
        try? FileManager.default.removeItem(at: file(id, askingExtension, in: folder))
        throw AgentToolError(closedMeanwhile)
    }

    static let closedMeanwhile = "Dime was closed before the user answered. Look whether it was done before asking again."

    private static func read(_ id: UUID, in folder: URL) -> AgentAnswer? {
        let answer = file(id, answerExtension, in: folder)
        guard let data = try? Data(contentsOf: answer) else { return nil }
        try? FileManager.default.removeItem(at: answer)
        return try? JSONDecoder().decode(AgentAnswer.self, from: data)
    }

    private static func wait(_ seconds: TimeInterval, for id: UUID, in folder: URL) -> Outcome? {
        let end = Date.now.addingTimeInterval(seconds)
        while Date.now < end {
            if let answer = read(id, in: folder) { return .answered(answer) }
            Thread.sleep(forTimeInterval: 0.1)
        }
        // The answer is written before this goes, so look for that once more.
        if FileManager.default.fileExists(atPath: file(id, askingExtension, in: folder).path) { return .waiting }
        return read(id, in: folder).map(Outcome.answered)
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
        /// What changed, "4.50 → 5.00", for an edit. Otherwise what else there is to say of it.
        let detail: String
        let look: AgentLook
        /// Nil for one that was added.
        let before: Values?
        /// How it was left, to tell whether it changed since.
        let version: String
        /// For anything but a transaction added or edited: every object it touched.
        var kept: [KeptObject]?
        var isUndone: Bool?
    }

    let id: UUID
    let agentID: UUID
    let agent: String
    let date: Date
    let action: AgentRequest.Action
    var items: [Item]
    /// The category all of them were moved to, when that's all that changed.
    var movedTo: String?
    /// The person said yes to it, so it doesn't count towards what an agent may do on its own.
    var isApproved: Bool?
    var isUndone: Bool { items.allSatisfy { $0.isUndone == true } }
}

// MARK: The app's side

@MainActor
final class AgentChanges: ObservableObject {
    static let shared = AgentChanges(data: .shared)

    /// More than this at once, or in an hour, and the person is asked.
    static let mostAtOnce = 10
    static let mostPerHour = 50
    /// Never more than this in one request.
    static let mostInRequest = 200
    /// An agent that works on its own can make many small changes, so there's room for them.
    private static let mostKept = 2000
    private static let mostItemsKept = 10000

    @Published private(set) var history: [AgentHistoryEntry] = []
    /// What the person is being asked, oldest first. One is shown at a time.
    @Published private(set) var questions: [AgentQuestion] = []
    /// When each agent was last told no.
    private var declined: [UUID: [Date]] = [:]

    let data: DataController
    var context: NSManagedObjectContext { data.container.viewContext }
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
        for file in Self.files(in: folder) {
            if file.pathExtension == AgentMailbox.askingExtension {
                // Asked by a Dime that has closed since.
                if let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent) { write(.failure(AgentMailbox.closedMeanwhile), to: id, in: folder) }
            } else if file.pathExtension != "lock", Self.age(of: file) > 3600 {
                try? FileManager.default.removeItem(at: file)
            }
        }

        let descriptor = Darwin.open(folder.path, O_EVTONLY)
        guard descriptor >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: .write, queue: .main)
        source.setEventHandler { MainActor.assumeIsolated { AgentChanges.shared.takeRequests() } }
        source.setCancelHandler { Darwin.close(descriptor) }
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
        do {
            write(try carryOut(request, from: agent), to: request.id, in: folder)
        } catch let question as AgentQuestion {
            do {
                try ask(question)
                try? Data().write(to: AgentMailbox.file(request.id, AgentMailbox.askingExtension, in: folder))
            } catch {
                write(Self.failure(error), to: request.id, in: folder)
            }
        } catch {
            write(Self.failure(error), to: request.id, in: folder)
        }
    }

    private func write(_ answer: AgentAnswer, to id: UUID, in folder: URL) {
        try? JSONEncoder().encode(answer).write(to: AgentMailbox.file(id, AgentMailbox.answerExtension, in: folder), options: .atomic)
        try? FileManager.default.removeItem(at: AgentMailbox.file(id, AgentMailbox.askingExtension, in: folder))
    }

    private static func failure(_ error: Error) -> AgentAnswer {
        .failure((error as? AgentToolError)?.message ?? "Dime couldn't save this. Nothing was changed.")
    }

    // MARK: Asking

    private func ask(_ question: AgentQuestion) throws {
        let recently = (declined[question.agent.id] ?? []).filter { $0.timeIntervalSinceNow > -600 }
        guard recently.count < 3 else { throw AgentToolError("The user said no several times. Don't ask again unless they tell you to.") }
        guard questions.filter({ $0.agent.id == question.agent.id }).count < 3 else {
            throw AgentToolError("Dime is already asking the user about other changes. Wait for those first.")
        }
        questions.append(question)
        AgentQuestionPanel.shared.show()
        DispatchQueue.main.asyncAfter(deadline: .now() + AgentQuestion.lifetime) { [weak self] in
            self?.close(question, with: .failure("The user didn't answer in time. Nothing was changed."))
        }
    }

    /// The person's answer.
    func answer(_ question: AgentQuestion, isAllowed: Bool) {
        guard questions.contains(where: { $0.id == question.id }) else { return }
        guard isAllowed else {
            declined[question.agent.id, default: []].append(.now)
            return close(question, with: .failure("The user said no. Nothing was changed."))
        }
        do {
            // Removed, or made read only, while this was on screen.
            guard let agent = AgentAccess.agents.first(where: { $0.id == question.agent.id && $0.keyHash == question.agent.keyHash }) else {
                throw AgentToolError("This agent doesn't have access to Dime any more. Nothing was changed.")
            }
            close(question, with: try carryOut(question.request, from: agent, approving: question))
        } catch {
            close(question, with: Self.failure(error))
        }
    }

    /// Yes to this, and to whatever else this agent is asking or will ask.
    func alwaysAllow(_ question: AgentQuestion) {
        AgentAccess.setLevel(.full, for: question.agent)
        for other in questions where other.agent.id == question.agent.id { answer(other, isAllowed: true) }
    }

    private func close(_ question: AgentQuestion, with answer: AgentAnswer) {
        guard let index = questions.firstIndex(where: { $0.id == question.id }) else { return }
        questions.remove(at: index)
        if questions.isEmpty { AgentQuestionPanel.shared.hide() }
        if !MacDemo.isRequested, let folder = AgentMailbox.folder { write(answer, to: question.id, in: folder) }
    }

    /// The demo's connector has no windows to ask in: `-demoAnswer yes` says yes to everything, over made-up data.
    func answerInDemo(_ request: AgentRequest, from agent: ConnectedAgent) -> AgentAnswer {
        do {
            return try carryOut(request, from: agent)
        } catch let question as AgentQuestion {
            guard UserDefaults.standard.string(forKey: "demoAnswer") == "yes" || CommandLine.arguments.contains("-demoAgents") else {
                return .failure("The user said no. Nothing was changed.")
            }
            do { return try carryOut(request, from: agent, approving: question) } catch { return Self.failure(error) }
        } catch {
            return Self.failure(error)
        }
    }

    #if DEBUG
    /// `-demoAgents` (with `-macDemo`) fills Settings > Agents with three agents and what one of them changed: many at
    /// once, an edit, a goal that was undone, and one the person changed since.
    func fillDemo() {
        guard MacDemo.isRequested, CommandLine.arguments.contains("-demoAgents"), history.isEmpty,
              let agent = AgentAccess.agents.first(where: { $0.canWrite == true }) else { return }
        func ask(_ action: AgentRequest.Action, _ changes: [AgentChange]) -> [UUID] {
            answerInDemo(AgentRequest(id: UUID(), made: .now, action: action, changes: changes), from: agent).ids
        }
        let shops = ["Whole Foods", "Trader Joe’s", "Farmers market", "Costco", "Corner shop", "Bakery", "Cheese stall"]
        let made: [AgentChange] = (0 ..< 128).map { (index: Int) -> AgentChange in
            let ago = TimeInterval(index / 2 + 1) * -86400
            let day: String = Date.now.addingTimeInterval(ago).formatted(.iso8601.year().month().day())
            let amount: Double = Double(index * 37 % 90) + 6.4
            return AgentChange(name: shops[index % shops.count], amount: amount, date: day, category: "Shopping")
        }
        let imported = ask(.add, made)
        let moved: [AgentChange] = imported.prefix(42).compactMap { (id: UUID) -> AgentChange? in
            guard let found = try? self.transaction(id) else { return nil }
            return AgentChange(id: id, version: found.agentVersion, category: "Groceries")
        }
        _ = ask(.edit, moved)
        let changed = ask(.add, [AgentChange(name: "Ferry tickets", amount: 18, category: "Transport")])
        if let id = changed.first, let transaction = try? transaction(id) {
            transaction.amount = 21
            data.save()
        }
        _ = ask(.setGoal, [AgentChange(name: "New bike", target: 900)])
        if let entry = history.first { undo(entry) }
        _ = ask(.setBudget, [AgentChange(amount: 450, for: "Food")])
        let added = ask(.add, [AgentChange(name: "Book shop", amount: 12.5, category: "Shopping")])
        if let id = added.first, let version = (try? transaction(id))?.agentVersion {
            _ = ask(.edit, [AgentChange(id: id, version: version, name: "Second-hand books", amount: 15)])
        }
        if CommandLine.arguments.contains("-demoQuestion") {
            // As when an agent opened Dime, which then stays hidden behind the question.
            NSApp.hide(nil)
            let request = NSFetchRequest<Transaction>(entityName: "Transaction")
            request.sortDescriptors = [NSSortDescriptor(key: "date", ascending: false)]
            let some = ((try? context.fetch(request)) ?? []).filter { $0.isDeletableByAgents && !$0.isTransfer }.prefix(128)
            let changes = some.map { AgentChange(id: $0.id, version: $0.agentVersion) }
            do {
                _ = try carryOut(AgentRequest(id: UUID(), made: .now, action: .delete, changes: changes), from: agent)
            } catch let question as AgentQuestion { try? self.ask(question) } catch { print("DEMO QUESTION failed: \(error)") }
        }
        print("DEMO AGENTS: \(history.map { "\($0.action) \($0.items.count) undone \($0.isUndone) can undo \(canUndo($0))" })")
        fflush(stdout)
    }
    #endif

    // MARK: Carrying out

    /// Everything is checked before anything changes, and saved at once: all of a request happens, or none of it.
    /// Throws an `AgentQuestion` for what needs the person's yes, and with that yes does exactly what they saw.
    private func carryOut(_ request: AgentRequest, from agent: ConnectedAgent, approving question: AgentQuestion? = nil) throws -> AgentAnswer {
        guard agent.canWrite == true else {
            throw AgentToolError("The user lets this agent read Dime, not change it. They can change that in Dime, in Settings, under Agents.")
        }
        guard data.isStoreLoaded, MacDemo.isRequested || dimeDefaults?.bool(forKey: MacOnboarding.doneKey) == true else {
            throw AgentToolError("Dime isn't set up on this Mac yet. Ask the user to open it.")
        }
        guard dimeDefaults?.data(forKey: MainCurrencyChangeManager.pendingPlanKey) == nil else {
            throw AgentToolError("Dime is changing its primary currency. Try again later.")
        }
        guard !request.changes.isEmpty else { throw AgentToolError("There is nothing to change.") }
        guard request.changes.count <= Self.mostInRequest else { throw AgentToolError("At most \(Self.mostInRequest) transactions can be changed at once.") }

        let plan = try plan(request)
        let lastHour = history.filter { $0.agentID == agent.id && $0.isApproved != true && $0.date > Date.now.addingTimeInterval(-3600) }.reduce(0) { $0 + $1.items.count }
        let needsAnswer = agent.level != .full && (plan.needsAnswer || plan.rows.count > Self.mostAtOnce || lastHour + plan.rows.count > Self.mostPerHour)
        if let question {
            guard question.rows == plan.rows else { throw AgentToolError("Something changed while the user was being asked. Nothing was changed. Read it again first.") }
        } else if needsAnswer {
            throw AgentQuestion(request: request, agent: agent, rows: plan.rows)
        }

        let items = try plan.apply()
        history.insert(AgentHistoryEntry(id: request.id, agentID: agent.id, agent: agent.name, date: .now, action: request.action, items: items, movedTo: plan.movedTo,
                                         isApproved: question != nil), at: 0)
        saveHistory()
        return AgentAnswer(succeeded: true, message: "", ids: items.map(\.transaction))
    }

    // MARK: Checking

    func checked(amount: Double) throws -> Double {
        guard amount.isFinite, amount > 0, amount < 1_000_000_000_000 else { throw AgentToolError("amount must be more than 0. Use type for the direction.") }
        return amount
    }

    func checked(name: String) throws -> String {
        // One line of ordinary text: nothing hidden in a name can be passed on to whoever reads it next.
        let hidden = CharacterSet.controlCharacters.subtracting(CharacterSet(charactersIn: "\u{200C}\u{200D}"))
        guard name.count <= 200, name.rangeOfCharacter(from: hidden) == nil, name.rangeOfCharacter(from: .newlines) == nil else {
            throw AgentToolError("name must be one line of at most 200 characters.")
        }
        return name.trimmingCharacters(in: .whitespaces)
    }

    func checked(currency: String) throws -> String {
        guard let code = Currency.knownCode(currency) else { throw AgentToolError("currency must be a code such as USD.") }
        return code
    }

    /// `now` is when the request was made, so the plan is the same when it's worked out again after a yes.
    func checked(date text: String, now: Date = .now) throws -> Date {
        guard let date = AgentTools.moment(text, now: now) else { throw AgentToolError("date must be such as 2026-03-31 or 2026-03-31 18:30.") }
        guard let oldest = Calendar.current.date(byAdding: .year, value: -50, to: .now), let latest = Calendar.current.date(byAdding: .year, value: 5, to: .now),
              (oldest ... latest).contains(date) else { throw AgentToolError("date is too far away.") }
        return date
    }

    func account(named name: String) throws -> AccountChoice {
        let request = NSFetchRequest<Account>(entityName: "Account")
        let choices = [.main] + Account.sortedForDisplay(try context.fetch(request).filter { !$0.isGone && $0.closedAt == nil }).map(AccountChoice.account)
        let found = choices.filter { AgentTools.same($0.name, name) }
        guard !found.isEmpty else { throw AgentToolError("There is no open account called \"\(name)\". There are: \(choices.map(\.name).joined(separator: ", ")).") }
        guard found.count == 1 else { throw AgentToolError("More than one account is called \"\(name)\".") }
        return found[0]
    }

    /// Nil for "No Category".
    func category(named name: String, income: Bool) throws -> Category? {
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
    func transaction(_ id: UUID) throws -> Transaction? {
        let request = NSFetchRequest<Transaction>(entityName: "Transaction")
        request.predicate = NSPredicate(format: "id == %@", id as CVarArg)
        let found = try context.fetch(request).filter { !$0.isGone }
        return found.count == 1 ? found[0] : nil
    }

    func values(_ transaction: Transaction) -> AgentHistoryEntry.Values {
        .init(note: transaction.wrappedNote, amount: transaction.amount, currency: transaction.currencyCode, date: transaction.wrappedDate,
              category: transaction.category?.objectID.uriRepresentation(), account: transaction.account?.objectID.uriRepresentation())
    }

    func amountText(_ transaction: Transaction) -> String {
        MoneyText.string(transaction.wrappedAmount, currencyCode: transaction.currencyCode ?? data.mainCurrency)
    }

    /// What the history shows of a transaction, always in this order.
    func facts(_ transaction: Transaction) -> [String] {
        [transaction.displayTitle, amountText(transaction), transaction.wrappedDate.formatted(date: .abbreviated, time: .shortened),
         transaction.wrappedCategoryName, transaction.accountName]
    }

    // MARK: Undo

    /// Not once it was changed or deleted since: putting old values back would lose that.
    func canUndo(_ item: AgentHistoryEntry.Item) -> Bool {
        item.isUndone != true && (item.kept.map { $0.allSatisfy(canPutBack) } ?? ((try? transaction(item.transaction))?.agentVersion == item.version))
    }

    func canUndo(_ entry: AgentHistoryEntry) -> Bool { entry.items.contains(where: canUndo) }

    /// All of a request that can be, or one thing in it. What changed since stays as it is now.
    func undo(_ entry: AgentHistoryEntry, only index: Int? = nil) {
        guard let place = history.firstIndex(where: { $0.id == entry.id }) else { return }
        let undone = history[place].items.indices.filter { (index == nil || index == $0) && canUndo(history[place].items[$0]) }
        guard !undone.isEmpty else { return }
        undone.forEach { takeBack(history[place].items[$0]) }
        if context.hasChanges, !data.saveChanges() { return context.rollback() }
        undone.forEach { history[place].items[$0].isUndone = true }
        saveHistory()
    }

    /// Doesn't save.
    private func takeBack(_ item: AgentHistoryEntry.Item) {
        if let kept = item.kept { return kept.forEach(putBack) }
        guard let transaction = try? self.transaction(item.transaction) else { return }
        guard let before = item.before else { return delete(transaction) }
        transaction.note = before.note
        transaction.amount = before.amount
        transaction.currencyCode = before.currency
        data.setDate(before.date, on: transaction)
        // One deleted since leaves it as the agent did.
        if before.category == nil { transaction.category = nil } else if let category: Category = object(before.category) { transaction.category = category }
        if before.account == nil { transaction.account = nil } else if let account: Account = object(before.account) { transaction.account = account }
    }

    /// With its other side and the interest logged with it, for a transfer. Doesn't save.
    private func delete(_ transaction: Transaction) {
        for part in parts(of: transaction) { context.delete(part) }
    }

    func parts(of transaction: Transaction) -> [Transaction] {
        guard transaction.isTransfer else { return [transaction] }
        return ([transaction, transaction.transferCounterpart].compactMap { $0 } + (transaction.transferID.map(data.interestCharges(forTransfer:)) ?? [])).filter { !$0.isGone }
    }

    func object<Object: NSManagedObject>(_ uri: URL?) -> Object? {
        guard let uri, let id = data.container.persistentStoreCoordinator.managedObjectID(forURIRepresentation: uri),
              let object = try? context.existingObject(with: id), !object.isGone else { return nil }
        return object as? Object
    }

    private func saveHistory() {
        var items = 0
        history = Array(history.prefix(Self.mostKept).prefix { entry in
            items += entry.items.count
            return items <= Self.mostItemsKept
        })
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
