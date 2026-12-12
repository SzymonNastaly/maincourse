import Foundation
@testable import Hauptgang
import Testing

struct ShoppingListOriginTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }()

    private let now = Date(timeIntervalSince1970: 2_000_000_000)

    private func item(
        _ name: String,
        hoursAgo: Double,
        recipe: Int? = nil,
        checked: Bool = false
    ) -> PersistedShoppingListItem {
        PersistedShoppingListItem(
            clientId: name,
            name: name,
            checkedAt: checked ? self.now : nil,
            sourceRecipeId: recipe,
            createdAt: self.now.addingTimeInterval(-hoursAgo * 60 * 60)
        )
    }

    @Test func groupsRecipeItemsByRecipeAndManualItemsByDayNewestFirst() {
        let orzo = self.item("Orzo", hoursAgo: 120, recipe: 7)
        orzo.details = "375 g"
        let groups = ShoppingListOrigin.groups(
            of: [
                orzo,
                self.item("Basil", hoursAgo: 119, recipe: 7),
                self.item("Soap", hoursAgo: 72.5),
                self.item("Coffee", hoursAgo: 72),
                self.item("Milk", hoursAgo: 1),
                self.item("Lemons", hoursAgo: 30, recipe: 9)
            ],
            calendar: self.calendar
        )

        #expect(groups.map { $0.items.map(\.label) } == [
            ["Milk"],
            ["Lemons"],
            ["Soap", "Coffee"],
            ["Orzo 375 g", "Basil"]
        ])
        #expect(groups[1].source == .recipe(id: 9))
        #expect(groups[3].addedAt == self.now.addingTimeInterval(-119 * 60 * 60))
    }

    @Test func leavesOutItemsAlreadyBought() {
        let groups = ShoppingListOrigin.groups(
            of: [
                self.item("Eggs", hoursAgo: 50, checked: true),
                self.item("Flour", hoursAgo: 50, recipe: 3, checked: true)
            ],
            calendar: self.calendar
        )

        #expect(groups.isEmpty)
    }
}
