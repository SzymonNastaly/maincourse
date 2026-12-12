# Shopping list sync on iOS

Ordinary additions work offline. A [recipe review with removals](shopping-list.md#adding-a-recipe) waits for the server to confirm the entire change. A failed request keeps the review open. Retrying uses the same item IDs.

`ShoppingListRepository` applies each response in one SwiftData transaction. Only a complete list can tell us that a row disappeared.

- `.additions` updates the returned rows and leaves everything else alone.
- `.snapshot` reconciles a refresh or a confirmed review. Missing synced rows go away. Local changes waiting to upload survive unless the cook specifically removed those rows.

A check made while a new item is uploading still needs to sync, even if the server replies with the item unchecked.
