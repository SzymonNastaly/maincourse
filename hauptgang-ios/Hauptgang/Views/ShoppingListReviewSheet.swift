import SwiftUI

struct ShoppingListReviewSheet: View {
    @Environment(\.dismiss) private var dismiss

    let recipeId: Int
    let shoppingListViewModel: ShoppingListViewModel

    @State private var items: [ShoppingListDraftItem]
    @State private var checkedSectionExpanded = true
    @State private var review: [ShoppingListOrigin]?
    @State private var isSaving = false
    @State private var saveError: String?

    init(
        recipeId: Int,
        initialItems: [ShoppingListDraftItem],
        shoppingListViewModel: ShoppingListViewModel
    ) {
        self.recipeId = recipeId
        self.shoppingListViewModel = shoppingListViewModel
        self._items = State(initialValue: initialItems)
    }

    private var uncheckedItems: [ShoppingListDraftItem] {
        self.items.filter { !$0.isChecked }
    }

    private func displayItems(checked: Bool) -> [ShoppingListDisplayItem] {
        self.items.filter { $0.isChecked == checked }.map { item in
            ShoppingListDisplayItem(
                id: item.id.uuidString,
                name: item.name,
                details: item.details,
                isChecked: item.isChecked,
                onTap: { self.toggleItem(item) },
                onDelete: nil
            )
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Theme.Spacing.md) {
                    if self.review == nil, let saveError {
                        Text(saveError).foregroundStyle(Color.mcDanger)
                    }

                    Text("Common staples are excluded by default. Include anything you need.")
                        .font(.subheadline)
                        .foregroundStyle(Color.mcBody)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    ShoppingListSectionsContent(
                        uncheckedItems: self.displayItems(checked: false),
                        checkedItems: self.displayItems(checked: true),
                        checkedSectionExpanded: self.$checkedSectionExpanded
                    ) {
                        EmptyView()
                    }
                }
                .padding(.horizontal, Theme.Spacing.lg)
                .padding(.vertical, Theme.Spacing.lg)
            }
            .readableContentWidth()
            .background(Color.mcCanvas.ignoresSafeArea())
            .navigationTitle("Add to Shopping List")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(item: self.$review) { groups in
                CurrentShoppingListPreview(
                    groups: groups, addCount: self.uncheckedItems.count,
                    isSaving: self.isSaving, saveError: self.saveError, onAdd: self.add
                )
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") {
                        self.dismiss()
                    }
                    .disabled(self.isSaving)
                }

                ToolbarItem(placement: .topBarTrailing) {
                    Button("Add \(self.uncheckedItems.count)", action: self.confirmAdd)
                        .disabled(
                            self.uncheckedItems.isEmpty ||
                                self.isSaving ||
                                !self.shoppingListViewModel.hasCompletedShoppingListRefresh
                        )
                }
            }
        }
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(self.isSaving)
    }

    private func toggleItem(_ item: ShoppingListDraftItem) {
        guard let index = self.items.firstIndex(where: { $0.id == item.id }) else {
            return
        }

        withAnimation(.snappy(duration: 0.25)) {
            self.items[index].isChecked.toggle()
        }
    }

    private func confirmAdd() {
        self.saveError = nil
        if self.shoppingListViewModel.needsReviewBeforeAddingRecipeIngredients() {
            self.review = ShoppingListOrigin.groups(of: self.shoppingListViewModel.items)
        } else {
            self.add(removing: [])
        }
    }

    private func add(removing ids: [String]) {
        guard !self.isSaving else { return }
        self.isSaving = true
        self.saveError = nil
        Task {
            let saved = await self.shoppingListViewModel.addIngredientsFromRecipe(
                self.uncheckedItems, sourceRecipeId: self.recipeId, removing: ids
            )
            if saved {
                self.finishAddition()
            } else {
                self.isSaving = false
                self.saveError = String(localized: "Couldn’t confirm the update. Check your list and try again.")
            }
        }
    }

    private func finishAddition() {
        let listIsWorthReminding =
            self.shoppingListViewModel.uncheckedItems.count >= ShoppingListView.notificationPromptThreshold
        HapticManager.shared.notification(.success)
        self.dismiss()

        // Unlike the typed path, this is one deliberate button press with no keyboard in
        // the way, so asking right after the sheet closes is fair game.
        if listIsWorthReminding {
            Task { await PushNotificationService.shared.promptForAuthorization() }
        }
    }
}

#Preview {
    ShoppingListReviewSheet(
        recipeId: 1,
        initialItems: [
            ShoppingListDraftItem(name: "Onions", details: "2"),
            ShoppingListDraftItem(name: "Parsley", details: "1 bunch"),
            ShoppingListDraftItem(name: "Pasta", details: "500g", isChecked: true)
        ],
        shoppingListViewModel: ShoppingListViewModel()
    )
}
