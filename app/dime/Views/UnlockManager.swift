//
//  UnlockManager.swift
//  dime
//
//  Created by Rafael Soh on 15/9/22.
//

import Foundation
import StoreKit

/// Loads and sells the tip jar's consumable tips through StoreKit 2.
///
/// StoreKit 1's `SKPaymentQueue.add` returned nothing, so when StoreKit dropped a payment the buttons
/// simply did nothing until the app was relaunched. `Product.purchase()` returns a result or throws, so every
/// tap ends in a success, a cancel, a pending state or a visible error, and each step leaves a breadcrumb.
@MainActor
final class UnlockManager: ObservableObject {
    enum RequestState {
        case loading
        case loaded
        case failed
    }

    enum PurchaseState: Equatable {
        case idle
        /// The product id being bought, so only that button shows a spinner.
        case purchasing(String)
    }

    @Published var requestState = RequestState.loading
    @Published var purchaseCount: Int
    @Published var failedTransaction = false
    /// Ask to Buy or a payment that needs approval: the tip will arrive later through `Transaction.updates`.
    @Published var pendingTransaction = false
    @Published private(set) var purchaseState = PurchaseState.idle
    @Published private(set) var loadedProducts = [Product]()

    var canMakePayments: Bool {
        AppStore.canMakePayments
    }

    private let dataController: DataController
    private static let productIDs = ["com.rafaelsoh.dime.smalltip", "com.rafaelsoh.dime.mediumtip", "com.rafaelsoh.dime.largetip"]
    private var loadTask: Task<Void, Never>?
    private var updatesTask: Task<Void, Never>?
    private var feedbackTask: Task<Void, Never>?

    init(dataController: DataController) {
        self.dataController = dataController
        purchaseCount = dataController.tipCounter

        // Tips that finish outside a purchase call: Ask to Buy approvals, interrupted purchases, and any
        // transaction StoreKit 1 left unfinished. Unfinished transactions are delivered here at launch.
        // The manager lives as long as the app, so the listener is never cancelled.
        updatesTask = Task { [weak self] in
            for await result in StoreKit.Transaction.updates {
                await self?.handle(result, source: "updates")
            }
        }

        loadProductsIfNeeded()
    }

    func loadProductsIfNeeded() {
        guard requestState != .loaded, loadTask == nil else { return }

        requestState = .loading
        loadTask = Task { [weak self] in
            do {
                let products = try await Product.products(for: Self.productIDs)
                self?.finishLoading(products: products, error: nil)
            } catch {
                self?.finishLoading(products: [], error: error)
            }
        }
    }

    private func finishLoading(products: [Product], error: Error?) {
        loadTask = nil
        loadedProducts = products.sorted { $0.price < $1.price }
        requestState = loadedProducts.isEmpty ? .failed : .loaded

        if let error {
            let summary = DataIntegrityLog.failureSummary(for: error)
            DataIntegrityLog.breadcrumb(
                "Tip jar products failed to load",
                numbers: ["code": summary.code],
                tokens: ["domain": summary.domain]
            )
        } else {
            DataIntegrityLog.breadcrumb(
                "Tip jar products loaded",
                numbers: ["loaded": products.count, "requested": Self.productIDs.count]
            )
        }
    }

    func buy(product: Product) {
        guard purchaseState == .idle else {
            DataIntegrityLog.breadcrumb("Tip tap ignored while another purchase is in progress")
            return
        }

        DataIntegrityLog.breadcrumb(
            "Tip purchase started",
            flags: ["canMakePayments": canMakePayments],
            tokens: ["product": product.id]
        )

        purchaseState = .purchasing(product.id)
        failedTransaction = false
        pendingTransaction = false

        Task {
            defer { purchaseState = .idle }

            do {
                let result = try await product.purchase()

                switch result {
                case .success(let verification):
                    await handle(verification, source: "purchase")
                case .userCancelled:
                    DataIntegrityLog.breadcrumb("Tip purchase cancelled", tokens: ["product": product.id])
                case .pending:
                    DataIntegrityLog.breadcrumb("Tip purchase pending", tokens: ["product": product.id])
                    showPending()
                @unknown default:
                    DataIntegrityLog.breadcrumb("Tip purchase returned an unknown result", tokens: ["product": product.id])
                    showFailure()
                }
            } catch {
                // Captured, not just a breadcrumb: a failed tip is exactly what people write in about, and
                // until now it left no trace. Only the product id and the error's domain and code are sent.
                DataIntegrityLog.capture(error, message: "Tip purchase failed", tokens: ["product": product.id])
                showFailure()
            }
        }
    }

    private func handle(_ result: VerificationResult<StoreKit.Transaction>, source: String) async {
        switch result {
        case .verified(let transaction):
            guard Self.productIDs.contains(transaction.productID) else {
                await transaction.finish()
                return
            }

            if transaction.revocationDate == nil {
                purchaseCount += 1
                dataController.tipCounter = purchaseCount
                pendingTransaction = false
            }

            await transaction.finish()
            DataIntegrityLog.breadcrumb(
                "Tip purchase completed",
                flags: ["revoked": transaction.revocationDate != nil],
                tokens: ["product": transaction.productID, "source": source]
            )
        case .unverified(let transaction, let error):
            // Apple took the payment, so finish it rather than redeliver it on every launch.
            await transaction.finish()
            DataIntegrityLog.capture(
                error,
                message: "Tip transaction failed verification",
                tokens: ["product": transaction.productID, "source": source]
            )
        }
    }

    private func showFailure() {
        failedTransaction = true
        resetFeedback { $0.failedTransaction = false }
    }

    private func showPending() {
        pendingTransaction = true
        resetFeedback { $0.pendingTransaction = false }
    }

    private func resetFeedback(_ reset: @escaping (UnlockManager) -> Void) {
        feedbackTask?.cancel()
        feedbackTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard !Task.isCancelled, let self else { return }
            reset(self)
        }
    }
}
