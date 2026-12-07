import AppIntents
import SwiftUI
import WidgetKit

struct ShoppingEntry: TimelineEntry {
    let date: Date
    let list: WidgetShoppingList
    let rows: [(item: WidgetShoppingList.Item, isChecked: Bool)]

    var remaining: Int {
        self.rows.count { !$0.isChecked }
    }

    init(date: Date = .now, list: WidgetShoppingList, marks: [WidgetCheckMark] = []) {
        self.date = date
        self.list = list
        self.rows = list.applying(marks)
    }
}

// MARK: - Variant A: interactive checklist

struct ShoppingChecklistView: View {
    let entry: ShoppingEntry
    let family: WidgetFamily

    var body: some View {
        switch self.family {
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 0) {
                    Image(systemName: "cart")
                        .font(.caption)
                    Text("\(self.entry.remaining)")
                        .font(.mcMono(.title3, weight: .medium))
                }
            }
            .widgetAccentable()
        case .accessoryInline:
            Label {
                Text("\(self.entry.remaining) to buy · \(self.namePreview(limit: 3))")
            } icon: {
                Image(systemName: "cart")
            }
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Image(systemName: "cart")
                    Text("\(self.entry.remaining) to buy")
                        .font(.headline)
                        .widgetAccentable()
                }
                Text(self.namePreview(limit: 4))
                    .font(.caption)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .systemSmall:
            VStack(alignment: .leading, spacing: 8) {
                self.header(compact: true)
                self.rowsColumn(Array(self.entry.rows.prefix(4)))
                Spacer(minLength: 0)
            }
        case .systemMedium:
            VStack(alignment: .leading, spacing: 8) {
                self.header(compact: false)
                let visible = Array(self.entry.rows.prefix(8))
                HStack(alignment: .top, spacing: 14) {
                    self.rowsColumn(Array(visible.prefix(4)))
                    self.rowsColumn(Array(visible.dropFirst(4)))
                }
                Spacer(minLength: 0)
            }
        default:
            VStack(alignment: .leading, spacing: 10) {
                self.header(compact: false)
                self.aisleSections(limit: 9)
                Spacer(minLength: 0)
            }
        }
    }

    private func namePreview(limit: Int) -> String {
        self.entry.rows.filter { !$0.isChecked }.prefix(limit).map(\.item.name).joined(separator: ", ")
    }

    private func header(compact: Bool) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(compact ? String(localized: "To buy") :
                (self.entry.list.cookbookName ?? String(localized: "Shopping List")))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.mcInk)
                .lineLimit(1)
            Spacer(minLength: 4)
            Text("\(self.entry.remaining)")
                .font(.mcMono(.subheadline, weight: .medium))
                .foregroundStyle(Color.mcAccent)
                .contentTransition(.numericText())
        }
    }

    @ViewBuilder
    private func rowsColumn(_ rows: [(item: WidgetShoppingList.Item, isChecked: Bool)]) -> some View {
        if self.entry.rows.isEmpty {
            ShoppingEmptyView()
        } else {
            VStack(alignment: .leading, spacing: 7) {
                ForEach(rows, id: \.item.clientId) { row in
                    ShoppingCheckRow(item: row.item, isChecked: row.isChecked, showsDetails: false)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private func aisleSections(limit: Int) -> some View {
        if self.entry.rows.isEmpty {
            ShoppingEmptyView()
        } else {
            let visible = Array(self.entry.rows.prefix(limit))
            let aisles = ShoppingCategory.aisles(for: visible) { ShoppingCategory(serverValue: $0.item.category) }
            VStack(alignment: .leading, spacing: 7) {
                ForEach(Array(aisles.enumerated()), id: \.offset) { _, aisle in
                    VStack(alignment: .leading, spacing: 4) {
                        if let title = aisle.aisle?.title {
                            Text(title.uppercased())
                                .font(.caption2.weight(.semibold))
                                .tracking(0.6)
                                .foregroundStyle(Color.mcMuted)
                        }
                        ForEach(aisle.items, id: \.item.clientId) { row in
                            ShoppingCheckRow(item: row.item, isChecked: row.isChecked, showsDetails: true)
                        }
                    }
                }
                if self.entry.rows.count > limit {
                    Text("+\(self.entry.rows.count - limit) more")
                        .font(.mcMono(.caption))
                        .foregroundStyle(Color.mcMuted)
                }
            }
        }
    }
}

struct ShoppingCheckRow: View {
    let item: WidgetShoppingList.Item
    let isChecked: Bool
    let showsDetails: Bool

    var body: some View {
        Button(intent: ToggleShoppingItemIntent(clientId: self.item.clientId, checked: !self.isChecked)) {
            HStack(spacing: 8) {
                Image(systemName: self.isChecked ? "checkmark.circle.fill" : "circle")
                    .font(.body)
                    .foregroundStyle(self.isChecked ? Color.mcAccent : Color.mcHairline)
                    .widgetAccentable()
                Text(self.item.name)
                    .font(.subheadline)
                    .foregroundStyle(self.isChecked ? Color.mcMuted : Color.mcInk)
                    .strikethrough(self.isChecked, color: Color.mcMuted)
                    .lineLimit(1)
                if self.showsDetails, let details = self.item.details, !details.isEmpty {
                    Spacer(minLength: 4)
                    Text(details)
                        .font(.mcMono(.caption))
                        .foregroundStyle(Color.mcMuted)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct ShoppingEmptyView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Image(systemName: "checkmark.seal")
                .font(.title3)
                .foregroundStyle(Color.mcAccent)
            Text("All done")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.mcInk)
            Text("Nothing left to buy.")
                .font(.caption)
                .foregroundStyle(Color.mcBody)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

// MARK: - Variant B: aisle glance

struct ShoppingGlanceView: View {
    let entry: ShoppingEntry
    let family: WidgetFamily

    private var aisleCounts: [(aisle: ShoppingCategory, count: Int)] {
        let unchecked = self.entry.rows.filter { !$0.isChecked }
        let counts = Dictionary(grouping: unchecked) { ShoppingCategory(serverValue: $0.item.category) }
        return ShoppingCategory.allCases.compactMap { aisle in counts[aisle].map { (aisle, $0.count) } }
    }

    var body: some View {
        if self.family == .systemSmall {
            VStack(alignment: .leading, spacing: 0) {
                Image(systemName: "cart")
                    .font(.title3)
                    .foregroundStyle(Color.mcAccent)
                Spacer(minLength: 0)
                Text("\(self.entry.remaining)")
                    .font(.mcMono(.largeTitle, weight: .medium))
                    .foregroundStyle(Color.mcInk)
                    .contentTransition(.numericText())
                Text("items to buy")
                    .font(.footnote)
                    .foregroundStyle(Color.mcBody)
                Spacer(minLength: 6)
                HStack(spacing: 4) {
                    ForEach(self.aisleCounts.prefix(4), id: \.aisle) { aisle in
                        Image(systemName: aisle.aisle.symbol)
                            .font(.caption2)
                            .frame(width: 22, height: 22)
                            .background(Color.mcAccentTint, in: Circle())
                            .foregroundStyle(Color.mcAccent)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 0) {
                    Image(systemName: "cart")
                        .font(.title3)
                        .foregroundStyle(Color.mcAccent)
                    Spacer(minLength: 0)
                    Text("\(self.entry.remaining)")
                        .font(.mcMono(.largeTitle, weight: .medium))
                        .foregroundStyle(Color.mcInk)
                    Text("items to buy")
                        .font(.footnote)
                        .foregroundStyle(Color.mcBody)
                }
                .frame(width: 96, alignment: .leading)
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(self.aisleCounts.prefix(5), id: \.aisle) { aisle in
                        HStack(spacing: 8) {
                            Image(systemName: aisle.aisle.symbol)
                                .font(.caption)
                                .foregroundStyle(Color.mcAccent)
                                .frame(width: 18)
                            Text(aisle.aisle.title)
                                .font(.subheadline)
                                .foregroundStyle(Color.mcInk)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            Text("\(aisle.count)")
                                .font(.mcMono(.subheadline, weight: .medium))
                                .foregroundStyle(Color.mcBody)
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
        }
    }
}

extension ShoppingCategory {
    var symbol: String {
        switch self {
        case .produce: "carrot"
        case .bakery: "birthday.cake"
        case .meatSeafood: "fish"
        case .dairyEggs: "oval.portrait"
        case .pantry: "takeoutbag.and.cup.and.straw"
        case .oilsSpicesCondiments: "drop"
        case .frozen: "snowflake"
        case .beverages: "waterbottle"
        case .household: "sparkles"
        case .other: "basket"
        }
    }
}

// MARK: - Interaction

/// Ticks an item off from the home screen. Runs in the widget process, so it
/// only records the tap; the app folds it into the list on its next launch.
struct ToggleShoppingItemIntent: AppIntent {
    static let title: LocalizedStringResource = "Check Off Shopping Item"
    static let isDiscoverable = false

    @Parameter(title: "Item") var clientId: String
    @Parameter(title: "Checked") var checked: Bool

    init() {}

    init(clientId: String, checked: Bool) {
        self.clientId = clientId
        self.checked = checked
    }

    func perform() async throws -> some IntentResult {
        var marks = WidgetShared.read([WidgetCheckMark].self, from: WidgetCheckMark.file) ?? []
        marks.append(WidgetCheckMark(clientId: self.clientId, checked: self.checked, at: .now))
        let weekAgo = Date.now.addingTimeInterval(-7 * 24 * 60 * 60)
        WidgetShared.write(marks.filter { $0.at > weekAgo }, to: WidgetCheckMark.file)
        return .result()
    }
}
