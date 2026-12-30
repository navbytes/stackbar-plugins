import StackbarKit
import Foundation

/// A calm to-do list for the menu bar. Type a task the way you would say it
/// ("Call the dentist tomorrow at 2pm", "Water the plants every Sunday") and
/// the date, time and repeat come out of the words. Today's tasks sit on
/// top, the rest wait below, and a timed task taps you on the shoulder when
/// it is due. Ticking off a repeating task moves it to its next day. Every
/// tick, delete and reschedule can be undone.
///
/// Tasks live in Apple Reminders by default, so they reach the iPhone, iPad
/// and Watch, and Reminders lists are the categories. If Reminders access
/// is declined, or Settings says "This Mac only", they stay on this Mac.
/// A big task breaks into small, medium and big steps.
@main
final class Todo: StackbarPlugin {
    static let manifest = Manifest(
        id: "io.navbytes.stackbar.plugins.todo",
        name: "Todo",
        version: "2.4.0",
        summary: "A calm to-do list that understands dates as you type them, kept in Apple Reminders so it's on all your devices.",
        surfaces: [.menuBar, .panel, .settings, .widget],
        triggers: [.launch, .every(.seconds(30)), .wake, .reminders],
        capabilities: [.reminders],
        minimumStackbar: "0.90.0",
        homepage: "https://github.com/navbytes/stackbar-plugins/tree/main/Productivity/Todo",
        accent: .orange,
        symbol: "checklist"
    )

    // MARK: Previews

    static let previews: [PreviewScene<Todo>] = [
        PreviewScene("hero", "Type it the way you'd say it; dates are understood") { plugin in
            plugin.tasks = samples(now: plugin.now)
        },
        PreviewScene("widget", "Today's list on your desktop", surface: .widget) { plugin in
            plugin.tasks = samples(now: plugin.now)
        },
    ]

    static func samples(now: Date) -> [Item] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        func at(_ days: Int, _ hour: Int?) -> Date? {
            let day = calendar.date(byAdding: .day, value: days, to: today) ?? today
            return hour.flatMap { calendar.date(bySettingHour: $0, minute: 0, second: 0, of: day) } ?? day
        }
        let list: [(String, Int?, Int?, Repeat?, Bool, Bool)] = [
            ("Send the invoice to Northwind", -1, nil, nil, true, false),
            ("Call mum", 0, 18, nil, false, false),
            ("Review Priya's checkout PR", 0, 15, nil, true, false),
            ("Water the plants", 0, nil, .weekly, false, false),
            ("Book flights for the offsite", 1, nil, nil, false, false),
            ("Stand-up notes", 1, 9, .weekdays, false, false),
            ("Renew passport", 12, nil, nil, false, false),
            ("Read the SwiftUI layout chapter", nil, nil, nil, false, false),
            ("Buy coffee beans", 0, nil, nil, false, true),
        ]
        return list.enumerated().map { index, entry in
            let (title, days, hour, repeats, important, finished) = entry
            var item = Item(id: "sample-\(index)", title: title, due: days.flatMap { at($0, hour) }, hasTime: hour != nil,
                            repeats: repeats, important: important, created: now.addingTimeInterval(-86400 * 3))
            if finished { item.done = now.addingTimeInterval(-3600) }
            if title.hasPrefix("Book flights") {
                item.steps = [Step(id: "s1", title: "Pick the dates with the team", done: true), Step(id: "s2", title: "Compare two airlines"), Step(id: "s3", title: "Book and share the plan", size: .medium)]
            }
            return item
        }
    }

    /// Warm and quiet: the earthy orange of the shared design system.
    let theme = Theme.orange

    @Stored("tasks") var tasks: [Item] = []
    @Stored("menuBarShows") var menuBarShows = MenuBarShows.today.rawValue
    @Stored("reminders") var reminders = true
    @Stored("sound") var sound = false
    @Stored("summaryHour") var summaryHour = -1
    @Stored("lastSummary") var lastSummary = ""
    @Stored("keepDoneDays") var keepDoneDays = 7
    @Stored("showDone") var showDone = false
    @Stored("storage") var storage = Storage.reminders.rawValue
    /// Each task as it was last written to or read from Reminders, by id:
    /// what a change is measured against, so only changed fields are sent.
    @Stored("mirror") var mirror: [String: Item] = [:]
    /// The Reminders list the panel shows; empty for all.
    @Stored("listFilter") var listFilter = ""
    @Stored("nudgeHour") var nudgeHour = -1
    @Stored("lastNudge") var lastNudge = ""

    /// Whether Reminders said yes, as of the last refresh.
    var access: ReminderAccess?
    var lists: [ReminderList] = []
    /// The last thing that went wrong talking to Reminders.
    var syncProblem: String?
    /// The task whose step field is open.
    var breaking: String?

    var now = Date()
    /// The task open in the inline editor.
    var editing: String?
    /// What just happened, with the list as it was before, for Undo.
    var notice: Notice?

    struct Notice {
        var text: String
        var before: [Item]?
        var at: Date
    }

    enum Storage: String, CaseIterable {
        case reminders = "Reminders"
        case local = "This Mac only"
    }

    /// Tasks go to and come from Reminders right now.
    var syncing: Bool { storage == Storage.reminders.rawValue && access == .granted }

    enum MenuBarShows: String, CaseIterable {
        case today = "Count for today"
        case next = "Next task"
        case open = "Count of all open"
        case icon = "Icon only"
    }

    /// The 30-second tick only needs to be a safety net for Reminders: changes
    /// on other devices arrive through the `.reminders` trigger, and this
    /// Mac's own go out when they're made. The tick still checks what is due.
    static let tickSyncEvery: TimeInterval = 300

    /// After a failed sync, the next 30-second tick tries again.
    static let retrySyncEvery: TimeInterval = 25

    var lastSync = Date.distantPast
    /// Tasks whose last push failed: the pull must not replace their local
    /// edits with Reminders' older copy.
    var unpushed: Set<String> = []
    /// How often a delete has failed, by task id, so one that can never
    /// succeed is given up on.
    var deleteFailures: [String: Int] = [:]
    static let deleteAttempts = 5

    func refresh() async throws {
        now = Date()
        if Stackbar.refreshReason != .interval || now.timeIntervalSince(lastSync) >= (syncProblem == nil ? Self.tickSyncEvery : Self.retrySyncEvery) {
            lastSync = now
            await sync()
        }
        remind()
        summarize()
        nudge()
        tidy()
        if let notice, now.timeIntervalSince(notice.at) > 20, editing == nil { self.notice = nil }
    }

}
