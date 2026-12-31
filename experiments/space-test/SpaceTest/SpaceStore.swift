import CloudKit
import Combine
import CoreData
import UIKit

@MainActor
final class SpaceStore: ObservableObject {
    static let shared = SpaceStore()
    /// Not Dime's container, so nothing here can reach anyone's real data.
    static let containerID = "iCloud.com.rafaelsoh.dime.spaces"

    private static let signedIn = "Signed in"

    struct LogLine: Identifiable {
        let id = UUID()
        let date = Date()
        let text: String
        let isError: Bool
    }

    @Published private(set) var space: Space?
    @Published private(set) var entries: [Entry] = []
    @Published private(set) var share: CKShare?
    @Published private(set) var inShare = 0
    @Published private(set) var account = "Checking…"
    @Published private(set) var busy: String?
    @Published private(set) var log: [LogLine] = []
    /// When this phone first saw the other phone's receipt, by entry id. Timed on one clock, so the two phones'
    /// clocks don't have to agree.
    @Published private(set) var confirmed: [String: Date] = [:]

    let container: NSPersistentCloudKitContainer
    let cloudContainer = CKContainer(identifier: SpaceStore.containerID)
    /// Tells the two phones' entries apart. Random, made on first launch.
    let myID: String

    private var privateStore: NSPersistentStore?
    private var sharedStore: NSPersistentStore?
    private var subscriptions: Set<AnyCancellable> = []
    private var context: NSManagedObjectContext { container.viewContext }

    var isSignedIn: Bool { account == Self.signedIn }
    var isGuest: Bool { space != nil && space?.objectID.persistentStore == sharedStore }
    var role: String { space == nil ? "No space" : isGuest ? "Guest" : "Owner" }
    var sent: [Entry] { entries.filter { $0.authorID == myID } }
    var received: [Entry] { entries.filter { $0.authorID != myID } }
    var confirmedCount: Int { sent.filter { roundTrip($0) != nil }.count }
    var slowest: TimeInterval? { sent.compactMap(roundTrip).max() }
    var total: Double { entries.reduce(0) { $0 + $1.amount } }

    private init() {
        let defaults = UserDefaults.standard
        myID = defaults.string(forKey: "myID") ?? UUID().uuidString
        defaults.set(myID, forKey: "myID")
        confirmed = defaults.dictionary(forKey: "confirmed") as? [String: Date] ?? [:]

        container = NSPersistentCloudKitContainer(name: "SpaceTest", managedObjectModel: Model.shared)
        let folder = NSPersistentContainer.defaultDirectoryURL()
        container.persistentStoreDescriptions = [
            Self.description(folder.appendingPathComponent("private.sqlite"), .private),
            Self.description(folder.appendingPathComponent("shared.sqlite"), .shared),
        ]
        container.loadPersistentStores { [weak self] description, error in
            // Stores load synchronously by default, so this runs before init returns, on the main thread.
            MainActor.assumeIsolated {
                self?.storeLoaded(description, error)
            }
        }
        context.automaticallyMergesChangesFromParent = true
        context.mergePolicy = NSMergeByPropertyObjectTrumpMergePolicy

        observe()
        refresh()
        Task { await checkAccount() }
    }

    private static func description(_ url: URL, _ scope: CKDatabase.Scope) -> NSPersistentStoreDescription {
        let description = NSPersistentStoreDescription(url: url)
        description.setOption(true as NSNumber, forKey: NSPersistentHistoryTrackingKey)
        description.setOption(true as NSNumber, forKey: NSPersistentStoreRemoteChangeNotificationPostOptionKey)
        let options = NSPersistentCloudKitContainerOptions(containerIdentifier: containerID)
        options.databaseScope = scope
        description.cloudKitContainerOptions = options
        return description
    }

    private func storeLoaded(_ description: NSPersistentStoreDescription, _ error: Error?) {
        let isShared = description.cloudKitContainerOptions?.databaseScope == .shared
        if let error {
            note("Couldn't open the \(isShared ? "shared" : "private") store: \(error)", isError: true)
            return
        }
        guard let url = description.url,
              let store = container.persistentStoreCoordinator.persistentStore(for: url) else { return }
        if isShared {
            sharedStore = store
        } else {
            privateStore = store
        }
    }

    private func observe() {
        let center = NotificationCenter.default
        center.publisher(for: NSPersistentCloudKitContainer.eventChangedNotification, object: container)
            .compactMap {
                $0.userInfo?[NSPersistentCloudKitContainer.eventNotificationUserInfoKey]
                    as? NSPersistentCloudKitContainer.Event
            }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.noteEvent($0) }
            .store(in: &subscriptions)

