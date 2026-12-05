//
//  ChartTimeFrame.swift
//  Bonsai
//
//  Created by Rafael Soh on 3/6/22.
//

import Foundation

enum ChartTimeFrame: String, CaseIterable {
    case day, week, month, year, custom

    var periodType: Int? {
        switch self {
        case .day: return 0
        case .week: return 1
        case .month: return 2
        case .year: return 3
        case .custom: return nil
        }
    }

    static let insightsOptions: [Self] = [.week, .month, .year]
}
