import SwiftData
import SwiftUI

/// What is still to buy, grouped by where it came from, so the cook can decide
/// whether the list is leftovers from a cooked recipe or things they still need.
struct ShoppingListOrigin: Identifiable, Equatable {
    enum Source: Hashable {
        /// Typed in by hand on one calendar day.
        case manual(day: Date)
        case recipe(id: Int)

        var sortKey: String {
            switch self {
            case let .manual(day): "manual.\(day.timeIntervalSince1970)"
            case let .recipe(id): "recipe.\(id)"
            }
        }
    }

    struct Item: Identifiable, Equatable {
        let id: String
        let name: String
        let details: String?
    }

    let source: Source
    /// When the newest item in the group was added.
    let addedAt: Date
    let items: [Item]

    var id: Source {
        self.source
    }

    /// Groups unchecked items by recipe, and manual items by the day they were added,
    /// newest group first. Items keep their order from `items`.
    static func groups(
        of items: [PersistedShoppingListItem],
        calendar: Calendar = .current
    ) -> [ShoppingListOrigin] {
        let unchecked = items.filter { !$0.isChecked }
        let bySource = Dictionary(grouping: unchecked) { item -> Source in
            item.sourceRecipeId.map(Source.recipe) ?? .manual(day: calendar.startOfDay(for: item.createdAt))
        }
        return bySource.map { source, members in
            ShoppingListOrigin(
                source: source,
                addedAt: members.map(\.createdAt).max() ?? .distantPast,
                items: members.map { Item(id: $0.clientId, name: $0.name, details: $0.details) }
            )
        }
        // Equal times are rare but real (a recipe and a manual item from one sync);
        // the source breaks the tie so cards don't swap places between redraws.
        .sorted { ($0.addedAt, $1.source.sortKey) > ($1.addedAt, $0.source.sortKey) }
    }
}

/// Shown before adding a recipe's ingredients to a list that has items older than a
/// day and a half. Items are read-only; whole groups can be marked for removal, which
/// only happens when the cook confirms.
struct CurrentShoppingListPreview: View {
    @Environment(\.modelContext) private var modelContext

    let items: [PersistedShoppingListItem]
    let addCount: Int
    let isReplacing: Bool
    let replacementError: String?
    /// Receives the items in the groups marked for removal.
    let onKeep: ([PersistedShoppingListItem]) -> Void
    let onClear: () -> Void

    @State private var recipeNames: [Int: String] = [:]
    @State private var removing: Set<ShoppingListOrigin.Source> = []

    private var groups: [ShoppingListOrigin] {
        ShoppingListOrigin.groups(of: self.items)
    }

