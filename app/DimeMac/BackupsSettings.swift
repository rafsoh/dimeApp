//
//  BackupsSettings.swift
//  DimeMac
//
//  Backups on this Mac: the list in Settings, and writing them as the app is used. All of the reading, writing and restoring is the iPhone's own BackupManager.
//

import SwiftUI

// MARK: - Settings

struct BackupRows: View {
    @ObservedObject private var manager = BackupManager.shared
    @ObservedObject private var status = DataController.shared.syncStatus
    @State private var confirming: BackupSummary?
    @State private var result: Message?
    @State private var showsAll = false

    private struct Message: Identifiable {
        let id = UUID()
        let title: String
        let text: String
    }

    /// How many backups show before "Show All".
    private static let shortCount = 4

    var body: some View {
        let backups = manager.backups
        SettingsGroup(title: String(localized: "Backups")) {
            SettingsRow(title: String(localized: "Back up now"), detail: detail) {
                Button("Back Up Now") {
                    manager.backUpNow { succeeded in
                        // Running out of space is said in the row.
                        if !succeeded, manager.lastStorageFailure == nil { result = Self.failed }
                    }
                }
                .buttonStyle(SecondaryButtonStyle())
                .disabled(manager.isWorking)
            }
            ForEach(showsAll ? backups : Array(backups.prefix(Self.shortCount))) { backup in
                SettingsRow(title: backup.createdAt.formatted(date: .abbreviated, time: .shortened),
                            detail: String(localized: "\(backup.transactionCount) transactions")) {
                    Button("Restore…") { confirming = backup }
                        .buttonStyle(SecondaryButtonStyle())
                        .disabled(manager.isWorking)
                }
            }
            if backups.count > Self.shortCount {
                HStack {
                    Spacer()
                    Button(showsAll ? String(localized: "Show Fewer") : String(localized: "Show All \(backups.count)")) { showsAll.toggle() }
                        .buttonStyle(SecondaryButtonStyle())
                }
                .frame(minHeight: DM.row)
            }
        }
        .onAppear { manager.refreshList() }
        .alert("Restore this backup?", isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }), presenting: confirming) { backup in
            Button("Restore on Every Device") { restore(backup) }
            Button("Cancel", role: .cancel) {}
        } message: { backup in
            Text("Anything that’s in the backup from \(backup.createdAt.formatted(date: .abbreviated, time: .shortened)) but not in Dime now is added back, including entries you deleted since. With iCloud on, they come back on your iPhone and every other device too. Nothing you have now is removed or changed, and Dime backs up this Mac first.")
        }
        // On its own view, so it can follow the confirmation straight away.
        .background {
            Color.clear.alert(item: $result) { message in
                Alert(title: Text(message.title), message: Text(message.text), dismissButton: .default(Text("OK")))
            }
        }
    }

    private var detail: String {
        if manager.lastStorageFailure != nil {
            return String(localized: "The last backup failed because this Mac is out of storage. Free up space, then try again.")
        }
        if manager.isAutomaticBackupPaused {
            return String(localized: "Automatic backups are paused, because Dime has far fewer transactions than the last backup. If you deleted them, back up now to carry on.")
        }
        return String(localized: "Dime backs up on this Mac as you use it, and keeps recent backups. Restoring only adds back what’s missing.")
    }

    private static var failed: Message {
        Message(title: String(localized: "Something went wrong"), text: String(localized: "Dime couldn't finish. Please try again."))
    }

    /// Sync is part way through bringing entries in or sending them. The shared check opens after the first download,
    /// or a timeout, which can be before the last one.
    private var isSyncing: Bool {
        switch status.summary {
        case .waiting, .syncing: return true
        default: return false
        }
    }

    private static var waiting: Message {
        Message(title: String(localized: "Waiting for iCloud"),
                text: String(localized: "You can restore once iCloud finishes syncing, so nothing gets added twice."))
    }

    private func restore(_ backup: BackupSummary) {
        guard !isSyncing else {
            result = Self.waiting
            return
        }
        manager.backUpThenRestore(backup) { outcome in
            switch outcome {
            case let .success(restored):
                result = restored.total == 0
                    ? Message(title: String(localized: "Nothing was missing"), text: String(localized: "Everything in this backup is already in Dime."))
                    : Message(title: String(localized: "Restore complete"), text: String(localized: "Items added back: \(restored.total)."))
            case .failure(BackupManager.RestoreError.waitingForICloud):
                result = Self.waiting
            case .failure(BackupManager.RestoreError.currencyChangeInProgress):
                result = Message(title: String(localized: "Can't restore yet"),
                                 text: String(localized: "Dime is still finishing your last currency change. Try again in a moment."))
            case .failure(BackupManager.RestoreError.backupFailed):
                result = Message(title: String(localized: "Nothing was restored"),
                                 text: String(localized: "Dime couldn't back up what's here first. Free up some space on this Mac, then try again."))
            case .failure:
                result = Self.failed
            }
        }
    }
}

// MARK: - The main window

/// Starts backups with the main window, writes one when Dime stops being the active app, and says when changes are
/// waiting to reach iCloud.
struct BackupSafety: ViewModifier {
    @ObservedObject var data: DataController
    @ObservedObject var status: CloudSyncStatus
    @ObservedObject private var manager = BackupManager.shared

    private var isStoreOpen: Bool { data.storeLoadFailure == nil && data.storeActivity == .ready }

    func body(content: Content) -> some View {
        content
            // Only once the store is open: before that there's nothing to compare a backup with.
            .onAppear { if isStoreOpen { start() } }
            .onChange(of: isStoreOpen) { _, isOpen in if isOpen { start() } }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
                guard isStoreOpen else { return }
                manager.backUpIfNeeded()
            }
            .background { uploadAlert }
    }

    /// Backups only. Offering a restore when entries look missing stays off here: see `offersRestores`.
    private func start() {
        manager.offersRestores = false
        manager.start()
    }

    private var uploadAlert: some View {
        Color.clear.alert(item: Binding(get: { data.syncPausedNotice == nil ? status.uploadAlert : nil },
                                        set: { if $0 == nil { status.acknowledgeUploadAlert() } })) { alert in
            let since = alert.pendingSince.formatted(date: .abbreviated, time: .omitted)
            return Alert(
                title: alert.isQuotaExceeded ? Text("Your iCloud storage is full") : Text("Your changes aren't reaching iCloud"),
                message: alert.isQuotaExceeded
                    ? Text("Changes since \(since) are only on this Mac. They aren't syncing to your other devices or being kept in iCloud. Free up iCloud storage in System Settings. Dime also keeps backups on this Mac in Settings › Data.")
                    : Text("Changes since \(since) haven't synced to iCloud yet, so they're only on this Mac. Dime will keep trying, and keeps backups on this Mac in Settings › Data."),
                dismissButton: .default(Text("OK"))
            )
        }
    }
}
