//
//  SavedViewStore.swift
//  DimeMac
//
//  Keeps the saved views on this Mac, and the same on someone's other Macs through iCloud key-value storage, like the
//  start of the week and month. Each view has a key of its own, so views changed on two Macs at once both stay.
//

import Foundation

@MainActor
final class SavedViewStore: ObservableObject {
    /// Every view known here, with the ones deleted lately.
    @Published private(set) var all: [SavedView] = []

    var views: [SavedView] { SavedView.shown(all) }

    private static let localKey = "savedViews"
    nonisolated private static let iCloudPrefix = "savedView."
    /// Nil for demo data, which is neither kept nor sent.
    private let defaults: UserDefaults?
    private var observer: NSObjectProtocol?

    init(defaults: UserDefaults?) {
        self.defaults = defaults
        if let stored = defaults?.data(forKey: Self.localKey), let views = try? JSONDecoder().decode([SavedView].self, from: stored) {
            all = views
        }
    }

    /// Called once at launch. The store isn't touched on the main thread, where it can wait on the system's sync daemon.
    func start() {
        guard defaults != nil, observer == nil else { return }
        observer = NotificationCenter.default.addObserver(forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification, object: nil, queue: nil) { [weak self] notification in
            let changed = notification.userInfo?[NSUbiquitousKeyValueStoreChangedKeysKey] as? [String] ?? []
            guard changed.contains(where: { $0.hasPrefix(Self.iCloudPrefix) }) else { return }
            self?.compare()
        }
        DispatchQueue.global(qos: .utility).async { [weak self] in
            NSUbiquitousKeyValueStore.default.synchronize()
            self?.compare()
        }
    }

    /// Adds a view, or replaces the version of it that's here.
    func put(_ view: SavedView) {
        let last = all.first { $0.id == view.id }?.changedAt ?? 0
        var view = view
        view.changedAt = max(view.changedAt, last)
        view = view.changed()
        if let index = all.firstIndex(where: { $0.id == view.id }) { all[index] = view } else { all.append(view) }
        keep()
        send([view])
    }

    private func keep() {
        guard let defaults, let data = try? JSONEncoder().encode(all) else { return }
        defaults.set(data, forKey: Self.localKey)
    }

    // MARK: iCloud

    /// Reads iCloud on whichever thread this is called, and changes the views on the main one.
    nonisolated private func compare() {
        let store = NSUbiquitousKeyValueStore.default
        let stored = store.dictionaryRepresentation.filter { $0.key.hasPrefix(Self.iCloudPrefix) }
        let decoder = JSONDecoder()
        let iCloud = stored.values.compactMap { ($0 as? Data).flatMap { try? decoder.decode(SavedView.self, from: $0) } }
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated { self?.merge(iCloud) }
        }
    }

    private func merge(_ iCloud: [SavedView], now: Date = .now) {
        let merged = SavedView.merged(here: all, iCloud: iCloud)
        let old = merged.all.filter { $0.isDeleted && now.timeIntervalSince1970 - $0.changedAt > SavedView.keepsDeletedFor }
        let kept = merged.all.filter { view in !old.contains { $0.id == view.id } }
        if kept != all {
            all = kept
            keep()
        }
        send(merged.toSend.filter { view in !old.contains { $0.id == view.id } })
        forget(old)
    }

    private func send(_ views: [SavedView]) {
        guard observer != nil, !views.isEmpty else { return }
        let encoder = JSONEncoder()
        let values = views.compactMap { view in (try? encoder.encode(view)).map { (Self.iCloudPrefix + view.id.uuidString, $0) } }
        DispatchQueue.global(qos: .utility).async {
            for (key, value) in values { NSUbiquitousKeyValueStore.default.set(value, forKey: key) }
        }
    }

    private func forget(_ views: [SavedView]) {
        guard observer != nil, !views.isEmpty else { return }
        let keys = views.map { Self.iCloudPrefix + $0.id.uuidString }
        DispatchQueue.global(qos: .utility).async {
            for key in keys { NSUbiquitousKeyValueStore.default.removeObject(forKey: key) }
        }
    }
}
