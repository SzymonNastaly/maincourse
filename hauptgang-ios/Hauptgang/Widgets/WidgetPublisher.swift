import Foundation
import os
import UIKit
import WidgetKit

/// Copies what the widgets show into the app group and folds the widget's
/// check-offs back into the shopping list.
@MainActor
final class WidgetPublisher {
    static let shared = WidgetPublisher()

    var activeCookbook: (id: Int, name: String)?

    private let defaults = UserDefaults(suiteName: WidgetShared.appGroup) ?? .standard
    private let appliedMarksKey = "widgetChecksAppliedThrough"
    private var imageTask: Task<Void, Never>?
    private let logger = Logger(subsystem: "app.hauptgang.ios", category: "WidgetPublisher")

    // MARK: Shopping

    func publishShopping(_ items: [PersistedShoppingListItem]) {
        let order = Dictionary(uniqueKeysWithValues: ShoppingCategory.allCases.enumerated().map { ($1, $0) })
        let unchecked = items.filter { !$0.isChecked }.enumerated().sorted { lhs, rhs in
            let left = order[ShoppingCategory(serverValue: lhs.element.category)] ?? 0
            let right = order[ShoppingCategory(serverValue: rhs.element.category)] ?? 0
            return left == right ? lhs.offset < rhs.offset : left < right
        }
        let list = WidgetShoppingList(
            cookbookId: self.activeCookbook?.id,
            cookbookName: self.activeCookbook?.name,
            publishedAt: .now,
            items: unchecked.map {
                .init(
                    clientId: $0.element.clientId,
                    name: $0.element.name,
                    details: $0.element.details,
                    category: $0.element.category
                )
            }
        )
        WidgetShared.write(list, to: WidgetShoppingList.file)
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetShared.Kind.shoppingList)
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetShared.Kind.shoppingGlance)
    }

    /// Marks the widget made since the last call, latest per item. Replaying is
    /// harmless because the watermark only moves forward.
    func takeWidgetCheckMarks() -> [WidgetCheckMark] {
        let marks = WidgetShared.read([WidgetCheckMark].self, from: WidgetCheckMark.file) ?? []
        let watermark = self.defaults.object(forKey: self.appliedMarksKey) as? Date ?? .distantPast
        let fresh = marks.filter { $0.at > watermark }
        guard let newest = fresh.map(\.at).max() else { return [] }
        self.defaults.set(newest, forKey: self.appliedMarksKey)

        var latest: [String: WidgetCheckMark] = [:]
        for mark in fresh where (latest[mark.clientId]?.at ?? .distantPast) < mark.at {
            latest[mark.clientId] = mark
        }
        self.logger.info("Applying \(latest.count) shopping list check-offs from the widget")
        return Array(latest.values)
    }

    // MARK: Recipes

    func publishRecipes(_ recipes: [PersistedRecipe], cookbookId: Int?) {
        let ready = recipes.filter { $0.importStatus == nil || $0.importStatus == "completed" }
        let recent = Array(ready.sorted { ($0.createdAt ?? .distantPast) > ($1.createdAt ?? .distantPast) }.prefix(6))
        let twoWeeksAgo = Date.now.addingTimeInterval(-14 * 24 * 60 * 60)
        let older = ready.filter { ($0.createdAt ?? .distantPast) < twoWeeksAgo }
        var generator = SeededGenerator(seed: UInt64(Calendar.current.ordinality(of: .day, in: .era, for: .now) ?? 0))
        let rediscover = Array((older.isEmpty ? ready : older).shuffled(using: &generator).prefix(8))

        let imageURLs = Dictionary(
            (recent + rediscover).compactMap { recipe in
                (recipe.coverImageCardUrl ?? recipe.coverImageUrl).map { (recipe.id, $0) }
            },
            uniquingKeysWith: { first, _ in first }
        )
        func card(_ recipe: PersistedRecipe) -> WidgetRecipes.Recipe {
            let minutes = (recipe.prepTime ?? 0) + (recipe.cookTime ?? 0)
            return .init(
                id: recipe.id,
                name: recipe.name,
                totalMinutes: minutes > 0 ? minutes : nil,
                savedAt: recipe.createdAt,
                imageFileName: imageURLs[recipe.id] == nil ? nil : "recipe-\(recipe.id).jpg"
            )
        }
        let snapshot = WidgetRecipes(
            cookbookId: cookbookId,
            publishedAt: .now,
            recentlySaved: recent.map(card),
            rediscover: rediscover.map(card)
        )

        self.imageTask?.cancel()
        self.imageTask = Task {
            await Self.copyImages(imageURLs.compactMapValues(URL.init(string:)))
            guard !Task.isCancelled else { return }
            WidgetShared.write(snapshot, to: WidgetRecipes.file)
            WidgetCenter.shared.reloadTimelines(ofKind: WidgetShared.Kind.rediscover)
            WidgetCenter.shared.reloadTimelines(ofKind: WidgetShared.Kind.recentlySaved)
        }
    }

    private static func copyImages(_ urls: [Int: URL]) async {
        guard let directory = WidgetShared.directory else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for (id, url) in urls {
            let target = directory.appendingPathComponent("recipe-\(id).jpg")
            guard !FileManager.default.fileExists(atPath: target.path),
                  let image = try? await RecipeImageCache.shared.image(for: url, maxPixelSize: 600),
                  let data = image.jpegData(compressionQuality: 0.8) else { continue }
            try? data.write(to: target, options: .atomic)
        }
        let keep = Set(urls.keys.map { "recipe-\($0).jpg" })
        let files = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        for file in files where file.hasPrefix("recipe-") && !keep.contains(file) {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(file))
        }
    }
}

/// So the rediscover pick changes once a day, not on every publish.
private struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64

    init(seed: UInt64) {
        self.state = seed &+ 0x9E37_79B9_7F4A_7C15
    }

    mutating func next() -> UInt64 {
        self.state &+= 0x9E37_79B9_7F4A_7C15
        var value = self.state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }
}

extension NotificationRoute {
    /// `hauptgang://shopping-list?cookbook=3` and `hauptgang://recipe/42?cookbook=3`.
    init?(widgetURL url: URL) {
        guard url.scheme == "hauptgang" else { return nil }
        let cookbookId = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first { $0.name == "cookbook" }?.value.flatMap(Int.init)
        switch url.host {
        case "shopping-list":
            self = .shoppingList(cookbookId: cookbookId)
        case "recipe":
            guard let id = url.pathComponents.dropFirst().first.flatMap(Int.init) else { return nil }
            self = .recipe(id: id, cookbookId: cookbookId)
        default:
            return nil
        }
    }
}
