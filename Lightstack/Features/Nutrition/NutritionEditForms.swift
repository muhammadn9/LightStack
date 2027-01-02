import Foundation

// The load/save conversions of the nutrition editors, kept out of the views so they can be tested.

/// A number shown in a text field. The text is rounded, so it is only written back when the user changes it.
struct EditableNumber {
    var text: String
    private let loaded: String

    init(_ value: Double) {
        text = Self.display(value)
        loaded = text
    }

    /// The value to save over `original`: `original` itself, exactly, when the text was not touched.
    func value(over original: Double, blank: Double = 0) -> Double {
        text == loaded ? original : max(0, NutritionFormat.parse(text) ?? blank)
    }

    var isChanged: Bool { text != loaded }

    /// Up to four decimals (per-gram values are small), no trailing zeros.
    private static func display(_ value: Double) -> String {
        var result = String(format: "%.4f", value)
        guard result.contains(".") else { return result }
        while result.hasSuffix("0") { result.removeLast() }
        if result.hasSuffix(".") { result.removeLast() }
        return result
    }
}

/// The four macro fields.
struct EditableMacros {
    var kcal: EditableNumber
    var protein: EditableNumber
    var carbs: EditableNumber
    var fat: EditableNumber

    init(_ values: NutrientValues = NutrientValues()) {
        kcal = EditableNumber(values.kcal)
        protein = EditableNumber(values.protein)
        carbs = EditableNumber(values.carbs)
        fat = EditableNumber(values.fat)
    }

    var hasCalories: Bool { NutritionFormat.parse(kcal.text) != nil }

    func applied(to original: NutrientValues) -> NutrientValues {
        var result = original
        result.kcal = kcal.value(over: original.kcal, blank: original.kcal)
        result.protein = protein.value(over: original.protein)
        result.carbs = carbs.value(over: original.carbs)
        result.fat = fat.value(over: original.fat)
        return result
    }
}

/// Edit a logged journal entry.
struct EntryEditForm {
    var name = ""
    var servings = EditableNumber(0)
    var macros = EditableMacros()
    var slotId: UUID?

    init() {}

    init(_ entry: FoodEntry) {
        name = entry.name
        slotId = entry.mealSlotId
        servings = EditableNumber(entry.servings)
        macros = EditableMacros(entry.perServing)
    }

    private var servingsValue: Double? {
        // Untouched text may read "0" for a very small amount; the stored value stands then.
        guard servings.isChanged else { return 1 }
        return NutritionFormat.parse(servings.text).flatMap { $0 > 0 ? $0 : nil }
    }
    var canSave: Bool { servingsValue != nil && macros.hasCalories }

    /// The entry with the edits; nil when the form cannot be saved.
    func applied(to entry: FoodEntry) -> FoodEntry? {
        guard let servingsValue else { return nil }
        var updated = entry
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.name = trimmed.isEmpty ? entry.name : trimmed
        if servings.isChanged { updated.servings = servingsValue }
        updated.perServing = macros.applied(to: entry.perServing)
        updated.mealSlotId = slotId
        return updated
    }
}

/// Edit a saved food.
struct FoodEditForm {
    var name = ""
    var servingLabel = ""
    var macros = EditableMacros()
    var favourite = false

    init() {}

    init(_ food: NutritionFood) {
        name = food.name
        servingLabel = food.servingLabel
        macros = EditableMacros(food.nutrients)
        favourite = food.isFavorite
    }

    var canSave: Bool { !name.trimmingCharacters(in: .whitespaces).isEmpty && macros.hasCalories }

    func applied(to food: NutritionFood) -> NutritionFood {
        var updated = food
        updated.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let label = servingLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        if !label.isEmpty { updated.servingLabel = label }
        updated.nutrients = macros.applied(to: food.nutrients)
        updated.isFavorite = favourite
        return updated
    }
}