    var body: some View {
        let groups = self.groups
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                    Text("\(groups.reduce(0) { $0 + $1.items.count }) items still to buy")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(Color.mcInk)
                        .accessibilityAddTraits(.isHeader)
                    Text("Keep the list if you still need these, or clear it and start fresh.")
                        .font(.subheadline)
                        .foregroundStyle(Color.mcBody)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                ForEach(groups) { group in
                    OriginCard(
                        group: group,
                        title: self.title(for: group.source),
                        isRemoving: self.removing.contains(group.source)
                    ) {
                        withAnimation(.snappy(duration: 0.25)) {
                            if self.removing.remove(group.source) == nil {
                                self.removing.insert(group.source)
                            }
                        }
                    }
                }
            }
            .padding(Theme.Spacing.lg)
        }
        .readableContentWidth()
        .background(Color.mcCanvas.ignoresSafeArea())
        .safeAreaInset(edge: .bottom) {
            self.actions(groups)
        }
        .navigationTitle("Your Shopping List")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(self.isReplacing)
        .onChange(of: self.replacementError) { _, error in
            if let error {
                AccessibilityNotification.Announcement(error).post()
            }
        }
        .task(id: groups.map(\.id)) {
            self.recipeNames = self.fetchRecipeNames(for: groups)
        }
    }

    private func actions(_ groups: [ShoppingListOrigin]) -> some View {
        VStack(spacing: Theme.Spacing.sm) {
            if let replacementError {
                Text(replacementError)
                    .font(.subheadline)
                    .foregroundStyle(Color.mcDanger)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("shopping-list-replacement-error")
            }

            Button {
                self.onKeep(self.itemsToRemove(in: groups))
            } label: {
                if groups.contains(where: { self.removing.contains($0.source) }) {
                    Text("Update list and add \(self.addCount)")
                } else {
                    Text("Keep list and add \(self.addCount)")
                }
            }
            .primaryButton()
            .accessibilityIdentifier("shopping-list-keep-and-add")

            Button(action: self.onClear) {
                HStack(spacing: Theme.Spacing.sm) {
                    if self.isReplacing {
                        ProgressView()
                    }
                    Text("Clear list and add \(self.addCount)")
                        .foregroundStyle(Color.mcDanger)
                }
            }
            .outlineButton()
            .accessibilityIdentifier("shopping-list-clear-and-add")
        }
        .disabled(self.isReplacing)
        .padding(.horizontal, Theme.Spacing.lg)
        .padding(.top, Theme.Spacing.md)
        .padding(.bottom, Theme.Spacing.sm)
        .frame(maxWidth: ReadableContentWidthModifier.maxWidth)
        .frame(maxWidth: .infinity)
        .background {
            Color.mcCanvas
                .overlay(alignment: .top) { Color.mcHairline.frame(height: 1) }
                .ignoresSafeArea()
        }
    }

    private func itemsToRemove(in groups: [ShoppingListOrigin]) -> [PersistedShoppingListItem] {
        let clientIds = Set(
            groups.filter { self.removing.contains($0.source) }.flatMap { $0.items.map(\.id) }
        )
        return self.items.filter { clientIds.contains($0.clientId) }
    }

    private func title(for source: ShoppingListOrigin.Source) -> String {
        switch source {
        case .manual:
            String(localized: "Added by hand")
        case let .recipe(id):
            self.recipeNames[id] ?? String(localized: "From a recipe")
        }
    }

    private func fetchRecipeNames(for groups: [ShoppingListOrigin]) -> [Int: String] {
        let ids = groups.compactMap { group -> Int? in
            if case let .recipe(id) = group.source {
                id
            } else {
                nil
            }
        }
        guard !ids.isEmpty else { return [:] }
        let descriptor = FetchDescriptor<PersistedRecipe>(predicate: #Predicate { ids.contains($0.id) })
        let recipes = (try? self.modelContext.fetch(descriptor)) ?? []
        return Dictionary(recipes.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
    }
}

private struct OriginCard: View {
    let group: ShoppingListOrigin
    let title: String
    let isRemoving: Bool
    let onToggleRemoval: () -> Void

    private var isManual: Bool {
        if case .manual = self.group.source {
            true
        } else {
            false
        }
    }

    private var subtitle: Text {
        if self.isRemoving {
            return Text("\(self.group.items.count) items will be removed")
        }
        return Text(self.group.addedAt, format: .relative(presentation: .named, unitsStyle: .wide))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: Theme.Spacing.sm) {
                Image(systemName: self.isManual ? "pencil" : "fork.knife")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(self.isRemoving ? Color.mcMuted : Color.mcAccent)
                    .frame(width: 18)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: self.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(self.isRemoving ? Color.mcBody : Color.mcInk)
                        .strikethrough(self.isRemoving, color: Color.mcBody)
                        .lineLimit(1)
                    self.subtitle
                        .font(.footnote)
                        .foregroundStyle(self.isRemoving ? Color.mcDanger : Color.mcBody)
                        .lineLimit(1)
                }
                .accessibilityElement(children: .combine)

                Spacer(minLength: Theme.Spacing.sm)

                Button(action: self.onToggleRemoval) {
                    Text(self.isRemoving ? "Undo" : "Remove")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(self.isRemoving ? Color.mcAccent : Color.mcDanger)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(
                            self.isRemoving ? Color.mcAccentTint : Color.mcDangerTint,
                            in: .capsule
                        )
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .accessibilityHint(self
                    .isRemoving ? "" : String(localized: "Removes this group when you add the recipe"))
            }

            if !self.isRemoving {
                WordFlowLayout(wordSpacing: 6, lineSpacing: 6) {
                    ForEach(self.group.items) { item in
                        ItemChip(item: item)
                    }
                }
                .accessibilityElement(children: .combine)
                .transition(.opacity)
            }
        }
        .padding(Theme.Spacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(self.isRemoving ? Color.mcSunken : Color.mcSurface, in: .rect(cornerRadius: Theme.Radius.card))
        .overlay {
            RoundedRectangle(cornerRadius: Theme.Radius.card)
                .stroke(Color.mcHairline, lineWidth: 1)
        }
        .accessibilityElement(children: .contain)
    }
}

private struct ItemChip: View {
    let item: ShoppingListOrigin.Item

    private var label: Text {
        let name = Text(verbatim: self.item.name).foregroundStyle(Color.mcInk)
        guard let details = self.item.details?.trimmingCharacters(in: .whitespacesAndNewlines),
              !details.isEmpty else { return name }
        return name + Text(verbatim: " \(details)").foregroundStyle(Color.mcBody)
    }

    var body: some View {
        self.label
            .font(.subheadline)
            .lineLimit(2)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Color.mcSunken, in: .rect(cornerRadius: Theme.Radius.control))
    }
}

#Preview {
    let day: TimeInterval = 24 * 60 * 60
    let items = [
        PersistedShoppingListItem(clientId: "1", name: "Dish soap", createdAt: Date().addingTimeInterval(-3 * day)),
        PersistedShoppingListItem(clientId: "2", name: "Coffee beans", createdAt: Date().addingTimeInterval(-3 * day)),
        PersistedShoppingListItem(
            clientId: "3", name: "Cherry tomatoes", details: "400 g", sourceRecipeId: 1,
            createdAt: Date().addingTimeInterval(-5 * day)
        ),
        PersistedShoppingListItem(
            clientId: "4", name: "Orzo", details: "300 g", sourceRecipeId: 1,
            createdAt: Date().addingTimeInterval(-5 * day)
        )
    ]
    NavigationStack {
        CurrentShoppingListPreview(
            items: items, addCount: 6, isReplacing: false, replacementError: nil, onKeep: { _ in }, onClear: {}
        )
    }
    .modelContainer(for: [PersistedShoppingListItem.self, PersistedRecipe.self], inMemory: true)
}
