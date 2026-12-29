//
//  BackupsSettings.swift
//  DimeMac
//
//  Backups on this Mac: the list in Settings, and writing them as the app is used. All of the reading, writing and restoring is the iPhone's own BackupManager.
//

import Combine
import SwiftUI

// MARK: - Settings

struct BackupRows: View {
    @ObservedObject private var manager = BackupManager.shared
    @ObservedObject private var status = DataController.shared.syncStatus
    @State private var confirming: Confirmation?
    @State private var result: Message?
    @State private var showsAll = false

    private struct Confirmation {
        let backup: BackupSummary
        let preview: RestoreResult
    }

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
            SettingsRow(title: String(localized: "Automatic backups"), detail: detail) {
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
                    Button("Restore…") { ask(about: backup) }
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
        .alert("Restore this backup?", isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }), presenting: confirming) { confirmation in
            Button("Restore on Every Device") { restore(confirmation.backup) }
            Button("Cancel", role: .cancel) {}
        } message: { confirmation in
            Text(explanation(confirmation))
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

    /// Why nothing can be restored yet: what's wrong with iCloud when something is, or else that it's still working.
    private var waiting: Message {
        let title = String(localized: "Waiting for iCloud")
        guard let problem = status.incomingProblem else {
            return Message(title: title, text: String(localized: "You can restore once iCloud finishes syncing, so nothing gets added twice."))
        }
        return Message(title: title, text: String(localized: "\(problem.message) Restoring waits until everything has synced, so nothing gets added twice."))
    }

    private static var nothingMissing: Message {
        Message(title: String(localized: "Nothing was missing"), text: String(localized: "Everything in this backup is already in Dime."))
    }

    /// Counts what would come back first, so the confirmation can say.
    private func ask(about backup: BackupSummary) {
        manager.previewRestore(backup) { outcome in
            switch outcome {
            case let .success(preview) where preview.total == 0: result = Self.nothingMissing
            case let .success(preview): confirming = Confirmation(backup: backup, preview: preview)
            case let .failure(error): result = message(for: error)
            }
        }
    }

    private func explanation(_ confirmation: Confirmation) -> String {
        let preview = confirmation.preview
        var sentences = [String(localized: "Dime adds back what’s in the backup from \(confirmation.backup.createdAt.formatted(date: .abbreviated, time: .shortened)) and missing now, including entries you deleted since.")]
        sentences.append(String(localized: "Items to add back: \(preview.total - preview.relinked)."))
        if preview.relinked > 0 {
            sentences.append(String(localized: "Items in \(MainAccount.name) that go back to the account they were in then: \(preview.relinked)."))
        }
        if manager.restoreMayDuplicate {
            sentences.append(String(localized: "This Mac hadn’t finished syncing when iCloud was turned off, so if you turn it on again, these entries may appear twice."))
        }
        sentences.append(String(localized: "This happens on every device that syncs with iCloud, and can’t be undone."))
        return sentences.joined(separator: " ")
    }

    private func message(for error: Error) -> Message {
        switch error {
        case BackupManager.RestoreError.waitingForICloud:
            return waiting
        case BackupManager.RestoreError.currencyChangeInProgress:
            return Message(title: String(localized: "Can't restore yet"),
                           text: String(localized: "Dime is still finishing your last currency change. Try again in a moment."))
        case BackupManager.RestoreError.backupFailed:
            return Message(title: String(localized: "Nothing was restored"),
                           text: String(localized: "Dime couldn't back up what's here first. Free up some space on this Mac, then try again."))
        default:
            return Self.failed
        }
    }

    private func restore(_ backup: BackupSummary) {
        manager.backUpThenRestore(backup) { outcome in
            switch outcome {
            case let .success(restored):
                guard restored.total > 0 else {
                    result = Self.nothingMissing
                    return
                }
                var text = String(localized: "Items added back: \(restored.total).")
                if restored.stoppedRepeating > 0 {
                    text += " " + String(localized: "Repeating entries that were already due came back without repeating, so nothing extra is logged. Turn repeating on again for any you still want.")
                }
                result = Message(title: String(localized: "Restore complete"), text: text)
            case let .failure(error):
                result = message(for: error)
            }
        }
    }
}

// MARK: - The main window

/// Starts backups once the store is open, and writes one whenever Dime stops being the active app. Run by the app
/// rather than its window, so entries added from the menu bar are backed up with the window closed.
final class MacBackups {
    static let shared = MacBackups()

    private var cancellables = Set<AnyCancellable>()
    private var isStoreOpen = false

