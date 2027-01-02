import XCTest
@testable import Lightstack

/// "Save this journal meal as a meal" when foods were logged by weight or volume: the journal entry
/// then counts grams (or cups), not servings of the food.
@MainActor
final class NutritionMeasuredMealTests: XCTestCase {

    private let user = UUID()
    private var stack: OutboxTestStack!
    private var repo: NutritionRepository!
    private var viewModel: NutritionViewModel!

    override func setUp() {
        super.setUp()
        stack = OutboxTestStack(userId: user)
        repo = NutritionRepository(localStorage: stack.storage, offlineQueueManager: stack.queue)
        let uid = user
        viewModel = NutritionViewModel(repository: repo, userIdProvider: { uid })
    }

    private func food(_ name: String, unit: String = "serving", amount: Double = 1, grams: Double? = nil,
                      label: String = "1 serving", kcal: Double = 200) -> NutritionFood {
        repo.saveFood(NutritionFood.make(userId: user, name: name, servingLabel: label, servingUnit: unit,
                                         servingAmount: amount, servingGrams: grams,
                                         nutrients: NutrientValues(kcal: kcal, protein: 10, carbs: 20, fat: 5)))
    }

    private var journal: [FoodEntry] {
        repo.daySummary(userId: user, on: viewModel.date).entries
    }

    private func saveJournalAsMeal() -> KitchenCollection? {
        repo.saveMeal(userId: user, name: "Lunch", from: journal)
    }

    private func assertMealMatchesJournal(_ meal: KitchenCollection?, file: StaticString = #filePath, line: UInt = #line) {
        guard let meal else { return XCTFail("meal not saved", file: file, line: line) }
        let expected = NutrientValues.total(journal.map(\.total))
        XCTAssertEqual(meal.total.kcal, expected.kcal, accuracy: 0.5, file: file, line: line)
        XCTAssertEqual(meal.total.protein, expected.protein, accuracy: 0.1, file: file, line: line)
        XCTAssertEqual(meal.total.carbs, expected.carbs, accuracy: 0.1, file: file, line: line)
        XCTAssertEqual(meal.total.fat, expected.fat, accuracy: 0.1, file: file, line: line)
    }

    func testGrams() {
        let rice = food("Rice", unit: "g", amount: 100, grams: 100)
        XCTAssertTrue(viewModel.logMeasured(rice, amount: 150, unit: .g))
        let meal = saveJournalAsMeal()
        assertMealMatchesJournal(meal)
        XCTAssertEqual(meal?.items.first?.servings ?? 0, 1.5, accuracy: 0.001)
        XCTAssertEqual(meal?.items.first?.foodId, rice.id)
    }

    func testOunces() {
        let chicken = food("Chicken", unit: "g", amount: 100, grams: 100)
        XCTAssertTrue(viewModel.logMeasured(chicken, amount: 4, unit: .oz))
        assertMealMatchesJournal(saveJournalAsMeal())
    }

    func testMillilitresAndCups() {
        let milk = food("Milk", unit: "cup", amount: 1)
        XCTAssertTrue(viewModel.logMeasured(milk, amount: 300, unit: .ml))
        XCTAssertTrue(viewModel.logMeasured(food("Juice", unit: "ml", amount: 100), amount: 2, unit: .cup))
        assertMealMatchesJournal(saveJournalAsMeal())
    }

    func testPlainServings() {
        viewModel.log(food("Bar"), servings: 2)
        let meal = saveJournalAsMeal()
        assertMealMatchesJournal(meal)
        XCTAssertEqual(meal?.items.first?.servings, 2)
    }

    func testMixedMeal() {
        XCTAssertTrue(viewModel.logMeasured(food("Rice", unit: "g", amount: 100, grams: 100), amount: 180, unit: .g))
        viewModel.log(food("Egg"), servings: 2)
        viewModel.quickAdd(name: "Sauce", nutrients: NutrientValues(kcal: 40, protein: 1, carbs: 5, fat: 2))
        assertMealMatchesJournal(saveJournalAsMeal())
    }

    /// The food's own serving is labelled "g": logged by the serving it must not be converted.
    func testAServingLabelThatIsAUnitNameIsNotConvertedTwice() {
        let powder = food("Powder", unit: "g", amount: 30, grams: 30, label: "g")
        viewModel.log(powder, servings: 2)
        let meal = saveJournalAsMeal()
        assertMealMatchesJournal(meal)
        XCTAssertEqual(meal?.items.first?.servings, 2)
    }

    func testServingEditedAfterLoggingKeepsTheAmountEaten() {
        var rice = food("Rice", unit: "g", amount: 100, grams: 100)
        XCTAssertTrue(viewModel.logMeasured(rice, amount: 150, unit: .g))
        // Same food per gram, now described per 50 g.
        rice.servingAmount = 50
        rice.servingGrams = 50
        rice.nutrients = rice.nutrients.scaled(by: 0.5)
        repo.saveFood(rice)
        let meal = saveJournalAsMeal()
        assertMealMatchesJournal(meal)
        XCTAssertEqual(meal?.items.first?.servings ?? 0, 3, accuracy: 0.001)
    }

    func testUnitThatNoLongerAppliesFallsBackToASnapshotFood() {
        var rice = food("Rice", unit: "g", amount: 100, grams: 100)
        XCTAssertTrue(viewModel.logMeasured(rice, amount: 150, unit: .g))
        rice.servingUnit = "serving"
        rice.servingAmount = 1
        rice.servingGrams = nil
        repo.saveFood(rice)
        let meal = saveJournalAsMeal()
        assertMealMatchesJournal(meal)
        XCTAssertNotEqual(meal?.items.first?.foodId, rice.id)
    }
}
