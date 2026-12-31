//
//  FilterType.swift
//  Bonsai
//
//  Created by Rafael Soh on 3/6/22.
//

import Foundation

enum EntryKind: Hashable, CaseIterable {
    case expense, income, transfer

    var name: String {
        switch self {
        case .expense: return String(localized: "Expense")
        case .income: return String(localized: "filter-picker-income")
        case .transfer: return String(localized: "Transfer")
        }
    }
}
