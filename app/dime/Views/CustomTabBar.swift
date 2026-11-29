//
//  CustomTabBar.swift
//  xpenz
//
//  Created by Rafael Soh on 20/5/22.
//

import Foundation
import Popovers
import SwiftUI

struct CustomTabBar: View {
    @EnvironmentObject var appLockVM: AppLockViewModel
    @Binding var currentTab: String
    var topEdge: CGFloat
    var bottomEdge: CGFloat
    @Binding var addTransaction: Bool
    /// The + button's frame in global coordinates, for the receipt camera to grow out of.
    @Binding var addButtonFrame: CGRect
    /// Hidden while the receipt camera is open, which takes its place.
    var hidesAddButton = false
    var scanReceipt: () -> Void = {}

    @State var checkingFace: Bool = false

    /// Feature Lab: touching and holding the + button offers to scan a receipt.
    @AppStorage(ReceiptScanner.enabledKey, store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) private var scanReceipts = false
    @State private var showAddMenu = false
    /// Set when holding the button opened the menu, so letting go doesn't also open a new transaction.
    @State private var heldOpen = false

    private var isZoomed: Bool {
        UIScreen.main.scale != UIScreen.main.nativeScale
    }

    var body: some View {
        HStack(spacing: 4) {
            TabButton(image: "Log", zoomed: isZoomed, currentTab: $currentTab)

            TabButton(image: "Insights", zoomed: isZoomed, currentTab: $currentTab)

            Button {
                if heldOpen {
                    heldOpen = false
                    return
                }

                let impactMed = UIImpactFeedbackGenerator(style: .light)
                impactMed.impactOccurred()

                addTransaction = true

            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundColor(Color.LightIcon)
                    .frame(width: 65, height: 38)
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .glassBackground(in: Capsule(), tint: Color.DarkBackground, fallback: Color.DarkBackground)
            .simultaneousGesture(
                LongPressGesture(minimumDuration: 0.35)
                    .onEnded { _ in
                        guard ReceiptScanner.shared.canScan else {
                            return
                        }

                        heldOpen = true
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        showAddMenu = true
                    }
            )
            .background {
                GeometryReader { proxy in
                    let frame = proxy.frame(in: .global)
                    Color.clear
                        .onAppear { addButtonFrame = frame }
                        // Not while the camera is open: the app scales back behind it, and the camera shrinks
                        // back to where the button rests.
                        .onChange(of: frame) { if !hidesAddButton { addButtonFrame = $0 } }
                }
            }
            .opacity(hidesAddButton ? 0 : 1)
            .popover(present: $showAddMenu, attributes: {
                $0.position = .absolute(
                    originAnchor: .top,
                    popoverAnchor: .bottom
                )
                $0.rubberBandingMode = .none
                $0.sourceFrameInset = UIEdgeInsets(top: -12, left: 0, bottom: 0, right: 0)
                $0.presentation.animation = .spring(response: 0.3, dampingFraction: 0.8)
                $0.presentation.transition = .opacity.combined(with: .scale(scale: 0.85, anchor: .bottom))
                $0.dismissal.animation = .easeInOut(duration: 0.2)
                $0.dismissesOnTapOutside($showAddMenu)
                $0.onDismiss = {
                    heldOpen = false
                }
            }) {
                AddMenu(isPresented: $showAddMenu, scanReceipt: scanReceipt) {
                    addTransaction = true
                }
            }
            .padding(15)
            .accessibilityLabel("Add New Transaction")
            #if DEBUG
            .onAppear {
                if ReceiptDemo.state == "menu" {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                        showAddMenu = true
                    }
                }
            }
            #endif
            .modifier(ScanReceiptAccessibilityAction(isAvailable: scanReceipts && ReceiptScanner.shared.canScan, action: scanReceipt))

            TabButton(image: "Budget", zoomed: isZoomed, currentTab: $currentTab)

            TabButton(image: "Settings", zoomed: isZoomed, currentTab: $currentTab)
        }
        .padding(.horizontal, 15)
        .padding(.bottom, bottomEdge - 10)
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .onTapGesture {}
        .background {
            LinearGradient(stops: [
                .init(color: Color.PrimaryBackground.opacity(0), location: 0),
                .init(color: Color.PrimaryBackground.opacity(0.85), location: 0.45),
                .init(color: Color.PrimaryBackground, location: 1)
            ], startPoint: .top, endPoint: .bottom)
                .padding(.top, -30)
                .ignoresSafeArea(edges: .bottom)
                .allowsHitTesting(false)
        }
    }
}

