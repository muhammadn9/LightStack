import SwiftUI
import UIKit

/// Sheet that exports logged workouts as a spreadsheet or a PDF.
struct WorkoutExportView: View {
    @EnvironmentObject var environment: AppEnvironment
    @Environment(\.dismiss) private var dismiss

    let userId: UUID

    @State private var selection: ExportSelection
    @State private var history: [ExportWorkout] = []
    @State private var exerciseOptions: [ExportExerciseOption] = []
    @State private var routineOptions: [String] = []
    @State private var isLoading = true
    @State private var loadFailed = false
    @State private var isExporting = false
    @State private var hasExported = false
    @State private var errorMessage: String?
    @State private var sharedFile: SharedFile?

    private struct SharedFile: Identifiable {
        let url: URL
        var id: URL { url }
    }

    init(userId: UUID) {
        self.userId = userId
        let calendar = WorkoutExportFilter.defaultCalendar
        let today = calendar.startOfDay(for: Date())
        var initial = ExportSelection()
        initial.customFrom = calendar.date(byAdding: .day, value: -29, to: today) ?? today
        initial.customTo = today
        _selection = State(initialValue: initial)
    }

    var body: some View {
        let matching = WorkoutExportFilter.apply(selection, to: history)
        NavigationStack {
            ZStack {
                AppTheme.backgroundGradient.ignoresSafeArea()
                ScrollView {
                    VStack(spacing: 16) {
                        rangeCard
                        includeCard
                        formatCard
                    }
                    .padding(16)
                }
            }
            .safeAreaInset(edge: .bottom) { exportBar(matching) }
            .navigationTitle("Export Workouts")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(hasExported ? "Done" : "Cancel") { dismiss() }
                        .accessibilityIdentifier(hasExported ? "export.done" : "export.cancel")
                }
            }
        }
        .task { await load() }
        .onReceive(NotificationCenter.default.publisher(for: .syncRestoreDidChangeLocalData)) { _ in
            Task { await load() }
        }
        .onChange(of: selection.range) { _, _ in errorMessage = nil }
        .onChange(of: selection.format) { _, _ in errorMessage = nil }
        .sheet(item: $sharedFile) { file in
            ActivityShareSheet(url: file.url) { sharedFile = nil }
                .presentationDetents([.medium, .large])
                .ignoresSafeArea()
        }
    }

    // MARK: - Cards

    private var rangeCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Time range")
            FlowLayout(spacing: 8) {
                ForEach(ExportTimeRange.allCases, id: \.self) { range in
                    ExportChip(label: range.label, isSelected: selection.range == range) {
                        selection.range = range
                    }
                    .accessibilityIdentifier("export.range.\(range.rawValue)")
                }
            }
            if selection.range == .custom {
                DatePicker("From", selection: $selection.customFrom, in: ...selection.customTo,
                           displayedComponents: .date)
                    .accessibilityIdentifier("export.from")
                DatePicker("To", selection: $selection.customTo, in: selection.customFrom...,
                           displayedComponents: .date)
                    .accessibilityIdentifier("export.to")
            }
        }
        .tint(AppTheme.accent)
        .frame(maxWidth: .infinity, alignment: .leading)
        .lsCard()
    }

    private var includeCard: some View {
        VStack(alignment: .leading, spacing: 4) {
            sectionTitle("Include")
            ForEach(ExportScope.allCases, id: \.self) { scope in
                ExportOptionRow(label: scope.label, isSelected: selection.scope == scope,
                                symbols: ("largecircle.fill.circle", "circle")) {
                    selection.scope = scope
                }
                .accessibilityIdentifier("export.scope.\(scope.rawValue)")
            }
            switch selection.scope {
            case .all:
                EmptyView()
            case .exercises:
                Divider()
                NavigationLink {
                    ExportExercisePicker(options: exerciseOptions, selected: $selection.exerciseKeys)
                } label: {
                    HStack {
                        Text(exercisePickerTitle)
                            .multilineTextAlignment(.leading)
                        Spacer()
                        Image(systemName: "chevron.right")
                    }
                    .foregroundStyle(AppTheme.accent)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .accessibilityIdentifier("export.chooseExercises")
            case .routineDays:
                Divider()
                if routineOptions.isEmpty && !isLoading {
                    Text("No routine days logged yet.")
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.textSecondary)
                }
                ForEach(routineOptions, id: \.self) { type in
                    let key = WorkoutExportFilter.nameKey(type)
                    ExportOptionRow(label: type, isSelected: selection.routineKeys.contains(key)) {
                        selection.routineKeys.formSymmetricDifference([key])
                    }
                    .accessibilityIdentifier("export.routine.\(type)")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .lsCard()
    }

    private var formatCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Format")
            FlowLayout(spacing: 8) {
                ForEach(ExportFormat.allCases, id: \.self) { format in
                    ExportChip(label: format.label, isSelected: selection.format == format) {
                        selection.format = format
                    }
                    .accessibilityIdentifier("export.format.\(format.rawValue)")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .lsCard()
    }

    private func exportBar(_ matching: [ExportWorkout]) -> some View {
        let reason = disabledReason(matching)
        return VStack(spacing: 8) {
            if !isLoading {
                Text(WorkoutExportFilter.summary(matching))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.textPrimary)
                    .accessibilityIdentifier("export.summary")
            }
            if let reason {
                Text(reason)
                    .font(.footnote)
                    .foregroundStyle(AppTheme.textSecondary)
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("export.reason")
            }
            if let errorMessage {
                Text(errorMessage)
                    .font(.footnote)
                    .foregroundStyle(AppTheme.destructive)
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("export.error")
            }
            Button {
                export(matching)
            } label: {
                if isExporting {
                    ProgressView().tint(AppTheme.onAccent)
                } else {
                    Label("Export", systemImage: "square.and.arrow.up")
                }
            }
            .buttonStyle(WaxSealButtonStyle())
            .disabled(reason != nil || isExporting)
            .opacity(reason != nil ? 0.4 : 1)
            .accessibilityIdentifier("export.button")
        }
        .padding(16)
        .frame(maxWidth: .infinity)
        .background(AppTheme.surface.ignoresSafeArea(edges: .bottom))
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.headline)
            .foregroundStyle(AppTheme.textPrimary)
            .accessibilityAddTraits(.isHeader)
    }

    private var exercisePickerTitle: String {
        let count = exerciseOptions.filter { selection.exerciseKeys.contains($0.key) }.count
        return count == 0 ? "Choose exercises" : "\(count) exercise\(count == 1 ? "" : "s") selected"
    }

    private func disabledReason(_ matching: [ExportWorkout]) -> String? {
        if isLoading { return "Loading your history…" }
        if loadFailed { return "Couldn't read your history. Close this screen and try again." }
        if history.isEmpty { return "No logged workouts yet." }
        if selection.scope == .exercises && selection.exerciseKeys.isEmpty { return "Choose at least one exercise." }
        if selection.scope == .routineDays && selection.routineKeys.isEmpty { return "Choose at least one routine day." }
        if matching.isEmpty { return "Nothing matches this time range and selection." }
        return nil
    }

    // MARK: - Actions

    @MainActor
    private func load() async {
        let service = WorkoutExportService(localStorage: environment.localStorageService, userId: userId)
        do {
            let loaded = try await service.loadHistory()
            history = loaded
            exerciseOptions = WorkoutExportFilter.exerciseOptions(in: loaded)
            routineOptions = WorkoutExportFilter.routineOptions(in: loaded)
            loadFailed = false
        } catch {
            loadFailed = true
        }
        isLoading = false
    }

    @MainActor
    private func export(_ workouts: [ExportWorkout]) {
        isExporting = true
        errorMessage = nil
        let selection = selection
        let unit = BodyWeightUnit.current()
        Task {
            do {
                let url = try await Task.detached(priority: .userInitiated) {
                    try WorkoutExportService.writeFile(workouts, selection: selection, unit: unit)
                }.value
                sharedFile = SharedFile(url: url)
                hasExported = true
            } catch {
                errorMessage = "Couldn't create the file. Check that your iPhone has free space and try again."
            }
            isExporting = false
        }
    }
}

// MARK: - Controls

private struct ExportChip: View {
    let label: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(isSelected ? AppTheme.onAccent : AppTheme.textPrimary)
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .background(isSelected ? AppTheme.accent : AppTheme.surfaceElevated, in: Capsule())
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.selection, trigger: isSelected)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct ExportOptionRow: View {
    let label: String
    let isSelected: Bool
    var symbols: (on: String, off: String) = ("checkmark.circle.fill", "circle")
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: isSelected ? symbols.on : symbols.off)
                    .foregroundStyle(isSelected ? AppTheme.accent : AppTheme.textSecondary)
                    .accessibilityHidden(true)
                Text(label)
                    .foregroundStyle(AppTheme.textPrimary)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Searchable multi-select of every exercise in the history.
private struct ExportExercisePicker: View {
    let options: [ExportExerciseOption]
    @Binding var selected: Set<String>
    @State private var search = ""

    private var shown: [ExportExerciseOption] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return query.isEmpty ? options : options.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        List {
            if shown.isEmpty {
                Text(options.isEmpty ? "No exercises logged yet." : "No exercises match your search.")
                    .foregroundStyle(AppTheme.textSecondary)
                    .listRowBackground(AppTheme.surface)
            }
            ForEach(shown) { option in
                ExportOptionRow(label: option.name, isSelected: selected.contains(option.key)) {
                    selected.formSymmetricDifference([option.key])
                }
                .accessibilityIdentifier("export.exercise.\(option.name)")
                .listRowBackground(AppTheme.surface)
            }
        }
        .scrollContentBackground(.hidden)
        .background(AppTheme.background.ignoresSafeArea())
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search exercises")
        .navigationTitle("Exercises")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Clear") { selected = [] }
                    .disabled(selected.isEmpty)
                    .accessibilityIdentifier("export.exercises.clear")
            }
        }
    }
}

/// The system share sheet for one file. Shown inside a SwiftUI sheet, so it needs no popover anchor.
private struct ActivityShareSheet: UIViewControllerRepresentable {
    let url: URL
    let onFinish: () -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        controller.completionWithItemsHandler = { _, _, _, _ in onFinish() }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
