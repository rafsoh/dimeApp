//
//  FilterType.swift
//  Bonsai
//
//  Created by Rafael Soh on 3/6/22.
//

import Foundation

enum FilterType: String, CaseIterable {
    case all = "all entries"
    case type = "by type"
    case date = "by date"
    case category = "by category"
    case account = "by account"
    case tag = "by tag"
    case recurring
    case upcoming

    static var imageDictionary: [FilterType: String] = [
        .all: "square.text.square.fill",
        .type: "centsign.circle.fill",
        .date: "calendar",
        .category: "circle.grid.2x2.fill",
        .account: AccountSymbol.filled,
        .tag: "number",
        .recurring: "repeat.circle.fill",
        .upcoming: "sun.min.fill"
    ]
}

enum EntryKind: Hashable {
    case expense, income, transfer
}
