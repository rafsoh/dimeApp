# Local-first sync preview

The debug argument `-localFirstSyncPreview` opens a separate SQLite database on iOS 17 and later. Use a development-signed build, two test devices and disposable data. Launch both with the argument and sign in to the same iCloud test account. The preview refreshes on launch, foregrounding and local saves. It uses the private `DimeLocalFirstPreview-v1` zone and the `DimeLocalRecord` type with an encrypted `payload` field. The app's regular database and the extensions continue using the existing sync path.

CloudKit record names combine the entity and its stable UUID. The local store keeps its own rows. A checkpoint records confirmed CloudKit versions, incoming changes awaiting application and the CloudKit cursor. The engine imports after validating referenced accounts and categories. It keeps simultaneous edits in their respective copies. A deleted CloudKit record or zone queues surviving local records for upload. The checkpoint binds to one iCloud identity, so switching accounts pauses sync.

Test an offline expense, delayed category and account arrival, simultaneous edits to one expense, a CloudKit zone reset and switching to a different test account. Relaunch the receiving app after sending. Verify the SQLite entries as well as Insights and test interrupted saves or checkpoints before relying on the preview for recovery.

## Release gates

The migration preparation makes a WAL-inclusive SQLite copy and checks entity counts while preserving the source. Shipping a cutover requires a durable store-selection decision shared with the widget and intents, plus legacy catch-up through the final writes. Existing distinct-UUID duplicates need review and a repair flow that preserves transactions and relationships. Explicit delete intents, confirmation for bulk deletes, account relinking, conflict review and upload status belong in the production activation flow. The current preview preserves local data on undeclared deletes and leaves legacy CloudKit records in their existing format.
