//
//  ChartTimeFrame.swift
//  Bonsai
//
//  Created by Rafael Soh on 3/6/22.
//

import SwiftUI

enum ChartTimeFrame: String, CaseIterable {
    case day, week, month, quarter, year, custom

    /// As the time frame menus show it.
    var title: LocalizedStringKey {
        switch self {
        case .day: return "Day"
        case .week: return "Week"
        case .month: return "Month"
        case .quarter: return "Quarter"
        case .year: return "Year"
        case .custom: return "Custom"
        }
    }

    /// The `InsightsPeriod` type, or nil for a custom range, which has no fixed length.
    var periodType: Int? {
        switch self {
        case .day: return 0
        case .week: return 1
        case .month: return 2
        case .quarter: return InsightsPeriod.quarterType
        case .year: return 3
        case .custom: return nil
        }
    }

    static let insightsOptions: [Self] = [.week, .month, .quarter, .year, .custom]

    static let logOptions: [Self] = [.day, .week, .month, .year, .custom]
}
