//
//  StoreCheckView.swift
//  DimeMac
//
//  Shows whether the Mac app reaches the same data as the iPhone app. Run it signed with the team's
//  provisioning profile on a Mac that uses the same iCloud account as an iPhone with Dime.
//

import CoreData
import SwiftUI

struct StoreCheckView: View {
    @EnvironmentObject private var dataController: DataController
    @ObservedObject private var syncStatus = DataController.shared.syncStatus
    @Environment(\.managedObjectContext) private var context

    @State private var transactionCount: Int?
    @State private var accountCount: Int?
    @State private var refreshedAt = Date()

    private static let groupID = "group.com.rafaelsoh.dime"

    var body: some View {
        Form {
            Section("App group") {
                row("Group container", value: groupContainerURL?.path ?? "Not available", ok: groupContainerURL != nil)
                row("Store file", value: storeURL?.path ?? "Unknown", ok: storeIsInGroup)
                row("Shared settings", value: groupDefaults == nil ? "Not readable" : "Readable", ok: groupDefaults != nil)
            }

            Section("Store") {
                row("Status", value: storeStatus, ok: dataController.storeLoadFailure == nil && dataController.storeActivity == .ready)
                row("Transactions", value: transactionCount.map(String.init) ?? "-", ok: (transactionCount ?? 0) > 0)
                row("Accounts", value: accountCount.map(String.init) ?? "-", ok: accountCount != nil)
            }

            Section("iCloud") {
                row("Sync", value: syncSummary, ok: syncIsHealthy)
                row("Last synced", value: syncStatus.lastSynced.map { $0.formatted(date: .abbreviated, time: .standard) } ?? "Not yet", ok: syncStatus.lastSynced != nil)
                row("Main currency (iCloud settings)", value: NSUbiquitousKeyValueStore.default.string(forKey: "currency") ?? "Not set", ok: NSUbiquitousKeyValueStore.default.string(forKey: "currency") != nil)
                row("Main currency (this Mac)", value: groupDefaults?.string(forKey: "currency") ?? "Not set", ok: groupDefaults?.string(forKey: "currency") != nil)
            }

            Section {
                HStack {
                    Text("Checked \(refreshedAt.formatted(date: .omitted, time: .standard))")
                        .foregroundStyle(.secondary)
                    Spacer()
                    if dataController.storeLoadFailure != nil {
                        Button("Try Again") { dataController.retryLoadingStore() }
                    }
                    Button("Check Again") { refresh() }
                        .keyboardShortcut("r")
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Dime for Mac: store check")
        .onAppear(perform: refresh)
        .onChange(of: dataController.storeActivity) { _, _ in refresh() }
        .onReceive(NotificationCenter.default.publisher(for: .NSManagedObjectContextObjectsDidChange, object: context)) { _ in
            refresh()
        }
    }

    private func row(_ title: String, value: String, ok: Bool) -> some View {
        LabeledContent {
            HStack(spacing: 6) {
                Text(value)
                    .textSelection(.enabled)
                    .lineLimit(2)
                    .truncationMode(.middle)
                Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(ok ? .green : .orange)
            }
        } label: {
            Text(title)
        }
    }

    private var groupContainerURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: Self.groupID)
    }

    private var groupDefaults: UserDefaults? {
        UserDefaults(suiteName: Self.groupID)
    }

    private var storeURL: URL? {
        dataController.container.persistentStoreDescriptions.first?.url
    }

    /// DataController falls back to the app's own container when the group isn't available, which would leave the
    /// widget and the app on different stores. The check fails in that case.
    private var storeIsInGroup: Bool {
        guard let group = groupContainerURL?.standardizedFileURL.path, let store = storeURL?.standardizedFileURL.path else {
            return false
        }
        return store.hasPrefix(group)
    }

    private var storeStatus: String {
        if let failure = dataController.storeLoadFailure {
            return "Failed to open (\(failure.domain) \(failure.code))"
        }
        switch dataController.storeActivity {
        case .opening: return "Opening"
        case .updating: return "Updating to this version"
        case .ready: return "Open"
        }
    }

    private var syncSummary: String {
        switch syncStatus.summary {
        case .off: return "Off"
        case .waiting: return "Waiting"
        case .syncing: return "Syncing"
        case .upToDate: return "Up to date"
        case let .problem(problem): return problem.message
        }
    }

    private var syncIsHealthy: Bool {
        switch syncStatus.summary {
        case .syncing, .upToDate: return true
        default: return false
        }
    }

    private func refresh() {
        refreshedAt = Date()
        guard dataController.storeLoadFailure == nil, dataController.storeActivity == .ready else {
            transactionCount = nil
            accountCount = nil
            return
        }
        transactionCount = count("Transaction")
        accountCount = count("Account")
    }

    private func count(_ entity: String) -> Int? {
        guard context.persistentStoreCoordinator?.managedObjectModel.entitiesByName[entity] != nil else { return nil }
        return try? context.count(for: NSFetchRequest<NSFetchRequestResult>(entityName: entity))
    }
}
