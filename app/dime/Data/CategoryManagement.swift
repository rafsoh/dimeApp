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

    /// Of the categories onboarding added (`seeded`, their ids), deletes the unused ones that repeat an older category.
    /// Only an older one counts: two devices set up together both do this, and each would otherwise delete its own
    /// and leave neither. True if any went.
    @discardableResult
    func deleteRepeatedStartingCategories(_ seeded: Set<String>) -> Bool {
        let request: NSFetchRequest<Category> = Category.fetchRequest()
        guard let all = try? container.viewContext.fetch(request) else { return false }
        let isSeeded: (Category) -> Bool = { $0.id.map { seeded.contains($0.uuidString) } ?? false }
        let isOlder: (Category, Category) -> Bool = { first, second in
            let firstDate = first.dateCreated ?? .distantPast
            let secondDate = second.dateCreated ?? .distantPast
            // Both devices have to agree, so a tie goes by id.
            return firstDate == secondDate ? (first.id?.uuidString ?? "") < (second.id?.uuidString ?? "") : firstDate < secondDate
        }
        let others = all.filter { !isSeeded($0) }
        // A starting category the person already put in a group is theirs now.
        let grouped = CategoryGroups.listedCategoryIDs(in: container.viewContext)

        let repeated = all.filter { category in
            // Its budget would be deleted with it, and its templates would lose their category.
            guard isSeeded(category), category.transactionCount == 0, category.budget == nil, (category.templates?.count ?? 0) == 0,
                  !(category.id.map(grouped.contains) ?? false)
            else { return false }

            return others.contains {
                $0.income == category.income && ($0.wrappedName == category.wrappedName || $0.wrappedEmoji == category.wrappedEmoji)
                    && isOlder($0, category)
            }
        }
        for category in repeated {
            deleteCategory(category, fate: .move(to: nil))
        }
        return !repeated.isEmpty
    }
}
