//
//  AgentQuestion.swift
//  DimeMac
//
//  Asks the person before an AI agent does more than add or edit a few transactions: which agent, and every line of what
//  it would change. It comes up over other apps, without taking the keyboard, so a Return typed elsewhere can't answer it,
//  and its buttons wait a moment, so neither can a click that was meant for something else.
//

import AppKit
import Combine
import SwiftUI

struct AgentQuestion: Error, Identifiable {
    /// How long the person has to answer.
    static let lifetime: TimeInterval = 600

    let request: AgentRequest
    let agent: ConnectedAgent
    let rows: [AgentChangeRow]

    var id: UUID { request.id }

    var title: String {
        switch request.action {
        case .add: return String(localized: "Add Transactions?")
        case .edit, .setBudget, .setGoal, .setDebt: return String(localized: "Save Changes?")
        case .delete: return String(localized: "Delete Transactions?")
        case .stop: return String(localized: "Stop Recurring?")
        case .deleteBudget where AgentTools.same(request.changes.first?.for ?? "", "Overall"): return String(localized: "Delete your overall budget?")
        case .deleteBudget: return String(localized: "Delete the ‘\(rows.first?.title ?? "")’ budget?")
        }
    }

    var allow: String {
        switch request.action {
        case .add: return String(localized: "Add")
        case .delete, .deleteBudget: return String(localized: "Delete")
        case .stop: return String(localized: "Stop Recurring")
        case .edit, .setBudget, .setGoal, .setDebt: return String(localized: "Save")
        }
    }

    var isDestructive: Bool { [.delete, .deleteBudget, .stop].contains(request.action) }
}

@MainActor
final class AgentQuestionPanel: NSPanel {
    static let shared = AgentQuestionPanel()

    private init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: AgentQuestionView.width, height: 240), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        title = String(localized: "Agents")
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .floating
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        isMovableByWindowBackground = true
        animationBehavior = .none
        hidesOnDeactivate = false
        // Dime stays hidden when an agent opened it. This doesn't.
        canHide = false

        let hosting = FirstClickHostingView(rootView: AnyView(AgentQuestionView { [weak self] in self?.resize(to: $0) }))
        hosting.sizingOptions = []
        contentView = hosting
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    func show() {
        guard !isVisible else { return }
        MacAppLock.shared.lockIfExpired()
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        if let area = screen?.visibleFrame {
            setFrameOrigin(NSPoint(x: area.midX - frame.width / 2, y: max(area.minY, area.maxY - area.height * 0.2 - frame.height)))
        }
        orderFrontRegardless()
        if let question = AgentChanges.shared.questions.first {
            NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                                 userInfo: [.announcement: "\(question.agent.name): \(question.title)", .priority: NSAccessibilityPriorityLevel.high.rawValue])
        }
    }

    func hide() { orderOut(nil) }

    /// Grows and shrinks from its top edge, and stays on screen.
    private func resize(to size: CGSize) {
        guard size.width > 0, size.height > 0, size != frame.size else { return }
        let lowest = (screen ?? NSScreen.main)?.visibleFrame.minY ?? 0
        setFrame(NSRect(x: frame.minX, y: max(lowest, frame.maxY - size.height), width: size.width, height: size.height), display: true)
        invalidateShadow()
    }
}

/// A click works without choosing the window first: its buttons have a wait of their own.
private final class FirstClickHostingView: NSHostingView<AnyView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private struct AgentQuestionView: View {
    static let width: CGFloat = 440

    let onResize: (CGSize) -> Void
    @ObservedObject private var changes = AgentChanges.shared
    @AppStorage("colourScheme", store: dimeDefaults) private var colourScheme = 0

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: DM.panelRadius, style: .continuous)
        Group {
            if let question = changes.questions.first {
                AgentQuestionContent(question: question).id(question.id)
            }
        }
        .dmSheet(width: Self.width)
        .dmFontDesign()
        .clipShape(shape)
        .overlay(shape.strokeBorder(DMFloating.border, lineWidth: 1))
        .fixedSize()
        .background(GeometryReader { proxy in
            Color.clear
                .onAppear { let size = proxy.size; DispatchQueue.main.async { onResize(size) } }
                .onChange(of: proxy.size) { _, size in DispatchQueue.main.async { onResize(size) } }
        })
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .preferredColorScheme(colourScheme == 1 ? .light : colourScheme == 2 ? .dark : nil)
    }
}

private struct AgentQuestionContent: View {
    let question: AgentQuestion
    /// Not at once: it may come up just as the person clicks something else there.
    @State private var isReady = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(question.title).dmText(.heading)
            Text("Asked by \(question.agent.name). You can undo it in Settings, under Agents.")
                .dmText(.detail).foregroundStyle(DM.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 4)
            if question.rows.count > 1 {
                Text("\(question.rows.count) transactions").dmText(.detail).foregroundStyle(DM.secondary)
            }
            Group {
                if question.rows.count > 6 {
                    ScrollView(.vertical) { rows.padding(.trailing, 12) }.frame(height: 300)
                } else {
                    rows
                }
            }
            .padding(.vertical, 16)
            HStack(spacing: 8) {
                Spacer()
                Button("Don’t Allow") { AgentChanges.shared.answer(question, isAllowed: false) }
                    .buttonStyle(SecondaryButtonStyle())
                    .accessibilityIdentifier("agentDontAllow")
                Group {
                    if question.isDestructive {
                        Button(question.allow, action: allow).buttonStyle(SecondaryButtonStyle(destructive: true))
                    } else {
                        Button(question.allow, action: allow).buttonStyle(PrimaryButtonStyle())
                    }
                }
                .accessibilityIdentifier("agentAllow")
            }
            .fixedSize(horizontal: false, vertical: true)
            .disabled(!isReady)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onReceive(Just(()).delay(for: .seconds(1), scheduler: DispatchQueue.main)) { isReady = true }
        #if DEBUG
        // `-agentsAnswer 50` says yes after 50 seconds, for the check on a Mac that no one is at. Never in a release.
        .task {
            guard let seconds = UserDefaults.standard.string(forKey: "agentsAnswer").flatMap(Int.init) else { return }
            try? await Task.sleep(for: .seconds(seconds))
            allow()
        }
        #endif
    }

    private func allow() { AgentChanges.shared.answer(question, isAllowed: true) }

    private var rows: some View {
        LazyVStack(alignment: .leading, spacing: 10) {
            ForEach(Array(question.rows.enumerated()), id: \.offset) { _, row in
                VStack(alignment: .leading, spacing: 0) {
                    // As written, never as formatting: an agent may have chosen these words.
                    Text(verbatim: row.title.isolated).dmText(.body).lineLimit(2)
                    Text(verbatim: row.detail).dmText(.detail).foregroundStyle(DM.secondary)
                    if let note = row.note { Text(verbatim: note).dmText(.detail).foregroundStyle(DM.over) }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            }
        }
    }
}
