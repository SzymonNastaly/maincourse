import SwiftUI
import WidgetKit

struct ShoppingEntry: TimelineEntry {
    let date = Date()
    let list: WidgetShoppingList
}

struct ShoppingWidgetView: View {
    let entry: ShoppingEntry
    let family: WidgetFamily

    private var items: [WidgetShoppingList.Item] {
        self.entry.list.items
    }

    var body: some View {
        switch self.family {
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 0) {
                    Image(systemName: "cart")
                        .font(.caption)
                    Text("\(self.items.count)")
                        .font(.mcMono(.title3, weight: .medium))
                }
            }
            .widgetAccentable()
        case .accessoryInline:
            Label {
                if self.items.isEmpty {
                    Text("All done")
                } else {
                    Text("\(self.items.count) to buy · \(self.namePreview(limit: 3))")
                }
            } icon: {
                Image(systemName: "cart")
            }
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Image(systemName: "cart")
                    Text("\(self.items.count) to buy")
                        .font(.headline)
                        .widgetAccentable()
                }
                Text(self.namePreview(limit: 4))
                    .font(.caption)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        default:
            VStack(alignment: .leading, spacing: 8) {
                self.header(compact: self.family == .systemSmall)
                if self.items.isEmpty {
                    ShoppingEmptyView()
                } else if self.family == .systemLarge {
                    ViewThatFits(in: .vertical) {
                        ForEach([9, 7, 5, 3], id: \.self) { limit in
                            self.aisleSections(limit: limit).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                } else if self.family == .systemMedium && self.items.count > 4 {
                    HStack(alignment: .top, spacing: 14) {
                        self.rowsColumn(self.items.prefix(4))
                        self.rowsColumn(self.items.dropFirst(4).prefix(4))
                    }
                } else {
                    self.rowsColumn(self.items.prefix(4))
                }
                Spacer(minLength: 0)
            }
        }
    }

    private func namePreview(limit: Int) -> String {
        self.items.prefix(limit).map(\.name).joined(separator: ", ")
    }

    private func header(compact: Bool) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Image(systemName: "cart")
                .foregroundStyle(Color.mcAccent)
                .widgetAccentable()
            Text(compact ? String(localized: "To buy") :
                (self.entry.list.cookbookName ?? String(localized: "Shopping List")))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.mcInk)
                .lineLimit(1)
            Spacer(minLength: 4)
            Text("\(self.items.count)")
                .font(.mcMono(.subheadline, weight: .medium))
                .foregroundStyle(Color.mcAccent)
                .contentTransition(.numericText())
        }
    }

    private func rowsColumn(_ items: ArraySlice<WidgetShoppingList.Item>) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(items) { item in
                self.row(item, showsDetails: false)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func aisleSections(limit: Int) -> some View {
        let visible = Array(self.items.prefix(limit))
        let aisles = ShoppingCategory.aisles(for: visible) { ShoppingCategory(serverValue: $0.category) }
        return VStack(alignment: .leading, spacing: 7) {
            ForEach(aisles, id: \.aisle) { aisle in
                VStack(alignment: .leading, spacing: 4) {
                    if let title = aisle.aisle?.title {
                        Text(title.uppercased())
                            .font(.caption2.weight(.semibold))
                            .tracking(0.6)
                            .foregroundStyle(Color.mcAccent)
                    }
                    ForEach(aisle.items) { item in
                        self.row(item, showsDetails: true)
                    }
                }
            }
            if self.items.count > limit {
                Text("+\(self.items.count - limit) more")
                    .font(.caption)
                    .foregroundStyle(Color.mcBody)
            }
        }
    }

    private func row(_ item: WidgetShoppingList.Item, showsDetails: Bool) -> some View {
        HStack(spacing: 8) {
            Text(item.name)
                .font(.subheadline)
                .foregroundStyle(Color.mcInk)
            if showsDetails, let details = item.details, !details.isEmpty {
                Spacer(minLength: 4)
                Text(details)
                    .font(.caption)
                    .foregroundStyle(Color.mcBody)
            }
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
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