        center.publisher(for: .NSPersistentStoreRemoteChange, object: container.persistentStoreCoordinator)
            .map { _ in () }
            .merge(with: center.publisher(for: UIApplication.didBecomeActiveNotification).map { _ in () })
            .debounce(for: .milliseconds(400), scheduler: DispatchQueue.main)
            .sink { [weak self] in self?.refresh() }
            .store(in: &subscriptions)

        center.publisher(for: .CKAccountChanged)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in Task { await self?.checkAccount() } }
            .store(in: &subscriptions)
    }

    private func noteEvent(_ event: NSPersistentCloudKitContainer.Event) {
        guard let end = event.endDate else { return }
        let kind = switch event.type {
        case .setup: "Setup"
        case .import: "Receive"
        case .export: "Send"
        @unknown default: "Sync"
        }
        let store = event.storeIdentifier == sharedStore?.identifier ? "shared" : "private"
        let seconds = String(format: "%.1f s", end.timeIntervalSince(event.startDate))
        if let error = event.error {
            note("\(kind), \(store): failed after \(seconds). \(Self.describe(error))", isError: true)
        } else {
            note("\(kind), \(store): \(event.succeeded ? "OK" : "failed"), \(seconds)", isError: !event.succeeded)
        }
        refresh()
    }

    /// CloudKit hides the useful part of a failure one level down, so list each record's own error too.
    private static func describe(_ error: Error) -> String {
        let main = error as NSError
        var text = "\(main.domain) \(main.code): \(main.localizedDescription)"
        let partial = (error as? CKError)?.partialErrorsByItemID ?? [:]
        for case let item as NSError in partial.values.prefix(3) {
            text += "\n  \(item.domain) \(item.code): \(item.localizedDescription)"
        }
        return text
    }

    private func note(_ text: String, isError: Bool = false) {
        log.insert(LogLine(text: text, isError: isError), at: 0)
        if log.count > 300 { log.removeLast(log.count - 300) }
    }

    func checkAccount() async {
        do {
            account = switch try await cloudContainer.accountStatus() {
            case .available: Self.signedIn
            case .noAccount: "Not signed in to iCloud"
            case .restricted: "Restricted"
            case .temporarilyUnavailable: "Temporarily unavailable"
            case .couldNotDetermine: "Unknown"
            @unknown default: "Unknown"
            }
        } catch {
            account = "Unknown"
            note("Account check: \(Self.describe(error))", isError: true)
        }
    }

    // MARK: Reading

    func roundTrip(_ entry: Entry) -> TimeInterval? {
        guard let id = entry.id?.uuidString, let seen = confirmed[id], let sentAt = entry.createdAt else { return nil }
        return seen.timeIntervalSince(sentAt)
    }

    func refresh() {
        // A joined space wins over one made on this phone, so a guest who also tapped Create still tests the join.
        space = newestSpace(in: sharedStore) ?? newestSpace(in: privateStore)
        guard let space else {
            entries = []
            share = nil
            inShare = 0
            return
        }

        let request = NSFetchRequest<Entry>(entityName: "Entry")
        request.predicate = NSPredicate(format: "space == %@", space)
        request.sortDescriptors = [NSSortDescriptor(key: "createdAt", ascending: false)]
        do {
            entries = try context.fetch(request)
            let shares = try container.fetchShares(matching: [space.objectID] + entries.map(\.objectID))
            share = shares[space.objectID]
            inShare = entries.filter { shares[$0.objectID] != nil }.count
        } catch {
            note("Reading: \(Self.describe(error))", isError: true)
        }

        // Tell the other phone what arrived. This edits a record the other person made, which is the thing in doubt.
        let new = received.filter { $0.receivedAt == nil }
        if !new.isEmpty {
            new.forEach { $0.receivedAt = Date() }
            save()
        }

        let back = sent.filter { $0.receivedAt != nil }.compactMap { $0.id?.uuidString }.filter { confirmed[$0] == nil }
        if !back.isEmpty {
            back.forEach { confirmed[$0] = Date() }
            UserDefaults.standard.set(confirmed, forKey: "confirmed")
        }
    }

    private func newestSpace(in store: NSPersistentStore?) -> Space? {
        guard let store else { return nil }
        let request = NSFetchRequest<Space>(entityName: "Space")
        request.affectedStores = [store]
        request.sortDescriptors = [NSSortDescriptor(key: "createdAt", ascending: false)]
        request.fetchLimit = 1
        return try? context.fetch(request).first
    }

    // MARK: Writing

    func createSpace(preparingICloud: Bool = true) async {
        guard let privateStore else { return }
        busy = "Setting up iCloud. This can take a minute."
        defer { busy = nil }

        // Creates every record type and field up front, so a guest is never the first to write one.
        // Development environment only. Never finishes without an iCloud account.
        if preparingICloud, !UserDefaults.standard.bool(forKey: "schemaReady") {
            let container = container
            do {
                try await Task.detached { try container.initializeCloudKitSchema(options: []) }.value
                UserDefaults.standard.set(true, forKey: "schemaReady")
                note("iCloud record types created")
            } catch {
                note("Creating record types: \(Self.describe(error))", isError: true)
            }
        }

        let space = Space(context: context)
        context.assign(space, to: privateStore)
        space.name = "Home"
        space.createdAt = Date()
        save()
        refresh()
    }

    func send(_ count: Int) {
        guard let space, let store = space.objectID.persistentStore else { return }
        let category = myCategory(in: space, store: store)
        let first = (sent.map(\.number).max() ?? 0) + 1
        for number in first ..< first + Int64(count) {
            let entry = Entry(context: context)
            context.assign(entry, to: store)
            entry.id = UUID()
            entry.number = number
            entry.amount = Double(Int.random(in: 100 ... 5000)) / 100
            entry.authorID = myID
            entry.createdAt = Date()
            entry.space = space
            entry.category = category
        }
        save()
        refresh()
    }

    private func myCategory(in space: Space, store: NSPersistentStore) -> SpendCategory {
        let request = NSFetchRequest<SpendCategory>(entityName: "SpendCategory")
        request.predicate = NSPredicate(format: "space == %@ AND authorID == %@", space, myID)
        if let existing = try? context.fetch(request).first { return existing }
        let category = SpendCategory(context: context)
        context.assign(category, to: store)
        category.name = isGuest ? "Guest’s category" : "Owner’s category"
        category.authorID = myID
        category.space = space
        return category
    }

    func addOneDollar(to entry: Entry) {
        entry.amount += 1
        save()
        refresh()
    }

    func delete(_ entry: Entry) {
        context.delete(entry)
        save()
        refresh()
    }

    private func save() {
        guard context.hasChanges else { return }
        do {
            try context.save()
        } catch {
            note("Saving: \(Self.describe(error))", isError: true)
            context.rollback()
        }
    }

    // MARK: Sharing

    func shareForInviting() async -> CKShare? {
        guard let space else { return nil }
        if let share { return share }
        busy = "Preparing the invite"
        defer { busy = nil }
        do {
            let (_, share, _) = try await container.share([space], to: nil)
            share[CKShare.SystemFieldKey.title] = space.name
            share.publicPermission = .none
            if let privateStore {
                try await container.persistUpdatedShare(share, in: privateStore)
            }
            note("Share created")
            refresh()
            return share
        } catch {
            note("Creating the share: \(Self.describe(error))", isError: true)
            return nil
        }
    }

    func accept(_ metadata: CKShare.Metadata) {
        guard let sharedStore else { return }
        busy = "Joining"
        Task {
            defer { busy = nil }
            do {
                _ = try await container.acceptShareInvitations(from: [metadata], into: sharedStore)
                note("Invite accepted")
            } catch {
                note("Joining: \(Self.describe(error))", isError: true)
            }
            refresh()
        }
    }

    func noteSharing(_ text: String, error: Error? = nil) {
        note(error.map { "\(text): \(Self.describe($0))" } ?? text, isError: error != nil)
        refresh()
    }

    // MARK: Report

    var report: String {
        let device = UIDevice.current
        let mine = share?.currentUserParticipant
        var lines = [
            "Dime space test, \(role)",
            "\(device.model), \(device.systemName) \(device.systemVersion). iCloud: \(account)",
            "Sent \(sent.count), confirmed \(confirmedCount), received \(received.count)",
            "Slowest confirmation: \(slowest.map(Self.seconds) ?? "none")",
            "Entries \(entries.count), total \(total.formatted(.number.precision(.fractionLength(2))))",
            "In the share \(inShare) of \(entries.count), missing a category \(entries.filter { $0.category == nil }.count)",
        ]
        if let share {
            lines.append("People \(share.participants.count), can edit: \(mine?.permission == .readWrite ? "yes" : "no")")
        }
        if let space {
            lines.append("Core Data allows edits: \(container.canUpdateRecord(forManagedObjectWith: space.objectID) ? "yes" : "no")")
        }
        lines.append("")
        lines += log.map { "\($0.date.formatted(date: .omitted, time: .standard))  \($0.text)" }
        return lines.joined(separator: "\n")
    }

    static func seconds(_ interval: TimeInterval) -> String {
        Duration.seconds(interval).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .narrow))
    }
}
