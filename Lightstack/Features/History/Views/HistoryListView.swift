import SwiftUI

/// Chronological list of past workout sessions.
/// Shows workout type, date, volume, and exercise count.
struct HistoryListView: View {
    @EnvironmentObject var environment: AppEnvironment
    @State private var viewModel: HistoryViewModel?
    @State private var showImport = false
    @State private var showExport = false

    var body: some View {
        NavigationStack {
            ZStack {
                AppTheme.backgroundGradient.ignoresSafeArea()

                if let vm = viewModel {
                    HistoryContentView(viewModel: vm, onImport: { showImport = true })
                } else {
                    ProgressView()
                        .tint(AppTheme.accent)
                }
            }
            .navigationBarHidden(true)
            .safeAreaInset(edge: .top) {
                if viewModel != nil {
                    HStack {
                        Spacer()
                        if let vm = viewModel {
                            ExportButton(viewModel: vm) { showExport = true }
                        }
                        Button { showImport = true } label: {
                            Image(systemName: "square.and.arrow.down")
                                .font(.title3)
                                .foregroundStyle(AppTheme.accent)
                                .frame(minWidth: 44, minHeight: 44)
                        }
                        .accessibilityIdentifier("importWorkoutsButton")
                        .accessibilityLabel("Import workouts")
                        SideSwitchButton()
                    }
                    .padding(.horizontal, 16)
                }
            }
            .sheet(isPresented: $showImport) {
                if let userId = environment.authService.currentUser()?.userId {
                    WorkoutImportView(userId: userId) { loadHistory() }
                        .keyboardDoneButton()
                }
            }
            .sheet(isPresented: $showExport) {
                if let userId = environment.authService.currentUser()?.userId {
                    WorkoutExportView(userId: userId)
                        .keyboardDoneButton()
                }
            }
            .onAppear { loadHistory() }
            .onReceive(NotificationCenter.default.publisher(for: .syncRestoreDidChangeLocalData)) { _ in
                loadHistory()
            }
        }
    }

    // MARK: - Helpers

    private func loadHistory() {
        guard let userId = environment.authService.currentUser()?.userId else { return }
        if viewModel == nil {
            let vm = environment.makeHistoryViewModel()
            viewModel = vm
        }
        viewModel?.loadWorkouts(userId: userId)
    }
}

// MARK: - ExportButton

/// Hidden while there is no history at all (not merely while a filter shows nothing).
private struct ExportButton: View {
    @ObservedObject var viewModel: HistoryViewModel
    let action: () -> Void

    var body: some View {
        if !viewModel.allWorkouts.isEmpty {
            Button(action: action) {
                Image(systemName: "square.and.arrow.up")
                    .font(.title3)
                    .foregroundStyle(AppTheme.accent)
                    .frame(minWidth: 44, minHeight: 44)
            }
            .accessibilityIdentifier("exportWorkoutsButton")
            .accessibilityLabel("Export workouts")
        }
    }
}

// MARK: - HistoryContentView

private struct HistoryContentView: View {
    @EnvironmentObject var environment: AppEnvironment
    @ObservedObject var viewModel: HistoryViewModel
    let onImport: () -> Void

    var body: some View {
        if viewModel.workouts.isEmpty && !viewModel.isLoading {
            emptyState
        } else {
            VStack(spacing: 0) {
                filterChips
                    .padding(.top, 16)
                List {
                    ForEach(viewModel.workouts) { workout in
                        NavigationLink(destination: WorkoutDetailView(workout: workout, viewModel: viewModel)) {
                            workoutCard(workout: workout)
                        }
                        .hidingListChevron()
                        .accessibilityIdentifier("historyRow.\(workout.workoutType)")
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button(role: .destructive) {
                                if let userId = environment.authService.currentUser()?.userId {
                                    viewModel.deleteWorkout(workout, userId: userId)
                                }
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                        .contextMenu {
                            Button(role: .destructive) {
                                if let userId = environment.authService.currentUser()?.userId {
                                    viewModel.deleteWorkout(workout, userId: userId)
                                }
                            } label: {
                                Label("Delete Workout", systemImage: "trash")
                            }
                        }
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 16) {
            Image(systemName: "clock.arrow.circlepath")
                .scaledSymbol(size: 60)
                .foregroundStyle(AppTheme.accent.opacity(0.5))
            Text("No workout history yet")
                .font(AppTheme.playfair(16, weight: .bold))
                .foregroundStyle(AppTheme.textPrimary)
            Text("Complete your first workout to see it here")
                .font(AppTheme.caveat(14))
                .foregroundStyle(AppTheme.textSecondary)
                .multilineTextAlignment(.center)
            Button(action: onImport) {
                Label("Import past workouts", systemImage: "square.and.arrow.down")
            }
            .buttonStyle(WaxSealButtonStyle(isSecondary: true))
            .accessibilityIdentifier("importWorkoutsEmptyButton")
            .padding(.top, 8)
        }
        .padding(40)
    }

    private var filterChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                JournalChip(label: "All", isSelected: viewModel.filterType == nil) {
                    if let userId = environment.authService.currentUser()?.userId {
                        viewModel.setFilter(nil, userId: userId)
                    }
                }
                ForEach(viewModel.availableTypes, id: \.self) { type in
                    JournalChip(label: type, isSelected: viewModel.filterType == type) {
                        if let userId = environment.authService.currentUser()?.userId {
                            viewModel.setFilter(type, userId: userId)
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
        }
    }

    private func workoutCard(workout: Workout) -> some View {
        let summary = viewModel.workoutSummary(workout)
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(spacing: 2) {
                    Text(DateFormatter.dayAbbreviation.string(from: workout.date).uppercased())
                        .font(AppTheme.caveat(10, weight: .bold))
                        .foregroundStyle(AppTheme.textSecondary)
                    Text(DateFormatter.dayNumber.string(from: workout.date))
                        .font(AppTheme.plexMono(20, weight: .bold))
                        .foregroundStyle(AppTheme.accent)
                }
                .frame(width: 50)
                VStack(alignment: .leading, spacing: 4) {
                    Text(workout.workoutType)
                        .font(AppTheme.playfair(15, weight: .bold))
                        .foregroundStyle(AppTheme.textPrimary)
                    HStack(spacing: 12) {
                        Label("\(summary.exerciseCount) exercises", systemImage: "figure.strengthtraining.traditional")
                        if let duration = workout.durationMinutes {
                            Label("\(duration) min", systemImage: "clock")
                        }
                        Label(formatVolume(summary.totalVolume), systemImage: "scalemass")
                    }
                    .font(AppTheme.plexMono(10))
                    .foregroundStyle(AppTheme.textSecondary)
                }
                Spacer()
                if #available(iOS 18.0, *) {
                    Image(systemName: "chevron.right")
                        .foregroundStyle(AppTheme.textSecondary)
                }
            }
        }
        .cardStyle()
    }

    private func formatVolume(_ volume: Double) -> String {
        if volume >= 1_000_000 { return String(format: "%.1fM lbs", volume / 1_000_000) }
        if volume >= 1_000 { return String(format: "%.0fK lbs", volume / 1_000) }
        return String(format: "%.0f lbs", volume)
    }
}

private extension View {
    /// The card draws its own chevron, so the list's disclosure indicator goes (iOS 18+). On iOS 17 the list's
    /// own indicator stays and the card draws none, so there is always exactly one.
    @ViewBuilder
    func hidingListChevron() -> some View {
        if #available(iOS 18.0, *) {
            self.navigationLinkIndicatorVisibility(.hidden)
        } else {
            self
        }
    }
}