/// What touching and holding the + button offers (Feature Lab).
struct AddMenu: View {
    @Binding var isPresented: Bool
    let scanReceipt: () -> Void
    let logExpense: () -> Void

    var body: some View {
        GlassPopoverMenu {
            GlassPopoverRow("Scan Receipt", systemImage: "doc.viewfinder") {
                isPresented = false
                scanReceipt()
            }

            GlassPopoverRow("Log Expense", systemImage: "square.and.pencil") {
                isPresented = false

                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                    logExpense()
                }
            }
        }
    }
}

/// Scanning a receipt, for VoiceOver, which can't touch and hold the + button.
private struct ScanReceiptAccessibilityAction: ViewModifier {
    let isAvailable: Bool
    let action: () -> Void

    func body(content: Content) -> some View {
        if isAvailable {
            content.accessibilityAction(named: Text("Scan Receipt"), action)
        } else {
            content
        }
    }
}

private struct AddTransactionSheet: ViewModifier {
    @Binding var isPresented: Bool
    @Binding var counter: Int

    // A count query when the sheet opens and closes, rather than a live fetch of every transaction.
    @State private var count = 0

    @AppStorage("confetti", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) var confetti: Bool = false
    @AppStorage("firstTransactionViewLaunch", store: UserDefaults(suiteName: "group.com.rafaelsoh.dime")) var firstLaunch: Bool = true

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $isPresented, onDismiss: {
                if confetti {
                    if count != DataController.shared.transactionCount() {
                        counter += 1
                    }
                }

                if firstLaunch {
                    firstLaunch = false
                }

            }, content: {
                TransactionView(toEdit: nil)
            })
            #if DEBUG
            .onAppear {
                // `-newEntry` opens the entry sheet for screenshots.
                if ProcessInfo.processInfo.arguments.contains("-newEntry") {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                        isPresented = true
                    }
                }
            }
            #endif
            .onChange(of: isPresented) { _ in
                if isPresented {
                    count = DataController.shared.transactionCount()
                }
            }
    }
}

extension View {
    func addTransactionSheet(isPresented: Binding<Bool>, counter: Binding<Int>) -> some View {
        modifier(AddTransactionSheet(isPresented: isPresented, counter: counter))
    }
}

struct BouncyButton: ButtonStyle {
    var duration: Double
    var scale: Double

    public func makeBody(configuration: Self.Configuration) -> some View {
        return configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
//            .scaleEffect(configuration.isPressed ? 1.3 : 1)
            .animation(.easeOut(duration: duration), value: configuration.isPressed)
    }
}

struct StaticButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
    }
}

struct TabButton: View {
    var image: String
    var zoomed: Bool
    @Binding var currentTab: String

    var body: some View {
        Button {
            var transaction = SwiftUI.Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                currentTab = image
            }
        } label: {
            Image(image)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(maxWidth: 28, maxHeight: 28)
                .frame(maxWidth: .infinity)
                .foregroundColor(currentTab == image ? Color.DarkIcon : Color.GreyIcon)
        }
        .buttonStyle(StaticButtonStyle())
        .accessibilityLabel("\(image) tab")
        .accessibilityAddTraits(
            currentTab == image
                ? [.isButton, .isSelected]
                : .isButton
        )
    }
}
