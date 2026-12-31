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
    static let width: CGFloat = 480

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
        let looks = question.rows.map(\.look)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                AgentPicture(name: question.agent.name)
                VStack(alignment: .leading, spacing: 0) {
                    Text(question.title).dmText(.heading)
                    Text("\(question.agent.name) is asking. You can undo it later.")
                        .dmText(.detail).foregroundStyle(DM.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if question.rows.count > 1 {
                // How much it is comes first: no one reads 200 lines.
                Text(verbatim: ([String(localized: "\(question.rows.count) transactions")] + AgentLook.summary(of: looks)).joined(separator: " · "))
                    .dmText(.body, .medium).foregroundStyle(DM.ink).padding(.top, 16)
            }
            Group {
                if question.rows.count > 7 {
                    ScrollView(.vertical) { rows.padding(.trailing, 12) }.frame(height: 290)
                        .overlay(alignment: .bottom) { Rectangle().fill(DM.line).frame(height: 1) }
                        .padding(.trailing, -12)
                } else {
                    rows
                }
            }
            .padding(.top, 8)
            .padding(.bottom, 16)
            HStack(spacing: 8) {
                AlwaysAllowButton(name: question.agent.name) { AgentChanges.shared.alwaysAllow(question) }
                Spacer(minLength: 8)
                Button("Don’t Allow") { AgentChanges.shared.answer(question, isAllowed: false) }
                    .buttonStyle(SecondaryButtonStyle())
                    .fixedSize()
                    .accessibilityIdentifier("agentDontAllow")
                Group {
                    if question.isDestructive {
                        Button(question.allow, action: allow).buttonStyle(SecondaryButtonStyle(destructive: true))
                    } else {
                        Button(question.allow, action: allow).buttonStyle(PrimaryButtonStyle())
                    }
                }
                .fixedSize()
                .accessibilityIdentifier("agentAllow")
            }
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
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(Array(question.rows.enumerated()), id: \.offset) { _, row in
                HStack(spacing: 12) {
                    AgentTile(look: row.look)
                    VStack(alignment: .leading, spacing: 0) {
                        // As written, never as formatting: an agent may have chosen these words.
                        Text(verbatim: row.title.isolated).dmText(.body, .medium).foregroundStyle(DM.ink).lineLimit(2)
                        if !row.detail.isEmpty { Text(verbatim: row.detail).dmText(.detail).foregroundStyle(DM.secondary) }
                        if let note = row.note { Text(verbatim: note).dmText(.detail).foregroundStyle(DM.over) }
                    }
                    Spacer(minLength: 8)
                    if let date = row.look.date {
                        Text(date.formatted(.dateTime.month(.abbreviated).day())).dmText(.body).foregroundStyle(DM.secondary).lineLimit(1).fixedSize()
                    }
                    if let amount = row.look.amountText {
                        Text(verbatim: amount).dmText(.body, .medium).foregroundStyle(DM.ink).lineLimit(1).fixedSize().frame(minWidth: 84, alignment: .trailing)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// Quieter than the two answers, as it's for every later question too.
private struct AlwaysAllowButton: View {
    let name: String
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text("Always Allow \(name)").dmText(.body, .medium).foregroundStyle(isHovered ? DM.ink : DM.secondary).lineLimit(1)
                .frame(height: DM.controlHeight).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .animation(DMMotion.hover, value: isHovered)
        .help(AgentLevel.full.explanation)
        .accessibilityIdentifier("agentAlwaysAllow")
    }
}
