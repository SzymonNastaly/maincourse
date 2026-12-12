import Foundation

/// The app publishes snapshots in the app group. Widgets only read them.
enum WidgetShared {
    static let appGroup = "group.app.hauptgang.shared"

    enum Kind {
        static let shoppingList = "app.hauptgang.widget.shopping-list"
        static let rediscover = "app.hauptgang.widget.rediscover"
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
    var items: [Item]

    static let empty = WidgetShoppingList(cookbookId: nil, cookbookName: nil, items: [])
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
    /// Recipes worth another look: prefer those saved at least two weeks ago.
    var rediscover: [Recipe]

    static let empty = WidgetRecipes(cookbookId: nil, rediscover: [])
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
