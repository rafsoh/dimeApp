//
//  ReceiptScans.swift
//  DimeMac
//
//  Logs the expenses on a picture of a receipt, or a screenshot of a statement: File > Scan Receipt picks one, and one
//  can be dropped on the Log. The iPhone's Scan Receipts, without its camera. Each is a row at the top of the Log while
//  Apple Intelligence reads it on this Mac.
//

import SwiftUI
import UniformTypeIdentifiers

enum ReceiptScans {
    /// Asks for pictures, then reads each.
    @MainActor static func pick() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        scan(panel.urls.map(ReceiptPicture.init(contentsOf:)))
    }

    /// Beeps for what isn't a picture that can be opened.
    @MainActor static func scan(_ photos: [ReceiptPicture?]) {
        if photos.contains(where: { $0 == nil }) { NSSound.beep() }
        for photo in photos.compactMap({ $0 }) { ReceiptScanner.shared.scan(photo) }
    }

    /// Takes pictures dropped from Finder, or dragged out of another app such as Photos or a browser.
    @MainActor static func drop(_ providers: [NSItemProvider]) -> Bool {
        guard ReceiptScanner.shared.canScan, !providers.isEmpty else { return false }
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    let photo = url.flatMap(ReceiptPicture.init(contentsOf:))
                    DispatchQueue.main.async { scan([photo]) }
                }
            } else {
                _ = provider.loadDataRepresentation(for: .image) { data, _ in
                    let photo = data.flatMap(ReceiptPicture.init(data:))
                    DispatchQueue.main.async { scan([photo]) }
                }
            }
        }
        return true
    }
}

/// The Log's rows for receipts being read, above everything else.
struct ReceiptScanRows: View {
    @ObservedObject private var scanner = ReceiptScanner.shared
    @EnvironmentObject private var model: MacModel

    var body: some View {
        // Always there, so the last one to finish is still shown.
        VStack(spacing: 0) {
            if !scanner.jobs.isEmpty {
                VStack(spacing: 0) {
                    ForEach(scanner.jobs) { ReceiptScanLine(job: $0) }
                }
                .padding(.horizontal, DM.pageMargin - DM.rowInset)
                .padding(.vertical, 8)
                .transition(.opacity)
            }
        }
        .onChange(of: scanner.revealing) { old, new in
            let logged = new.subtracting(old).compactMap(model.transaction(with:)).sorted { $0.wrappedDate > $1.wrappedDate }
            // Scrolled away, it would be logged out of sight. Not while something else is being filled in.
            guard !logged.isEmpty, !model.isShowingSheet, model.closeOpenRow == nil else { return }
            DispatchQueue.main.async { model.show(logged) }
        }
    }
}

private struct ReceiptScanLine: View {
    let job: ReceiptScanner.Job
    @DMMetric private var height = DM.row

    var body: some View {
        HStack(spacing: 12) {
            SymbolTile(symbol: job.isFailed ? "exclamationmark" : "sparkles")
                .overlay {
                    if !job.isFailed { AutoCategoryTileRing(cornerRadius: DM.tile / 3 + 2).padding(-2).transition(.opacity) }
                }
            Text(verbatim: job.phase.title).dmText(.body, .medium).foregroundStyle(job.isFailed ? DM.secondary : DM.ink).lineLimit(1)
            Spacer(minLength: 12)
            if case let .failed(failure) = job.phase {
                if failure == .couldNotRead {
                    IconButton(symbol: "arrow.clockwise", help: String(localized: "Try Again")) { ReceiptScanner.shared.retry(job.id) }
                }
                IconButton(symbol: "xmark", help: String(localized: "Dismiss")) { ReceiptScanner.shared.dismiss(job.id) }
            }
        }
        .padding(.horizontal, DM.rowInset)
        // As tall as the row that takes its place.
        .frame(height: height)
        .accessibilityElement(children: .contain)
    }
}
