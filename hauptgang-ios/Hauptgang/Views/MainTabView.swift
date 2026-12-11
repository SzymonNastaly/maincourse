import os
import SwiftData
import SwiftUI

private let logger = Logger(subsystem: "app.hauptgang.ios", category: "MainTabView")

/// Main tab view container for authenticated users.
/// Renders tabs only; startup readiness and the splash overlay are owned by
/// `AuthenticatedAppShell`.
///
/// Note: the Meal Plan tab is intentionally hidden. `MealPlanView` and its
/// view model, service, repository, and API wiring are all still in place —
/// only the tab entry point was removed, so it can be restored by adding the
/// `SwiftUI.Tab` and enum case back.
struct MainTabView: View {
    @Environment(OnboardingCoordinator.self) private var onboarding
    @Environment(AuthenticatedSessionViewModel.self) private var session
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.modelContext) private var modelContext
    @State private var selectedTab: Tab = .recipes
    @State private var searchQuery = ""
    @State private var notificationRouter = NotificationRouter.shared
    @State private var pendingRecipeId: Int?
    @State private var showsTimers = false

    enum Tab: Hashable {
        case recipes
        case shoppingList
        case settings
        case search
    }

    var body: some View {
        TabView(selection: self.$selectedTab) {
            SwiftUI.Tab("Recipes", systemImage: "fork.knife", value: Tab.recipes) {
                RecipesView(
                    recipeViewModel: self.session.recipeViewModel,
                    suppressTransientUI: !self.session.canDismissStartupSplash || self.onboarding
                        .showsContinuation || self.onboarding.isDemoPresented,
                    pendingRecipeId: self.$pendingRecipeId
                )
                .cookingTimersFallbackDock(showsTimers: self.$showsTimers)
            }

            SwiftUI.Tab("Shopping List", systemImage: "cart", value: Tab.shoppingList) {
                ShoppingListView(viewModel: self.session.shoppingListViewModel)
                    .cookingTimersFallbackDock(showsTimers: self.$showsTimers)
            }

            SwiftUI.Tab("Settings", systemImage: "gearshape", value: Tab.settings) {
                SettingsView()
                    .cookingTimersFallbackDock(showsTimers: self.$showsTimers)
            }

            SwiftUI.Tab(value: Tab.search, role: .search) {
                RecipeSearchView(
                    recipeViewModel: self.session.recipeViewModel,
                    searchQuery: self.$searchQuery
                )
                .cookingTimersFallbackDock(showsTimers: self.$showsTimers)
            }
        }
        .safeAreaInset(edge: .top) {
            if self.onboarding.savedRecipe != nil, self.onboarding.externalNavigationHasPriority {
                HStack {
                    Label("Example saved in My Recipes", systemImage: "checkmark.circle")
                        .font(.subheadline)
                    Spacer()
                    Button("Open") { Task { await self.openSavedRecipe(userInitiated: true) } }
                }
                .padding(12).background(Color.mcSurface)
            }
        }
        .onChange(of: self.onboarding.savedRecipe, initial: true) { _, saved in
            guard saved != nil, !self.onboarding.externalNavigationHasPriority else { return }
            Task { await self.openSavedRecipe() }
        }
        .cookingTimersDock(showsTimers: self.$showsTimers)
        .tint(Color.mcAccent)
        .modifier(TabBarBackgroundModifier())
        .modifier(TabBarMinimizeModifier())
        .modifier(TabSearchActivationModifier())
        .onChange(of: self.searchQuery) { _, newValue in
            Task { await self.session.recipeViewModel.search(query: newValue) }
        }
        .onChange(of: self.session.cookbookViewModel.activeCookbook?.id, initial: true) { _, _ in
            WidgetPublisher.shared.activeCookbook = self.session.cookbookViewModel.activeCookbook
                .map { ($0.id, $0.displayName) }
        }
        .onChange(of: self.scenePhase, initial: true) { _, phase in
            // Refresh the widget snapshot even if the shopping tab hasn’t opened yet.
            guard phase == .active else { return }
            self.session.shoppingListViewModel.configure(modelContext: self.modelContext)
            Task { await self.session.shoppingListViewModel.refresh() }
        }
        .onChange(of: self.notificationRouter.pendingRoute, initial: true) { _, route in
            guard route != nil else { return }
            self.onboarding.externalNavigationHasPriority = true
            Task { await self.navigate(to: self.notificationRouter.consumeRoute()) }
        }
    }

    private func openSavedRecipe(userInitiated: Bool = false) async {
        guard userInitiated || !self.onboarding.externalNavigationHasPriority,
              let saved = self.onboarding.savedRecipe else { return }
        let userId = self.session.currentUser?.id
        guard let cookbook = self.session.cookbookViewModel.cookbooks.first(where: { $0.id == saved.cookbookId }) else {
            self.onboarding.externalNavigationHasPriority = true
            return
        }
        if cookbook.id != self.session.cookbookViewModel.activeCookbook?.id {
            await self.session.switchCookbook(cookbook)
        } else {
            await self.session.refreshActiveCookbook()
        }
        guard userInitiated || !self.onboarding.externalNavigationHasPriority,
              self.session.currentUser?.id == userId,
              self.session.cookbookViewModel.activeCookbook?.id == saved.cookbookId,
              self.onboarding.savedRecipe == saved else { return }
        _ = self.onboarding.takeSavedRecipe()
        self.selectedTab = .recipes
        self.pendingRecipeId = saved.recipeId
    }

    /// Send the user where a tapped notification pointed. A recipe may live in a
    /// cookbook that is not the active one, so switch first and let the recipe list
    /// reload before pushing the detail screen.
    private func navigate(to route: NotificationRoute?) async {
        switch route {
        case let .shoppingList(cookbookId):
            if let cookbookId, cookbookId != self.session.cookbookViewModel.activeCookbook?.id {
                var cookbook = self.session.cookbookViewModel.cookbooks.first(where: { $0.id == cookbookId })
                if cookbook == nil {
                    await self.session.cookbookViewModel.refresh()
                    cookbook = self.session.cookbookViewModel.cookbooks.first(where: { $0.id == cookbookId })
                }
                guard let cookbook else {
                    logger.error("Notification pointed at unknown cookbook \(cookbookId); dropping shopping-list push")
                    return
                }
                await self.session.switchCookbook(cookbook)
            }
            self.selectedTab = .shoppingList

        case let .recipe(id, cookbookId):
            if let cookbookId, cookbookId != self.session.cookbookViewModel.activeCookbook?.id {
                var cookbook = self.session.cookbookViewModel.cookbooks.first(where: { $0.id == cookbookId })
                if cookbook == nil {
                    // The client's cookbook list can be stale right after a notification
                    // arrives (e.g. the cookbook was created or shared after the last
                    // fetch). Refresh once and retry before giving up.
                    await self.session.cookbookViewModel.refresh()
                    cookbook = self.session.cookbookViewModel.cookbooks.first(where: { $0.id == cookbookId })
                }

                guard let cookbook else {
                    logger.error("Notification pointed at unknown cookbook \(cookbookId); dropping recipe push")
                    return
                }

                await self.session.switchCookbook(cookbook)
            }
            self.selectedTab = .recipes
            self.pendingRecipeId = id

        case nil:
            break
        }
    }
}

private struct TabBarBackgroundModifier: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content
        } else {
            content.toolbarBackgroundVisibility(.visible, for: .tabBar)
        }
    }
}

private struct TabBarMinimizeModifier: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content.tabBarMinimizeBehavior(.onScrollDown)
        } else {
            content
        }
    }
}

private struct TabSearchActivationModifier: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content.tabViewSearchActivation(.searchTabSelection)
        } else {
            content
        }
    }
}

#Preview {
    let authManager = AuthManager()
    let session = AuthenticatedSessionViewModel()
    return MainTabView()
        .environmentObject(authManager)
        .environment(session)
        .environment(session.cookbookViewModel)
        .environment(CookingTimerStore.shared)
        .modelContainer(
            for: [
                PersistedRecipe.self,
                PersistedShoppingListItem.self,
                PersistedMealPlanDay.self,
                PersistedMealPlanEntry.self
            ],
            inMemory: true
        )
        .onAppear {
            authManager.signIn(user: User(id: 1, email: "test@example.com"))
        }
}
