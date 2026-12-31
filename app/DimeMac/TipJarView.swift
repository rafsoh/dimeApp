//
//  TipJarView.swift
//  DimeMac
//
//  Help > Tip Jar: the iPhone's three tips, bought through the same App Store products.
//

import StoreKit
import SwiftUI

struct TipJarView: View {
    static let windowID = "tip-jar"

    /// Made when Dime opens, not when the window does: a tip approved later, such as by a parent, arrives at launch.
    @MainActor static let manager = UnlockManager(dataController: .shared)

    @ObservedObject var manager: UnlockManager

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Tip Jar").dmText(.heading)
            Text("Hey! Dime was built by a solo student developer, and is intended to be completely free-of-charge, with no paywalls or ads. If you enjoy using Dime and want to support development, please consider a small tip.")
                .dmText(.body).foregroundStyle(DM.secondary).fixedSize(horizontal: false, vertical: true)
            // As tall in every state, so the window doesn't change size when the prices arrive.
            Group {
                switch manager.requestState {
                case .loading:
                    ProgressView().controlSize(.small)
                case .failed:
                    VStack(spacing: 12) {
                        Text("Unable to load tip options, please try again later 🥲")
                            .dmText(.body).foregroundStyle(DM.secondary).multilineTextAlignment(.center)
                        Button("Try Again") { manager.loadProductsIfNeeded() }.buttonStyle(SecondaryButtonStyle())
                    }
                case .loaded:
                    VStack(spacing: 0) {
                        ForEach(manager.loadedProducts, id: \.id) { TipRow(product: $0, manager: manager) }
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 132)
            caption
                .dmText(.detail).foregroundStyle(DM.secondary).lineLimit(1)
                .frame(maxWidth: .infinity)
                .opacity(manager.requestState == .loaded ? 1 : 0)
        }
        .dmSheet(width: 400)
        // Under the title bar too, which has only the close button.
        .background(DM.card.ignoresSafeArea())
        .overlay { Confetti(count: manager.purchaseCount) }
        .onAppear { manager.loadProductsIfNeeded() }
    }

    private var caption: Text {
        if manager.failedTransaction { return Text("Tip failed to go through, please try again!") }
        if manager.pendingTransaction { return Text("Your tip is waiting for approval. Thank you!") }
        if !manager.canMakePayments { return Text("Purchases are turned off on this device.") }
        if manager.purchaseCount > 0 { return Text("Thanks a million, \(Image(systemName: "heart.fill")) Rafael") }
        return Text("Have a great day ahead!")
    }
}

private struct TipRow: View {
    let product: Product
    @ObservedObject var manager: UnlockManager

    private var isPurchasing: Bool { manager.purchaseState == .purchasing(product.id) }

    var body: some View {
        HStack(spacing: 12) {
            Text(verbatim: title).dmText(.body, .medium).lineLimit(1)
            Spacer(minLength: 12)
            Button { manager.buy(product: product) } label: {
                // The price keeps its place while it's being bought, so the button stays as wide.
                Text(verbatim: product.displayPrice).monospacedDigit().opacity(isPurchasing ? 0 : 1)
                    .overlay { if isPurchasing { ProgressView().controlSize(.small) } }
            }
            .buttonStyle(SecondaryButtonStyle())
            .disabled(manager.purchaseState != .idle)
            .accessibilityLabel(Text(verbatim: "\(title), \(product.displayPrice)"))
        }
        .frame(height: 44)
    }

    private var title: String {
        switch product.id {
        case "com.rafaelsoh.dime.smalltip": return String(localized: "☕ Coffee-Sized Tip")
        case "com.rafaelsoh.dime.mediumtip": return String(localized: "🌮 Taco-Sized Tip")
        case "com.rafaelsoh.dime.largetip": return String(localized: "🍕 Pizza-Sized Tip")
        default: return product.displayName
        }
    }
}
