import Foundation

/// What the home-screen widgets show, as the app last saw it. The app owns
/// `shopping.json` and `recipes.json`; the widget owns `widget-checks.json`.
/// Each file has one writer, so the two processes never race on a file.
enum WidgetShared {
    static let appGroup = "group.app.hauptgang.shared"

    enum Kind {
        static let shoppingList = "app.hauptgang.widget.shopping-list"
        static let shoppingGlance = "app.hauptgang.widget.shopping-glance"
        static let rediscover = "app.hauptgang.widget.rediscover"
        static let recentlySaved = "app.hauptgang.widget.recently-saved"
    }

    static var directory: URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: appGroup)?
            .appendingPathComponent("Widgets", isDirectory: true)
    }

    static func imageURL(fileName: String) -> URL? {
        self.directory?.appendingPathComponent(fileName)
    }

    static func read<Value: Decodable>(_ type: Value.Type, from file: String) -> Value? {
        guard let url = self.directory?.appendingPathComponent(file),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? self.decoder.decode(type, from: data)
    }

    static func write(_ value: some Encodable, to file: String) {
        guard let directory = self.directory else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        guard let data = try? self.encoder.encode(value) else { return }
        try? data.write(to: directory.appendingPathComponent(file), options: .atomic)
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}

/// Unchecked items of the active cookbook's list, in the app's order.
struct WidgetShoppingList: Codable, Sendable {
    static let file = "shopping.json"

    struct Item: Codable, Hashable, Sendable, Identifiable {
        let clientId: String
        let name: String
        let details: String?
        let category: String?

        var id: String {
            self.clientId
        }
    }

    var cookbookId: Int?
    var cookbookName: String?
    var publishedAt: Date
    var items: [Item]

    static let empty = WidgetShoppingList(cookbookId: nil, cookbookName: nil, publishedAt: .distantPast, items: [])
}

/// A tap on a widget checkbox. The widget only appends; the app applies the
/// marks newer than its own watermark, so replaying the file is harmless.
struct WidgetCheckMark: Codable, Hashable, Sendable {
    static let file = "widget-checks.json"

    let clientId: String
    let checked: Bool
    let at: Date
}

extension WidgetShoppingList {
    /// Items with the widget's own marks applied. A mark older than the app's
    /// last publish is already folded into `items`, so it no longer counts.
    func applying(_ marks: [WidgetCheckMark]) -> [(item: Item, isChecked: Bool)] {
        var latest: [String: WidgetCheckMark] = [:]
        for mark in marks where mark.at > self.publishedAt {
            if let current = latest[mark.clientId], current.at > mark.at {
                continue
            }
            latest[mark.clientId] = mark
        }
        return self.items.map { ($0, latest[$0.clientId]?.checked ?? false) }
    }
}

/// Saved recipes the widgets can surface, with thumbnails copied into the group.
struct WidgetRecipes: Codable, Sendable {
    static let file = "recipes.json"

    struct Recipe: Codable, Hashable, Sendable, Identifiable {
        let id: Int
        let name: String
        let totalMinutes: Int?
        let savedAt: Date?
        let imageFileName: String?
    }

    var cookbookId: Int?
    var publishedAt: Date
    /// Newest first.
    var recentlySaved: [Recipe]
    /// Recipes worth another look: saved a while ago, cooked from rarely.
    var rediscover: [Recipe]

    static let empty = WidgetRecipes(cookbookId: nil, publishedAt: .distantPast, recentlySaved: [], rediscover: [])
}

/// Where a widget tap lands in the app.
enum WidgetLink {
    static func shoppingList(cookbookId: Int?) -> URL {
        var components = URLComponents(string: "hauptgang://shopping-list")!
        components.queryItems = cookbookId.map { [URLQueryItem(name: "cookbook", value: String($0))] }
        return components.url!
    }

    static func recipe(id: Int, cookbookId: Int?) -> URL {
        var components = URLComponents(string: "hauptgang://recipe/\(id)")!
        components.queryItems = cookbookId.map { [URLQueryItem(name: "cookbook", value: String($0))] }
        return components.url!
    }
}
