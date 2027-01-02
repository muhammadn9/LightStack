import XCTest
@testable import Lightstack

/// Opening an editor and saving must not change what the user did not touch.
final class NutritionEditFormTests: XCTestCase {

    private let stamp = Date(timeIntervalSince1970: 1_800_000_000)

    private var measured: FoodEntry {
        FoodEntry(id: UUID(), userId: UUID(), date: stamp, foodId: UUID(), name: "Rice", servings: 150,
                  servingLabel: "g", perServing: NutrientValues(kcal: 1.65, protein: 0.3104, carbs: 0.28, fat: 0.036),
                  source: .saved, createdAt: stamp, updatedAt: stamp, mealSlotId: UUID())
    }

    func testOpenAndSaveLeavesAMeasuredEntryIdentical() {
        var entry = measured
        entry.servings = 0.333333
        XCTAssertEqual(EntryEditForm(entry).applied(to: entry), entry)
    }

    func testChangingOnlyTheAmountKeepsPerUnitValuesExact() {
        let entry = measured
        var form = EntryEditForm(entry)
        form.servings.text = "200"
        let saved = form.applied(to: entry)
        XCTAssertEqual(saved?.servings, 200)
        XCTAssertEqual(saved?.perServing, entry.perServing)
    }

    func testChangingCaloriesChangesOnlyCalories() {
        let entry = measured
        var form = EntryEditForm(entry)
        form.macros.kcal.text = "2"
        var expected = entry
        expected.perServing.kcal = 2
        XCTAssertEqual(form.applied(to: entry), expected)
    }

    func testPerGramValuesAreReadable() {
        let form = EntryEditForm(measured)
        XCTAssertEqual(form.macros.kcal.text, "1.65")
        XCTAssertEqual(form.macros.fat.text, "0.036")
        XCTAssertEqual(form.macros.protein.text, "0.3104")
        XCTAssertEqual(form.servings.text, "150")
    }

    func testClearingAFieldSavesZero() {
        let entry = measured
        var form = EntryEditForm(entry)
        form.macros.fat.text = ""
        XCTAssertEqual(form.applied(to: entry)?.perServing.fat, 0)
    }

    func testOpenAndSaveLeavesASavedFoodIdentical() {
        let food = NutritionFood.make(userId: UUID(), name: "Oil", servingLabel: "1 g", servingUnit: "g",
                                      nutrients: NutrientValues(kcal: 8.84, protein: 0.036, carbs: 0.004, fat: 0.999),
                                      now: stamp)
        XCTAssertEqual(FoodEditForm(food).applied(to: food), food)
    }

    func testEditingOneSavedFoodFieldLeavesTheRestExact() {
        let food = NutritionFood.make(userId: UUID(), name: "Oil",
                                      nutrients: NutrientValues(kcal: 8.84, protein: 0.036, carbs: 0.004, fat: 0.999),
                                      now: stamp)
        var form = FoodEditForm(food)
        form.macros.protein.text = "1"
        var expected = food
        expected.nutrients.protein = 1
        XCTAssertEqual(form.applied(to: food), expected)
    }
}
