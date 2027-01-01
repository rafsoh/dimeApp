import CloudKit
import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var store: SpaceStore
    @State private var sharing: SharingItem?

    var body: some View {
        NavigationStack {
            Group {
                if store.space == nil {
                    start
                } else {
                    results
                }
            }
            .navigationTitle(store.space?.name ?? "Space Test")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    NavigationLink("Log") { LogView() }
                }
                if store.space != nil {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(store.share == nil ? "Invite" : "People") { invite() }
                            .disabled(store.busy != nil)
                    }
                }
            }
            .sheet(item: $sharing) { SharingSheet(share: $0.share).ignoresSafeArea() }
            .task {
                // Lets the build check open the main screen without anyone tapping.
                if ProcessInfo.processInfo.arguments.contains("-try"), store.space == nil {
                    await store.createSpace(preparingICloud: false)
                    store.send(3)
                }
            }
        }
    }

    private var start: some View {
        ContentUnavailableView {
            Label("No Space Yet", systemImage: "person.2")
        } description: {
            Text(store.busy ?? "On the first phone, create a space. On the second, open the invite.\n\niCloud: \(store.account)")
        } actions: {
            if store.busy == nil {
                Button("Create Space") { Task { await store.createSpace() } }
                    .buttonStyle(.borderedProminent)
                    .disabled(!store.isSignedIn)
            } else {
                ProgressView()
            }
        }
    }

    private var results: some View {
        List {
            Section {
                LabeledContent("This phone", value: store.role)
                LabeledContent("Sent", value: "\(store.sent.count)")
                LabeledContent("Confirmed by the other phone", value: "\(store.confirmedCount)")
                LabeledContent("Received", value: "\(store.received.count)")
                LabeledContent("Slowest confirmation", value: store.slowest.map(SpaceStore.seconds) ?? "–")
            } footer: {
                if let busy = store.busy { Text(busy) }
            }

            Section {
                Button("Send 1 Entry") { store.send(1) }
                Button("Send 10 Entries") { store.send(10) }
            }

            Section {
                ForEach(store.entries, id: \.objectID) { entry in
                    row(entry)
                        .swipeActions(edge: .leading) {
                            Button("Add $1") { store.addOneDollar(to: entry) }.tint(.blue)
                        }
                        .swipeActions(edge: .trailing) {
                            Button("Delete", role: .destructive) { store.delete(entry) }
                        }
                }
            } header: {
                Text("\(store.entries.count) entries, \(store.total.formatted(.currency(code: "USD")))")
            } footer: {
                Text("The count and total should match on both phones.")
            }
        }
    }

    private func row(_ entry: Entry) -> some View {
        let isMine = entry.authorID == store.myID
        let status = if !isMine {
            "From the other phone"
        } else if let time = store.roundTrip(entry) {
            "Confirmed in \(SpaceStore.seconds(time))"
        } else {
            "Waiting"
        }
        return LabeledContent {
            Text(entry.amount, format: .currency(code: "USD"))
        } label: {
            Text("\(isMine ? "Mine" : "Theirs") \(entry.number)")
            Text(status)
            if entry.category == nil {
                Text("Category missing").foregroundStyle(.red)
            }
        }
    }

    private func invite() {
        Task {
            if let share = await store.shareForInviting() {
                sharing = SharingItem(share: share)
            }
        }
    }
}

private struct LogView: View {
    @EnvironmentObject private var store: SpaceStore

    var body: some View {
        List(store.log) { line in
            VStack(alignment: .leading) {
                Text(line.text).foregroundStyle(line.isError ? .red : .primary)
                Text(line.date, format: .dateTime.hour().minute().second()).foregroundStyle(.secondary)
            }
            .font(.footnote)
        }
        .navigationTitle("Log")
        .toolbar { ShareLink("Send Report", item: store.report) }
    }
}

struct SharingItem: Identifiable {
    let id = UUID()
    let share: CKShare
}

/// Apple's own page for inviting, leaving and stopping, so the test covers iCloud rather than our screens.
private struct SharingSheet: UIViewControllerRepresentable {
    let share: CKShare

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIViewController(context: Context) -> UICloudSharingController {
        let controller = UICloudSharingController(share: share, container: SpaceStore.shared.cloudContainer)
        controller.availablePermissions = [.allowPrivate, .allowReadWrite]
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_: UICloudSharingController, context _: Context) {}

    final class Coordinator: NSObject, UICloudSharingControllerDelegate {
        func itemTitle(for _: UICloudSharingController) -> String? { "Home" }

        func cloudSharingController(_: UICloudSharingController, failedToSaveShareWithError error: Error) {
            SpaceStore.shared.noteSharing("Saving the share", error: error)
        }

        func cloudSharingControllerDidSaveShare(_: UICloudSharingController) {
            SpaceStore.shared.noteSharing("Share saved")
        }

        func cloudSharingControllerDidStopSharing(_: UICloudSharingController) {
            SpaceStore.shared.noteSharing("Stopped sharing, or left")
        }
    }
}
