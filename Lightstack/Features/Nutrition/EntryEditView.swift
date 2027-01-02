import SwiftUI

// MARK: - Edit a logged entry

struct EntryEditView: View {
    @ObservedObject var viewModel: NutritionViewModel
    let entry: FoodEntry
    @Environment(\.dismiss) private var dismiss

    @State private var form = EntryEditForm()
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $form.name)
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("nutrition.entryEdit.name")
                    NutritionField(title: "Servings", unit: "", text: $form.servings.text, id: "nutrition.entryEdit.servings", placeholder: "1")
                    Text(NutritionUnit.allCases.contains { $0 != .serving && $0.displayName == entry.servingLabel }
                         ? "Amount in \(entry.servingLabel)." : "One serving is \(entry.servingLabel).")
                        .font(.footnote).foregroundStyle(AppTheme.textSecondary)
                }
                .listRowBackground(AppTheme.surface)

                Section {
                    NutritionField(title: "Calories", unit: "kcal", text: $form.macros.kcal.text, id: "nutrition.entryEdit.kcal")
                    NutritionField(title: "Protein", unit: "g", text: $form.macros.protein.text, id: "nutrition.entryEdit.protein")
                    NutritionField(title: "Carbs", unit: "g", text: $form.macros.carbs.text, id: "nutrition.entryEdit.carbs")
                    NutritionField(title: "Fat", unit: "g", text: $form.macros.fat.text, id: "nutrition.entryEdit.fat")
                } header: {
                    Text("Per serving")
                }
                .listRowBackground(AppTheme.surface)

                Section {
                    Picker("Meal", selection: $form.slotId) {
                        Text("No meal").tag(UUID?.none)
                        ForEach(viewModel.slots) { slot in Text(slot.name).tag(UUID?.some(slot.id)) }
                    }
                    .accessibilityIdentifier("nutrition.entryEdit.meal")
                }
                .listRowBackground(AppTheme.surface)

                Section {
                    Button(role: .destructive) {
                        viewModel.delete(entry)
                        dismiss()
                    } label: {
                        Label("Delete entry", systemImage: "trash").frame(minHeight: 44)
                    }
                    .accessibilityIdentifier("nutrition.entryEdit.delete")
                }
                .listRowBackground(AppTheme.surface)
            }
            .nutritionFormStyle()
            .navigationTitle("Edit entry")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(!form.canSave)
                        .accessibilityIdentifier("nutrition.entryEdit.save")
                }
            }
            .onAppear(perform: load)
        }
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        form = EntryEditForm(entry)
    }

    private func save() {
        guard let updated = form.applied(to: entry) else { return }
        viewModel.update(updated)
        dismiss()
    }
}
