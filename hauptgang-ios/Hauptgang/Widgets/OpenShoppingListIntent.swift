import AppIntents

/// The Control Center button. It is compiled into the app and the widget
/// extension: the system runs `perform` in the app, which it opens first.
struct OpenShoppingListIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Shopping List"
    static let openAppWhenRun = true

    @MainActor
    func perform() throws -> some IntentResult {
        #if !WIDGET_EXTENSION
        NotificationRouter.shared.open(.shoppingList(cookbookId: nil))
        #endif
        return .result()
    }
}