    func start() {
        guard cancellables.isEmpty else { return }
        let data = DataController.shared

        data.$storeActivity.combineLatest(data.$storeLoadFailure)
            .map { activity, failure in activity == .ready && failure == nil }
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] isOpen in
                self?.isStoreOpen = isOpen
                // Only once the store is open: before that there's nothing to compare a backup with.
                guard isOpen else { return }
                let manager = BackupManager.shared
                // Backups only. Offering a restore when entries look missing stays off here: see `offersRestores`.
                manager.offersRestores = false
                manager.requiresFinishedSync = true
                manager.start()
            }
            .store(in: &cancellables)

        // The app's own alert, not the window's: Settings and the menu bar save with the window closed too.
        data.$saveFailure
            .compactMap { $0 }
            .receive(on: DispatchQueue.main)
            .sink { failure in Self.showSaveFailure(failure) }
            .store(in: &cancellables)

        // Someone who left to free up space comes back to it being saved.
        NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
            .sink { _ in DataController.shared.retryFailedSave() }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)
            .sink { [weak self] _ in
                guard self?.isStoreOpen == true else { return }
                BackupManager.shared.backUpIfNeeded()
            }
            .store(in: &cancellables)
    }
}

private extension MacBackups {
    /// The changes are still in memory, and are saved again when Dime is next brought forward. Quitting before that
    /// loses them.
    static func showSaveFailure(_ failure: DataController.SaveFailure) {
        let data = DataController.shared
        // Taken back meanwhile, as an import does with rows it couldn't save.
        guard data.saveFailure == failure else { return }
        let alert = NSAlert()
        alert.messageText = String(localized: "Dime couldn’t save your changes")
        alert.informativeText = failure.isOutOfSpace
            ? String(localized: "This Mac is out of storage. Free up some space, then come back to Dime to save them. Don’t quit Dime before then, or they’ll be lost.")
            : String(localized: "Dime will try again when you next switch to it. Don’t quit Dime before then, or they’ll be lost.")
        alert.addButton(withTitle: String(localized: "OK"))
        alert.runModal()
        // Saved after all while this was open: the next failure is a new one, and should be said.
        guard data.saveFailure == failure else { return }
        data.acknowledgeSaveFailure()
    }
}

/// Says when entries have gone, when automatic backups have paused, and when changes are waiting to reach iCloud.
struct BackupSafety: ViewModifier {
    @ObservedObject var data: DataController
    @ObservedObject var status: CloudSyncStatus
    @ObservedObject private var manager = BackupManager.shared
    @Environment(\.openWindow) private var openWindow
    /// The newest backup when the person last read that backups are paused, so it's said once and not at every launch.
    @AppStorage("macBackupPauseSeen") private var pauseSeen = ""

    private enum Notice: Identifiable {
        case loss(DataController.DetectedLoss)
        case paused(newest: String)

        var id: String {
            switch self {
            case let .loss(loss): return loss.id.uuidString
            case let .paused(newest): return newest
            }
        }
    }

    private var notice: Notice? {
        // Only one alert can show at a time.
        guard data.syncPausedNotice == nil else { return nil }
        if let loss = data.detectedLoss { return .loss(loss) }
        if manager.isAutomaticBackupPaused, let newest = manager.backups.first?.url.lastPathComponent, newest != pauseSeen {
            return .paused(newest: newest)
        }
        return nil
    }

    func body(content: Content) -> some View {
        content
            .background { missingAlert }
            .background { uploadAlert }
    }

    private func dismiss(_ notice: Notice) {
        switch notice {
        case .loss:
            data.acknowledgeDetectedLoss()
            // The pause that follows has the same cause.
            pauseSeen = manager.backups.first?.url.lastPathComponent ?? pauseSeen
        case let .paused(newest):
            pauseSeen = newest
        }
    }

    private var missingAlert: some View {
        Color.clear.alert(item: Binding(get: { notice }, set: { if $0 == nil, let notice { dismiss(notice) } })) { notice in
            let open = Alert.Button.default(Text("Show Backups")) {
                dismiss(notice)
                UserDefaults.standard.set(SettingsView.dataTab, forKey: SettingsView.tabKey)
                openWindow(id: SettingsView.windowID)
            }
            switch notice {
            case let .loss(loss):
                return Alert(
                    title: Text("Some of your entries are gone"),
                    message: Text("Dime has \(loss.after) transactions, down from \(loss.before). If you deleted them, on this Mac or another device, there’s nothing to do. If you didn’t, you can add them back from a backup."),
                    primaryButton: open, secondaryButton: .cancel(Text("OK")))
            case .paused:
                return Alert(
                    title: Text("Automatic backups are paused"),
                    message: Text("Dime has far fewer transactions than its last backup, so it’s keeping your older backups as they are. If you deleted the entries, back up now to carry on. If you didn’t, you can add them back."),
                    primaryButton: open, secondaryButton: .cancel(Text("OK")))
            }
        }
    }

    private var uploadAlert: some View {
        Color.clear.alert(item: Binding(get: { data.syncPausedNotice == nil && notice == nil ? status.uploadAlert : nil },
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
