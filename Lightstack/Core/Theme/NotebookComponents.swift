import SwiftUI

// MARK: - Note Card

/// Reusable card for workout notes (setup, AI progression, user notes).
/// Hidden automatically when `content` is nil or empty.
struct NoteCardView: View {
    let icon: String
    let iconColor: Color
    let title: String
    let content: String?

    var body: some View {
        if let text = content, !text.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Image(systemName: icon)
                        .foregroundStyle(iconColor)
                    Text(title)
                        .font(AppTheme.playfairItalic(16, weight: .bold))
                        .foregroundStyle(AppTheme.textPrimary)
                }

                Text(text)
                    .font(AppTheme.caveat(14))
                    .foregroundStyle(AppTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .cardStyle()
        }
    }
}

// MARK: - Ink Divider

/// Hairline horizontal rule — replaces Divider().
struct InkDivider: View {
    var body: some View {
        Rectangle()
            .fill(AppTheme.border)
            .frame(height: 0.5)
    }
}

// MARK: - Set Number Circle

/// Circle badge for set numbers. Filled when logged, outlined when pending.
struct SetNumberCircle: View {
    let number: Int
    let isLogged: Bool

    @ScaledMetric(relativeTo: .caption2) private var diameter: CGFloat = 18

    var body: some View {
        ZStack {
            Circle()
                .fill(isLogged ? AppTheme.accent : Color.clear)
            Circle()
                .stroke(isLogged ? AppTheme.accent : AppTheme.bindingHole, lineWidth: 1.5)
            Text("\(number)")
                .font(AppTheme.plexMono(8, weight: .bold))
                .foregroundStyle(isLogged ? AppTheme.onAccent : AppTheme.textSecondary)
        }
        .frame(width: diameter, height: diameter)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Set \(number)")
        .accessibilityValue(isLogged ? "Logged" : "Not logged")
    }
}

// MARK: - PR Stamp

/// Red circular stamp for personal records — rotated slightly for authenticity.
struct PRStamp: View {
    @ScaledMetric(relativeTo: .caption2) private var diameter: CGFloat = 31

    var body: some View {
        ZStack {
            Circle()
                .stroke(AppTheme.prStamp, lineWidth: 2)
            Text("PR")
                .font(AppTheme.playfairItalic(8, weight: .bold))
                .foregroundStyle(AppTheme.prStamp)
        }
        .frame(width: diameter, height: diameter)
        .rotationEffect(.degrees(-12))
        .opacity(0.9)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Personal record")
    }
}

// MARK: - Rest Timer Ring

/// Spinning circle for rest timer countdown.
struct RestTimerRing: View {
    let progress: Double // 0.0 to 1.0

    @ScaledMetric(relativeTo: .body) private var diameter: CGFloat = 45

    var body: some View {
        ZStack {
            Circle()
                .stroke(AppTheme.timerTrack, lineWidth: 3.5)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(AppTheme.accent, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.linear(duration: 1.0), value: progress)
        }
        .frame(width: diameter, height: diameter)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Rest timer")
        .accessibilityValue("\(Int(progress * 100)) percent remaining")
    }
}
