# Local-first sync preview

The debug argument `-localFirstSyncPreview` opens a separate SQLite database on iOS 17 and later. Use a development-signed build, two test devices and disposable data. Launch both with the argument and sign in to the same iCloud test account. The preview refreshes on launch, foregrounding and local saves. It uses the private `DimeLocalFirstPreview-v1` zone and the `DimeLocalRecord` type with an encrypted `payload` field. The app's regular database and the extensions continue using the existing sync path.

CloudKit record names combine the entity and its stable UUID. The local store keeps its own rows. A checkpoint records confirmed CloudKit versions, incoming changes awaiting application and the CloudKit cursor. The engine imports after validating referenced accounts and categories. The checkpoint binds to one iCloud identity, so switching accounts pauses sync.

How incoming changes are applied:

- Edits are merged field by field against the last copy both devices agreed on. An amount changed on one device and a note changed on the other both survive, and the merged record is uploaded. A record is held for review only when the same field changed to different values on both sides.
- A record that can't be applied, such as one with a field this build doesn't know, stays in the inbox. The rest still sync. The record is applied only after it has been fully read, so a failure leaves the local row unchanged. A missing optional value, including the `income` and `green` Booleans that have no default, clears that field.
- A local row that can't be encoded, such as a non-finite amount, is neither uploaded nor overwritten. Other rows still sync.
- A server record this build can't read (a newer format, or a payload that doesn't decode) is kept in the checkpoint as it is. It's never uploaded over, and it's read again on each pass, so a later build picks it up.
- Rows without a UUID are given one, derived from their object URI, the first time they sync. That's the same value they were keyed by before, so already-uploaded rows keep their record.
- When another save collides with an import save, the pass is retried up to five times before sync pauses.

How a deleted zone is handled:

- **Deleted by the person** in Settings › Apple Account › iCloud (a `purged` zone, or `userDeletedZone` from CloudKit): uploads stop, so their deletion isn't undone, and local data stays. Launch with `-localFirstSyncResumeUploads` to lift the pause until there's a setting for it.
- **Missing for another reason** (`zoneNotFound`, encryption keys reset, or removed by a device): surviving local records are queued for upload again.

Test an offline expense, delayed category and account arrival, edits to different fields of one expense on each device (both should survive), edits to the same field (held), a CloudKit zone reset, deleting Dime's data in iCloud settings (uploads should stop) and switching to a different test account. Relaunch the receiving app after sending. Verify the SQLite entries as well as Insights and test interrupted saves or checkpoints before relying on the preview for recovery.

## Release gates

The migration preparation makes a WAL-inclusive SQLite copy and checks entity counts while preserving the source. Shipping a cutover requires a durable store-selection decision shared with the widget and intents, plus legacy catch-up through the final writes. Existing distinct-UUID duplicates need review and a repair flow that preserves transactions and relationships. Explicit delete intents, confirmation for bulk deletes, account relinking, conflict review and upload status belong in the production activation flow. The current preview preserves local data on undeclared deletes and leaves legacy CloudKit records in their existing format.
