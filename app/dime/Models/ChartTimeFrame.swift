//
//  ChartTimeFrame.swift
//  Bonsai
//
//  Created by Rafael Soh on 3/6/22.
//

import Foundation

enum ChartTimeFrame: String, CaseIterable {
    case day, week, month, quarter, year, custom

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
