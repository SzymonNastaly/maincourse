@testable import Hauptgang
import SwiftData
import SwiftUI
import XCTest

@MainActor
final class ShoppingListViewTests: XCTestCase {
    func testFirstSubmissionKeepsTheSameAddItemField() throws {
        let model = ShoppingListViewModel(repository: MockShoppingListRepository(), service: MockShoppingListService())
        let session = AuthenticatedSessionViewModel(shoppingListViewModel: model)
        let view = ShoppingListView(viewModel: model)
            .environmentObject(AuthManager())
            .environment(session)
            .environment(session.cookbookViewModel)
            .environment(NetworkMonitor.shared)
            .modelContainer(for: PersistedShoppingListItem.self, inMemory: true)
        let host = UIHostingController(rootView: view)
        let window = try UIWindow(windowScene: XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene))
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        window.layoutIfNeeded()

        let field = try XCTUnwrap(self.textField(in: host.view))
        XCTAssertTrue(field.becomeFirstResponder())
        for name in ["Milk", "Eggs"] {
            field.text = name
            field.sendActions(for: .editingChanged)
            _ = field.delegate?.textFieldShouldReturn?(field)
            host.view.layoutIfNeeded()
            XCTAssertTrue(self.textField(in: host.view) === field)
            XCTAssertTrue(field.isFirstResponder)
            XCTAssertEqual(field.text, "")
        }
        XCTAssertEqual(model.items.map(\.name), ["Milk", "Eggs"])
    }

    private func textField(in view: UIView) -> UITextField? {
        if let field = view as? UITextField {
            return field
        }
        for subview in view.subviews {
            if let field = self.textField(in: subview) {
                return field
            }
        }
        return nil
    }
}
