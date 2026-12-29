# Category groups

A group is a folder of categories, such as "Food & drink" holding Food, Groceries and Coffee. Transactions are still
logged to categories. A group only adds its categories up, in Insights, budgets, filters and widgets.

This document is the plan and the contract for the feature. Anything that changes a rule here changes this file too.

## Product rules

1. **Groups only add data.** Making, editing, reordering or removing a group never changes, moves or deletes a
   transaction, a category's name, emoji, colour or type, an account, a balance, or an existing category budget. The
   only existing field a group operation may write is `Category.order`, which reordering already writes today.
2. **One level.** A group holds categories. It can't hold a group.
3. **Never empty.** A group is made from at least one ticked category. The last category can't be taken out of a
   group: the person ungroups instead. When the person deletes a group's last category from the delete sheet, or
   moves it to another group, the group is removed after saying so. Deletes the app makes by itself (starter
   categories repeated by iCloud, onboarding chips) never remove a group.
4. **A category is in at most one group.** Picking a category that is in another group moves it.
5. **Expense and income groups are separate**, like categories. A group only holds categories of its own type.
6. **Ungrouped categories are not a group.** There is no "Everything else" or "Other" group anywhere.
7. **Ungroup keeps everything.** Its categories stay where the group was, with all their transactions and budgets.
   Only the group's own budget goes.
8. **No emoji for groups.** A group has a name and a colour. In rows it shows a folder in its colour. At large sizes
   (its sheet, the naming sheet) the icon fills with its categories' emojis: 1 large, 2 side by side, 3 as two plus
   one, 4 as 2×2, 5 or more as three and "+n".
9. **Tap in, don't unfold**, on iPhone and iPad: Insights and budgets show a group as one row or card with its split,
   and tapping opens the group. Rows that unfold in place are Mac only. The Insights group page has no budget on it.
10. **Nothing changes for someone with no groups.** Every screen looks exactly as today until a group exists.

## Data model (`MainModel 10`)

Three new entities. No existing entity gains or loses an attribute or relationship.

### `CategoryGroup`

| Attribute | Type | Notes |
| --- | --- | --- |
| `id` | UUID | |
| `name` | String | |
| `colour` | String | A hex colour such as `#F0973C`, as `Category.colour`. Nil shows the first category's colour. |
| `income` | Boolean | |
| `dateCreated` | Date | |
| `memberships` | to-many `GroupMembership`, cascade | |
| `budget` | to-one `GroupBudget`, cascade | |

All optional with no default, as CloudKit requires. Nothing else is added now. A later version can add an optional
field (an emoji, for instance) the same way.

**Why no `order` on the group.** Every path that makes a category today (the editor, suggestions, onboarding, the
Mac, CSV import, restore, and 3.2 itself) sets "last + 1" without knowing about groups, and 3.2's reorder renumbers
categories by index. A separate group order would collide with all of them. Instead a group sits where its first
live member sits (lowest `Category.order`), and its members follow in their own order. Reordering in this version
keeps a group's members contiguous in `Category.order`, so 3.2 shows them together. Ties sort by `dateCreated`,
then id.

### `GroupMembership`

One record for each category in a group.

| Attribute | Type | Notes |
| --- | --- | --- |
| `id` | UUID | Breaks ties. |
| `categoryID` | UUID | `Category.id`. Order inside the group comes from `Category.order`. |
| `dateAdded` | Date | The latest move wins when two groups claim a category. |
| `group` | to-one `CategoryGroup`, nullify | |

**Why a record each, not a list on the group.** iCloud keeps the last write to a field. With one list, adding Coffee
on the iPhone and Groceries on the Mac before they synced would drop one of them, and the group's budget would be
wrong. As records, both stay.

**Why not a field on `Category`.** Older app versions don't have it. Whether `NSPersistentCloudKitContainer` on an
older version keeps a field it doesn't know when it re-exports a record it edited is not verified (see
`multi-currency.md`, "Sync and older versions"). If it doesn't, an iPhone still on 3.2 renaming a category would take
it out of its group. Older versions never write these records. `categoryID` is an id and not a relationship, so
`Category` doesn't change.

### `GroupBudget`

