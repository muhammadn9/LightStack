import UIKit
import CoreText

/// What the PDF header says about the export.
struct ExportPDFHeader {
    let dateRange: String
    let included: String
    let totals: String
}

/// Lays a workout history out as a black-on-white US Letter training log with selectable text.
enum WorkoutExportPDFRenderer {

    static let pageSize = CGSize(width: 612, height: 792)
    private static let margin: CGFloat = 54
    private static let contentBottom: CGFloat = 732
    private static var contentWidth: CGFloat { pageSize.width - margin * 2 }

    // MARK: - Pagination

    struct Block {
        var height: CGFloat
        var spaceBefore: CGFloat = 0
        /// Must be on the same page as the block after it (headings).
        var keepWithNext: Bool = false
    }

    /// Block indices per page. A run of `keepWithNext` blocks moves to the next page together with
    /// the block that follows it, so a heading is never left at the bottom of a page.
    static func paginate(_ blocks: [Block], pageHeight: CGFloat) -> [[Int]] {
        var pages: [[Int]] = []
        var page: [Int] = []
        var y: CGFloat = 0
        for (i, block) in blocks.enumerated() {
            var needed = block.height
            if block.keepWithNext && (i == 0 || !blocks[i - 1].keepWithNext) {
                var j = i
                var run = block.height
                while blocks[j].keepWithNext && j + 1 < blocks.count {
                    j += 1
                    run += blocks[j].spaceBefore + blocks[j].height
                }
                if run <= pageHeight { needed = run }
            }
            let gap = page.isEmpty ? 0 : block.spaceBefore
            if !page.isEmpty && y + gap + needed > pageHeight {
                pages.append(page)
                page = []
                y = 0
            }
            y += (page.isEmpty ? 0 : block.spaceBefore) + block.height
            page.append(i)
        }
        if !page.isEmpty { pages.append(page) }
        return pages
    }

    // MARK: - Lines

    private enum Style {
        case title, meta, heading, detail, note, exercise, set, setNote

        var font: UIFont {
            switch self {
            case .title: return .systemFont(ofSize: 20, weight: .bold)
            case .meta, .detail, .note: return .systemFont(ofSize: 10)
            case .heading: return .systemFont(ofSize: 13, weight: .bold)
            case .exercise: return .systemFont(ofSize: 11, weight: .semibold)
            case .set: return .monospacedDigitSystemFont(ofSize: 10.5, weight: .regular)
            case .setNote: return .italicSystemFont(ofSize: 9.5)
            }
        }

        var color: UIColor {
            switch self {
            case .meta, .detail, .note, .setNote: return UIColor(white: 0.25, alpha: 1)
            default: return .black
            }
        }

        var indent: CGFloat {
            switch self {
            case .set: return 14
            case .setNote: return 28
            default: return 0
            }
        }
    }

    private struct Line {
        let text: NSAttributedString
        let indent: CGFloat
        var block: Block
        /// Draws a thin separator above the line.
        var ruled: Bool
    }

    private struct Document {
        var lines: [Line] = []

        /// Wraps `text` to the page width. Only the last wrapped line carries `keep` for body text;
        /// every line of a heading does.
        mutating func add(_ text: String, _ style: Style, spaceBefore: CGFloat = 0,
                          keep: Bool = false, ruled: Bool = false) {
            let clean = text.replacingOccurrences(of: "\r\n", with: "\n")
                .replacingOccurrences(of: "\r", with: "\n")
                .replacingOccurrences(of: "\t", with: " ")
            let wrapped = WorkoutExportPDFRenderer.wrap(
                clean,
                attributes: [.font: style.font, .foregroundColor: style.color],
                width: WorkoutExportPDFRenderer.contentWidth - style.indent)
            for (i, line) in wrapped.enumerated() {
                let block = Block(height: ceil(style.font.lineHeight) + 2,
                                  spaceBefore: i == 0 ? spaceBefore : 0,
                                  keepWithNext: keep)
                lines.append(Line(text: line, indent: style.indent, block: block, ruled: ruled && i == 0))
            }
        }
    }

    private static func wrap(_ text: String, attributes: [NSAttributedString.Key: Any],
                             width: CGFloat) -> [NSAttributedString] {
        let attributed = NSAttributedString(string: text, attributes: attributes)
        let typesetter = CTTypesetterCreateWithAttributedString(attributed)
        var lines: [NSAttributedString] = []
        var start = 0
        while start < attributed.length {
            let count = max(1, CTTypesetterSuggestLineBreak(typesetter, start, Double(width)))
            var range = NSRange(location: start, length: min(count, attributed.length - start))
            start += range.length
            let string = attributed.string as NSString
            while range.length > 0,
                  let scalar = UnicodeScalar(string.character(at: range.location + range.length - 1)),
                  CharacterSet.whitespacesAndNewlines.contains(scalar) {
                range.length -= 1
            }
            lines.append(attributed.attributedSubstring(from: range))
        }
        return lines
    }

    // MARK: - Content

