@testable import Hauptgang
import SwiftUI
import XCTest

@MainActor
final class RecipeScreenAwakeTests: XCTestCase {
    func testRecipeReleasesScreenWhenHiddenOrInactiveAndReacquiresOnReturn() {
        let controller = RecipeScreenAwakeController()
        let owner = UUID()
        defer { controller.remove(owner) }

        controller.update(owner, isVisible: true, scenePhase: .active, lowPowerMode: false)
        XCTAssertTrue(UIApplication.shared.isIdleTimerDisabled)

        for phase in [ScenePhase.inactive, .background] {
            controller.update(owner, isVisible: true, scenePhase: phase, lowPowerMode: false)
            XCTAssertFalse(UIApplication.shared.isIdleTimerDisabled)
            controller.update(owner, isVisible: true, scenePhase: .active, lowPowerMode: false)
            XCTAssertTrue(UIApplication.shared.isIdleTimerDisabled)
        }

        controller.update(owner, isVisible: false, scenePhase: .active, lowPowerMode: false)
        XCTAssertFalse(UIApplication.shared.isIdleTimerDisabled)
    }

    func testPowerSavingReleasesScreenAndTurningItOffRestoresWakefulness() {
        let controller = RecipeScreenAwakeController()
        let owner = UUID()
        defer { controller.remove(owner) }

        controller.update(owner, isVisible: true, scenePhase: .active, lowPowerMode: false)
        XCTAssertTrue(UIApplication.shared.isIdleTimerDisabled)
        controller.update(owner, isVisible: true, scenePhase: .active, lowPowerMode: true)
        XCTAssertFalse(UIApplication.shared.isIdleTimerDisabled)
        controller.update(owner, isVisible: true, scenePhase: .active, lowPowerMode: false)
        XCTAssertTrue(UIApplication.shared.isIdleTimerDisabled)
        controller.remove(owner)
        XCTAssertFalse(UIApplication.shared.isIdleTimerDisabled)
    }

    func testDepartingRecipeCannotReleaseAnotherVisibleRecipesRequest() {
        let controller = RecipeScreenAwakeController()
        let first = UUID()
        let second = UUID()
        defer {
            controller.remove(first)
            controller.remove(second)
        }

        controller.update(first, isVisible: true, scenePhase: .active, lowPowerMode: false)
        controller.update(second, isVisible: true, scenePhase: .active, lowPowerMode: false)
        controller.remove(first)
        XCTAssertTrue(UIApplication.shared.isIdleTimerDisabled)
        controller.remove(second)
        XCTAssertFalse(UIApplication.shared.isIdleTimerDisabled)
    }
}