Mirrors `Budget`'s attributes (`id`, `amount`, `type`, `startDate`, `dateCreated`, `accountScope`,
`rolloverEnabled`, `rolloverBalance`, `rolloverAnchor`) plus a to-one `group` (inverse of `CategoryGroup.budget`,
nullify).

**Why not a `Budget` with no category.** Released versions force-unwrap `budget.category`
(`DataController.rolloverCarryIn`, `DataController.swift:4107`). A category-less `Budget` arriving through iCloud
would crash every iPhone still on 3.2. A new entity is invisible to them.

## Reading groups: one resolver

Every screen asks `CategoryGroups.resolve(groups:categories:memberships:)` (pure, in `Data/CategoryGroups.swift`), never the raw
memberships. It returns, per type:

- the groups in order, each with its **live members**: ids that name an existing category of the group's type,
  first occurrence only;
- `groupOf[categoryID]`: at most one group per category. When two groups list a category (two devices moved it at
  once, or a merge), the latest `dateAdded` has it, then the smaller membership id;
- the top-level list: groups (at their first member's position) and ungrouped categories, by `Category.order`, then
  `dateCreated`, then id; members inside their group in the same order.

A group with no live members is **hidden, not deleted**. During an iCloud import a group can arrive before its
categories, and deleting it then would lose it on every device. Hidden groups take no part in totals, filters, pickers,
budgets, widgets or Shortcuts, and neither do their budgets.

**Editing never rewrites membership from what this device holds.** An edit adds the ids the person ticked and
removes only the ones the person took out, from every group that lists them. Ids that name no category
here keep their record, because the category may still be on its way from iCloud. A group whose members were deleted
for good (say, on 3.2) stays hidden forever; Erase All Data removes it. That leftover record is accepted.

Nothing writes to the store on launch, on import, or while reading. This is the lesson of the main-currency bug
(PR 398: a first launch wrote a default over synced data) and the Mac onboarding duplicates (PR 400 recheck O1/O2:
setup re-ran and added balances on top of synced ones). Group writes happen only on an explicit action by the person.

## Totals

- A group's spending is the sum of its live members' spending, from the same predicates and `CurrencyConverter`
  totals that categories use. Each transaction has at most one category and each category at most one group, so a
  transaction is counted once. Tested by comparing a group's total with the sum of its categories' totals, and the
  sum of all top-level rows with the period total.
- Transfers, excluded currencies and split rules follow the category code paths unchanged.
- A group budget's spending is its members' spending in the budget's period and account scope.
- The rollover code treats "no category" as "all spending" (the overall budget). So `BudgetRollover.spendingPredicate`,
  `rolloverCarryIn` and `budgetLeftover` take a required scope predicate (`category == X` or `category IN members`)
  instead of `Category?`. One rollover implementation serves both kinds; group code never copies it.
- Changing a group's membership changes what its budget counted since `rolloverAnchor`, so the carry is locked
  first (`rolloverBalance` and `rolloverAnchor`), as editing a budget's shape does today.
- A group budget can sit beside budgets on its own categories. The overall budget is unchanged.
- A budget can't switch between a category and a group: that is delete and make a new one.

## Older versions, sync and backups

| Situation | What happens |
| --- | --- |
| 3.2 or earlier on another device | Sees no groups. Categories sort by `Category.order`, which this version keeps in the flattened list order (group position, then its members), so the old list still reads sensibly. |
| 3.2 renames, recolours or reorders a category | Membership is untouched (it has its own records). |
| 3.2 deletes a grouped category | Its id goes stale and is ignored. If it was the last one, the group is hidden. |
| 3.2 creates a category | It is ungrouped. |
| Two devices move the same category to different groups | Both memberships stay; the latest move has it, the same on every device. |
| Two devices change different categories of one group | Both changes count. |
| Two devices each take out one of a group's last two categories | The group is left with none, so it and its budget are hidden. Its categories and transactions stay. Accepted: cleaning it up would mean writing during an import. |
| Two devices make a group with the same name | Both groups exist. Nothing merges automatically. |
| A group syncs before its categories | Hidden until they arrive. |
| Backup from this version restored on 3.2 | Refused if it has groups (format 5), as today for newer formats. A backup with no groups stays format 4 and restores anywhere. |
| Backup from 3.2 restored here | Restores with no groups. |
| Android | Reads format 5 for everything but the groups, which it has no place for yet, and still writes format 4. Moving iPhone to Android to iPhone loses the groups, never a category, transaction or budget. |

Backup format 5 adds `groups`: each has id, name, colour, income, dateCreated, `memberRefs` and an optional `budget`
(the group budget's own fields), written only when a group exists. Member refs use the backup's category refs and are remapped through the restore's category
matching (by id, then name, then emoji), so they point at the live categories. Restoring never changes existing
objects: a group whose id already exists is skipped, members already claimed by a live group are dropped, and a group
left with none is skipped. Group budgets never go through `BudgetRecord`.

CSV export appends a `Group` column after the existing columns, only when a group exists. CSV import still treats
"group" as a category keyword for other apps' files; it skips Dime's own `Group` column only when the header row is
Dime's export (a `Category` column is also present), as it does for `Primary Amount`.

## Places that must know the new entities

`deleteAll` and the delete counts in `saveChanges` (Erase All Data), `integrityCounts`, `StoreSnapshot.recordCounts`,
backups, the demo seeds (`seedDemoData`, `MacDemo`) behind DEBUG launch arguments only, `StoreCheckView`. The merge
policy, history tracking and the iCloud-off store copy need nothing.

`Onboarding.removeRepeatedStartingCategories` and its Mac twin skip a starter category that a group lists.

### CloudKit schema

The new record types sync as `CD_CategoryGroup`, `CD_GroupMembership` and `CD_GroupBudget`. A Production schema deploy is permanent:
record types and fields can't be deleted, renamed or retyped afterwards. So, before any TestFlight build with
`MainModel 10`:

1. The model is reviewed. Rafael chose on 29 December 2026 to skip a two-device sync test, so sync conflicts are
   covered only by the tests that imitate them, and real sync is first seen in TestFlight.
2. A Debug build runs with `-initializeCloudKitSchema` (sync on, signed in) until "Initialized the CloudKit schema".
3. In the CloudKit Console, Development shows exactly the record types and fields listed in this document, nothing
   else; then Deploy Schema Changes to Production.

A build whose schema isn't deployed fails to export groups, and only groups.

## Where groups appear

| Surface | Change |
| --- | --- |
| Settings › Categories (iPhone, iPad) | One flat `ForEach` of rows: groups among ungrouped categories, members indented with row insets. New opens New Category / New Group. Select mode makes a group, with the folder-fill motion. Group sheet edits it. Long-press menus and VoiceOver actions: Move to Group, Remove from Group. Reorder folds each group into one row, so a group moves with its members; membership changes through the menus and the group sheet, not by dropping (SwiftUI's `onMove` moves one row within one `ForEach`). |
| Category picker (new transaction, edit, quick add, receipt scan) | None and ungrouped categories first with no heading, then one section per group. Unchanged with no groups. |
| Log filter | `CategorySlice` gains a group case (`category IN members`). The filter picker returns a category or a group; a "Whole group" tile picks the group. Empty state says so for a group. |
| Log search | A new suggestion row: typing a group's name offers its filter. Results stay real text matches only. |
| Insights | "By category" shows a group as one row with its share; tapping opens the group page (the category page's layout, with the breakdown by category, no budget). |
| Insights bar tap | The `.categoryBucket` route opens a group page for a group row. |
| Budgets (Plan) | New Budget offers groups and categories as tiles of the same width (the horizontal strip lists groups in top-level order). A group budget card shows its split; tapping opens it (`BudgetDetailRoute.group`). Reorder of cards accepts group budgets. |
| Delete Category | The delete sheet and the edit alert's delete say when deleting removes a group's last category. |
| Widgets | Insights widget ranks top-level rows (groups count as one, summed from category totals). Budget widget and Lock Screen budget widget can show a group budget (SiriKit intent config included). |
| Apple Watch | The iPhone sends categories in picker order. `WatchSummary` gains nothing required. |
| Shortcuts | A group budget is a `BudgetEntity` (shown as its name, no emoji). Get Insights still works by category. New Transaction still takes a category. |
| CSV, backups | As above. |
| Mac | Transaction editor picker, Log right-click Category menu, Log filter keyed by id (not name), Insights "By category" row that unfolds in place, Plan new-budget list and group budgets, Quick Add. |
| Unchanged | Recent transactions and Quick Add widgets, auto-categoriser, suggested transactions, receipt scan, notifications, onboarding. |
| Android | Backup compatibility first; UI after the iOS release. |
| Onboarding | Unchanged. No groups are made for anyone. |

## The Mac

- **Settings > Categories**: one list, each group with its categories indented under it. Dragging uses
  `CategoryGroups.moving`: dropped between a group's lines a category joins it, dropped after the last line it stays
  out, and a group brings its categories and never lands inside another. Taking the last category out asks first,
  since the group goes. A group opens in place like a category, and New Group needs a name and one ticked category.
- **Insights**: `InsightsFigures.grouped` adds each group's rows into one after the figures are made, so totals can't
  change. An open group shows its categories in the table's own columns.
- **Plan**: group budgets are rows like category budgets, first in the list. An open one shows what each category
  spent. Earlier periods count the categories in the group now, since past membership isn't kept.
- **Log**: the filter holds an id, not a name, so a group and a category with one name don't mix. Search also finds a
  group's name.
- **Menus** that pick a category list ungrouped ones first, then each group under its name.

## Delivery

Built on `claude/project-thread-li9x19` in one commit per topic, as a draft PR off `main`, not merged before 3.2.5 has
shipped. Order: model and resolver with tests; Categories list and group sheet; picker; Log; Insights; budgets;
widgets, Watch, Shortcuts; CSV and backups; Mac; Android backup compatibility. Each step gets Mac-built
screenshots before the next.

## Tests written before the code

- Migration: every earlier model version's fixture opens under `MainModel 10` with every transaction, category,
  budget and account value unchanged (extends `StoreMigrationTests`).
- **Groups only add**: every group operation (make, rename, recolour, add, take out, move, reorder, ungroup, delete a
  member, delete the last member, make and delete a group budget) leaves every `Transaction`, `Account`, `Budget`,
  `MainBudget`, `TemplateTransaction` and every `Category` attribute except `order` byte-for-byte equal.
- Resolver: stale ids, duplicate ids, a category in two groups (same winner whatever the fetch order), wrong-type
  ids, all members gone (hidden, not deleted), group arriving before its categories.
- Totals: group total equals the sum of its categories; top-level rows add up to the period total; with transfers,
  foreign currencies and missing rates.
- Never empty: taking out or moving the last member is refused; deleting it removes the group.
- Backups: format 5 round trip; format 4 restores with no groups; restoring twice adds nothing.
- CSV: the `Group` column appears only with groups; importing an export ignores it.
- Order: reordering keeps `Category.order` in flattened list order, so an older version's list matches; a category
  made with "last + 1" lands at the end; ties sort the same on every device.
- Rollover: a group budget's carry counts only its members, never all spending.
- Restore: member refs remap to live categories; a restored group never takes a category from a live group.
- Ids in mixed case resolve the same.

## Accessibility, right-to-left and translations

- VoiceOver actions on rows for everything a drag or long-press does. Member rows say which group they are in.
  Group rows and tiles say "Food & drink, group, 3 categories". Picker group headers are headers for the rotor.
- Text caps match the screen they sit in (`.xxxLarge` in the list and picker), with `lineLimit(1)` on headers; the
  folder collage and indents use `@ScaledMetric`.
- Indents use leading insets only; "+n" in the collage sits on the leading side, so both flip in Arabic, Hebrew and
  Urdu.
- New strings go into all 45 `Localizable.strings`; every count goes into `Localizable.stringsdict` as a plural;
  names go in with `%@`, never by joining strings.

## Performance

One `@FetchRequest<CategoryGroup>` per screen, resolved once and passed down; never per row or tile. Group totals are
built from the category totals Insights already computes (`InsightsDashboardData`), and the group page uses one
`IN` fetch. Widgets sum category totals rather than refetching. `CategoryGroups.swift` joins the widget, intent, Mac
and Watch targets.

## Moving a group's last categories

Moving categories (by ticking them into a new or another group, or with Move to Group) can leave a group with none,
which removes it. When that group has a budget, the person is asked first ("Remove X and its budget?"); without a
budget it goes, and a toast says so. Ungrouping also frees its categories from a hidden duplicate group (one made on
another device at the same time that lost them in sync), so it can't come back holding them.
