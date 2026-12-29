import StackbarKit
import Foundation

// MARK: - Model

struct Item: Codable, Equatable, Identifiable {
    var id: String
    var title: String
    var due: Date?
    /// Whether `due` has a time of day, or only a day.
    var hasTime: Bool
    var repeats: Repeat?
    var important: Bool
    var created: Date
    var done: Date?
    /// The reminder for the current `due` has gone out.
    var reminded = false
    /// The Reminders list, or nil for the default one (or no Reminders).
    var list: String?
    /// The reminder this task is, once it has been saved to Reminders.
    var remote: String?
    var external: String?
    /// The reminder's own notes, without the steps.
    var notes: String?
    var steps: [Step]?

    /// The step to do next: small ones first, then medium, then big, in
    /// the order they were added.
    var nextStep: Step? {
        let open = (steps ?? []).filter { !$0.done }
        return open.first { $0.size == .small } ?? open.first { $0.size == .medium } ?? open.first
    }

    init(id: String, title: String, due: Date?, hasTime: Bool, repeats: Repeat?, important: Bool, created: Date) {
        self.id = id
        self.title = title
        self.due = due
        self.hasTime = hasTime
        self.repeats = repeats
        self.important = important
        self.created = created
    }
}

enum Repeat: String, Codable, CaseIterable {
    case daily = "Daily", weekdays = "Weekdays", weekly = "Weekly", monthly = "Monthly", yearly = "Yearly"
}

/// One piece of a task broken down. Small, medium or big, like Little
/// Things' sizes, so the next thing to do can be a small one.
struct Step: Codable, Equatable, Identifiable {
    enum Size: String, Codable, CaseIterable {
        case small = "S", medium = "M", big = "B"

        var next: Size {
            switch self {
            case .small: return .medium
            case .medium: return .big
            case .big: return .small
            }
        }
    }

    var id: String
    var title: String
    var size: Size
    var done: Bool

    init(id: String = UUID().uuidString, title: String, size: Size = .small, done: Bool = false) {
        self.id = id
        self.title = title
        self.size = size
        self.done = done
    }
}

