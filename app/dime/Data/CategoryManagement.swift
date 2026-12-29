//
//  CategoryManagement.swift
//  dime
//
//  Adding, editing and reordering categories, with the iPhone's checks: a name and an emoji, neither used by another
//  category of the same kind. The Mac's category sheet and Categories settings save through this.
//

import CoreData
import Foundation

struct CategoryProblem: Error, Equatable {
    let reason: CategoryError
}

extension DataController {
    /// Adds a category after the others of its kind. `colour` is only for expenses: every income category is green.
    func addCategory(name: String, emoji: String, colour: String, income: Bool) -> Result<Category, CategoryProblem> {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let problem = categoryCheck(name: trimmed, emoji: emoji, income: income).error
        guard problem == .none else { return .failure(CategoryProblem(reason: problem)) }
        // Worked out before inserting, or the new category counts itself.
        let order = (getAllCategories(income: income).map(\.order).max() ?? -1) + 1

        let category = Category(context: container.viewContext)
        category.id = UUID()
        category.name = trimmed
        category.emoji = emoji
        category.colour = income ? "#76FBB0" : colour
        category.income = income
        category.dateCreated = Date.now
        category.order = order
        save()
        return .success(category)
    }

    /// Changes a category's name, emoji and, for expenses, colour. Its transactions, budget and place stay.
    func updateCategory(_ category: Category, name: String, emoji: String, colour: String) -> Result<Category, CategoryProblem> {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let problem = categoryCheckEdit(name: trimmed, emoji: emoji, toEdit: category).error
        guard problem == .none else { return .failure(CategoryProblem(reason: problem)) }

        category.name = trimmed
        category.emoji = emoji
        if !category.income { category.colour = colour }
        save()
        return .success(category)
    }

    /// Puts the categories of one kind in the order of `ids`, numbered from 0. Only `order` is written. Any that
    /// aren't in `ids`, such as one that just arrived from another device, keep their order after the rest.
    func reorderCategories(_ ids: [NSManagedObjectID], income: Bool) {
        let current = getAllCategories(income: income)
        let listed = ids.compactMap { id in current.first { $0.objectID == id } }
        let others = current.filter { !ids.contains($0.objectID) }
        for (index, category) in (listed + others).enumerated() where category.order != Int64(index) {
            category.order = Int64(index)
        }
        save()
    }
}