    static func setText(_ set: WorkoutSet, of exercise: Exercise, unit: BodyWeightUnit) -> String {
        var parts: [String] = []
        if exercise.trackingType == .cardio {
            let summary = CardioFormatting.loggedSummary(durationSeconds: set.durationSeconds,
                                                         distanceMiles: set.distanceMiles,
                                                         inclineLevel: set.inclineLevel)
            parts.append(summary.isEmpty ? "Logged" : summary)
        } else {
            let weight = WorkoutExportCSVBuilder.weightText(set.weightLbs, unit: unit)
            parts.append("\(weight) \(WorkoutExportCSVBuilder.unitLabel(unit)) \u{00D7} \(set.reps)")
            if let rir = set.rir { parts.append("RIR \(rir)") }
        }
        if set.isPR { parts.append("PR") }
        return "Set \(set.setNumber):  " + parts.joined(separator: " · ")
    }

    private static func tags(_ entry: ExportExercise) -> [String] {
        var tags: [String] = []
        if entry.exercise.isPerArm { tags.append("per arm") }
        if let label = entry.supersetLabel { tags.append("Superset \(label)") }
        return tags
    }

    private static func addSets(_ entry: ExportExercise, unit: BodyWeightUnit, to document: inout Document) {
        for set in entry.sets {
            let note = set.userFeedback?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            document.add(setText(set, of: entry.exercise, unit: unit), .set, keep: !note.isEmpty)
            if !note.isEmpty { document.add(note, .setNote) }
        }
    }

    private static func workoutTitle(_ workout: Workout, date: DateFormatter) -> String {
        let type = workout.workoutType.trimmingCharacters(in: .whitespacesAndNewlines)
        return date.string(from: workout.date) + (type.isEmpty ? "" : " — \(type)")
    }

    private static func addByWorkout(_ workouts: [ExportWorkout], unit: BodyWeightUnit,
                                     date: DateFormatter, to document: inout Document) {
        for item in workouts {
            document.add(workoutTitle(item.workout, date: date), .heading, spaceBefore: 18, keep: true, ruled: true)
            if let minutes = item.workout.durationMinutes {
                document.add("Duration: \(minutes) min", .detail, keep: true)
            }
            if let note = item.workout.userNote?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty {
                document.add("Note: \(note)", .note)
            }
            for entry in item.exercises {
                document.add(([entry.exercise.name] + tags(entry)).joined(separator: "  ·  "),
                             .exercise, spaceBefore: 8, keep: true)
                addSets(entry, unit: unit, to: &document)
            }
        }
    }

    /// Exercise by exercise, each date by date. `workouts` are oldest first.
    private static func addByExercise(_ workouts: [ExportWorkout], unit: BodyWeightUnit,
                                      date: DateFormatter, to document: inout Document) {
        for option in WorkoutExportFilter.exerciseOptions(in: workouts) {
            document.add(option.name, .heading, spaceBefore: 18, keep: true, ruled: true)
            for item in workouts {
                for entry in item.exercises where WorkoutExportFilter.nameKey(entry.exercise.name) == option.key {
                    let title = ([workoutTitle(item.workout, date: date)] + tags(entry)).joined(separator: "  ·  ")
                    document.add(title, .exercise, spaceBefore: 8, keep: true)
                    addSets(entry, unit: unit, to: &document)
                }
            }
        }
    }

    // MARK: - Rendering

    static func render(_ workouts: [ExportWorkout], header: ExportPDFHeader, groupByExercise: Bool,
                       unit: BodyWeightUnit, calendar: Calendar) -> Data {
        let date = DateFormatter.exportFormatter("EEE, MMM d, yyyy", calendar: calendar)
        var document = Document()
        document.add("LightStack Training Log", .title)
        document.add(header.dateRange, .meta, spaceBefore: 4)
        document.add(header.included, .meta)
        document.add(header.totals, .meta)
        if groupByExercise {
            addByExercise(workouts, unit: unit, date: date, to: &document)
        } else {
            addByWorkout(workouts, unit: unit, date: date, to: &document)
        }

        let lines = document.lines
        let pages = paginate(lines.map(\.block), pageHeight: contentBottom - margin)
        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [kCGPDFContextTitle as String: "LightStack Training Log"]
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: pageSize), format: format)
        return renderer.pdfData { context in
            for (number, indices) in pages.enumerated() {
                context.beginPage()
                UIColor.white.setFill()
                context.fill(CGRect(origin: .zero, size: pageSize))
                var y = margin
                for (position, index) in indices.enumerated() {
                    let line = lines[index]
                    if position > 0 {
                        y += line.block.spaceBefore
                        if line.ruled {
                            UIColor(white: 0.75, alpha: 1).setFill()
                            context.fill(CGRect(x: margin, y: y - line.block.spaceBefore / 2,
                                                width: contentWidth, height: 0.5))
                        }
                    }
                    line.text.draw(at: CGPoint(x: margin + line.indent, y: y))
                    y += line.block.height
                }
                let footer = NSAttributedString(
                    string: "Page \(number + 1) of \(pages.count)",
                    attributes: [.font: UIFont.systemFont(ofSize: 9), .foregroundColor: UIColor(white: 0.35, alpha: 1)])
                footer.draw(at: CGPoint(x: (pageSize.width - footer.size().width) / 2, y: pageSize.height - 40))
            }
        }
    }
}
