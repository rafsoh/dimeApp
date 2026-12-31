//
//  AgentSettings.swift
//  DimeMac
//
//  Settings > Agents: connecting one. How far each can go and what they changed are on the Agents page, which is in the
//  sidebar once one is connected.
//

import SwiftUI

struct AgentSettings: View {
    var body: some View {
        SettingsGroup(title: "Connect an Agent") { ConnectAgents().padding(.vertical, 6) }
    }
}
