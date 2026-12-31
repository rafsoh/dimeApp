//
//  SettingsSubviewModifier.swift
//  dime
//
//  Created by Rafael Soh on 5/11/23.
//

import Foundation
import SwiftUI

/// The Settings page's section style, shared by every page built from sections.
extension CGFloat {
    static let settingsRowHeight: CGFloat = 48
    /// From the screen edge to a section's edge.
    static let settingsPageInset: CGFloat = 16
    /// From a section's edge to its rows, header and footer text.
    static let settingsRowInset: CGFloat = 14
    static let settingsSectionRadius: CGFloat = 22
    /// Between one section and the next when the next has no header.
    static let settingsSectionSpacing: CGFloat = 25
    /// Between one section and the next section's header.
    static let settingsHeaderSpacing: CGFloat = 25
    /// Between the groups on Settings' own page, which have no headers.
    static let settingsGroupSpacing: CGFloat = 16
    /// Above a section header that opens a list, so it stands clear of the page's title.
    static let settingsFirstHeaderSpacing: CGFloat = 16
}

struct SettingsSubviewModifier: ViewModifier {
    let title: LocalizedStringKey
    var scrollable: Bool = true
    /// The id of a row to start scrolled to, centred, such as the selected one in a long list.
    var initialScrollTarget: String? = nil
    /// Pushed in onboarding, whose pages use the system navigation bar and keep to a column on wide screens.
    var isInOnboarding: Bool = false

    func body(content: Content) -> some View {
        Group {
            if scrollable {
                // The reader has to hold the scroll view: one inside the page's content can't scroll the page.
                ScrollViewReader { proxy in
                    ScrollView(showsIndicators: false) {
                        insetContent(content)
                    }
                    .tabBarClearance()
                    .onAppear {
                        guard let initialScrollTarget else { return }
                        // After the first layout, or there's nothing to scroll to yet.
                        DispatchQueue.main.async {
                            proxy.scrollTo(initialScrollTarget, anchor: .center)
                        }
                    }
                }
            } else {
                insetContent(content)
                    .padding(.bottom, 20)
                    .frame(maxHeight: .infinity, alignment: .top)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.PrimaryBackground.ignoresSafeArea())
        .modifier(SettingsPageHeader(title: title, usesSystemBar: isInOnboarding))
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private func insetContent(_ content: Content) -> some View {
        content
            .padding(.horizontal, .settingsPageInset)
            .padding(.top, 8)
            .onboardingColumn(isInOnboarding ? 560 : .infinity)
            .frame(maxWidth: .infinity, alignment: .top)
    }
}

/// A pushed Settings page's header. Settings never shows the system navigation bar: when it appears for a pushed page,
/// it takes over the top scroll edge effect of the page beneath, which drops out while popping back to the root.
/// The exception is the iPhone Duo, where the system bar runs down the side and holds the back button.
struct SettingsPageHeader: ViewModifier {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.usesVerticalBar) private var usesVerticalBar
    /// False for the page at the root of the side page beside Settings' list on a wide screen, which has nothing
    /// to go back to: no back button there, and on the Duo no bar.
    @Environment(\.isPresented) private var isPresented

    let title: LocalizedStringKey
    /// Matches the page beneath, where that shows the system bar.
    var usesSystemBar: Bool = false

    @ViewBuilder func body(content: Content) -> some View {
        if usesSystemBar {
            content
                .navigationTitle(Text(title))
                .navigationBarTitleDisplayMode(.inline)
                .settingsNavigationBar(hidden: false)
                .tint(Color.PrimaryText)
        } else {
            settingsHeader(content)
        }
    }

    private func settingsHeader(_ content: Content) -> some View {
        content
            .tabHeader(solid: !isPresented) {
                if isPresented {
                    GlassSheetHeader(title: Text(title), showsBack: true, showsButton: !usesVerticalBar) {
                        dismiss()
                    }
                } else {
                    // The side page beside Settings' list on a wide screen: nothing to go back to, so it opens with
                    // its title, big and bold, like every other page there.
                    TabHeader(title)
                }
            }
            .settingsNavigationBar(hidden: !usesVerticalBar || !isPresented)
    }
}

extension View {
    @ViewBuilder func settingsNavigationBar(hidden: Bool) -> some View {
        if #available(iOS 16.0, *) {
            toolbar(hidden ? .hidden : .visible, for: .navigationBar)
        } else {
            navigationBarHidden(hidden)
        }
    }

    func settingsSectionBackground() -> some View {
        background(Color.SettingsBackground, in: RoundedRectangle(cornerRadius: .settingsSectionRadius, style: .continuous))
    }

    /// Insets a section's rows and draws its background.
    func settingsSectionRows() -> some View {
        padding(.horizontal, .settingsRowInset)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity)
            .settingsSectionBackground()
    }
}

struct SettingsSectionHeader<Trailing: View>: View {
    let title: LocalizedStringKey
    let trailing: Trailing

    init(_ title: LocalizedStringKey, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.trailing = trailing()
    }

    var body: some View {
        HStack {
            Text(title)
                .font(.app(.subheadline, weight: .semibold))
                .foregroundColor(Color.SubtitleText)
                .textCase(.uppercase)
                .accessibilityAddTraits(.isHeader)

            Spacer(minLength: 8)

            trailing
        }
        .padding(.horizontal, .settingsRowInset)
        .padding(.bottom, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }
}

extension SettingsSectionHeader where Trailing == EmptyView {
    init(_ title: LocalizedStringKey) {
        self.init(title) { EmptyView() }
    }
}

struct SettingsSectionFooter: View {
    let text: Text

    init(_ text: LocalizedStringKey) {
        self.text = Text(text)
    }

    init(verbatim text: String) {
        self.text = Text(text)
    }

    var body: some View {
        text
            .font(.app(.footnote, weight: .medium))
            .foregroundColor(Color.SubtitleText)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, .settingsRowInset)
            .padding(.top, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }
}
