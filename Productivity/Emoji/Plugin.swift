import StackbarKit
import Foundation

/// An emoji picker in the palette: a grid you type to narrow ("party",
/// "thumbs", "flag japan") and walk with the arrow keys. Return pastes the
/// emoji into the app you were in; ⌘K copies it instead. The ones you use
/// most come first. The names are Unicode's (Emoji 15.1, CLDR English).
@main
final class Emoji: StackbarPlugin {
    static let manifest = Manifest(
        id: "io.navbytes.stackbar.plugins.emoji",
        name: "Emoji",
        version: "1.2.1",
        summary: "Search every emoji by name in a grid, and paste it where you were typing.",
        surfaces: [.panel, .settings],
        triggers: [.launch],
        capabilities: [.clipboard],
        minimumStackbar: "0.90.0",
        homepage: "https://github.com/navbytes/stackbar-plugins/tree/main/Productivity/Emoji",
        accent: .amber,
        symbol: "face.smiling"
    )

    // MARK: Previews

    static let previews: [PreviewScene<Emoji>] = [
        PreviewScene("hero", "Every emoji, a few letters away") { plugin in
            plugin.uses = ["👍": 9, "🎉": 7, "😂": 6, "🙏": 4, "🔥": 3, "✅": 3, "👀": 2, "❤️": 2]
        },
        PreviewScene("skin-tone", "Your skin tone, every time") { plugin in
            plugin.skinTone = "Medium"
            plugin.uses = ["👍": 9, "👋": 7, "🙏": 6, "👏": 4, "💪": 3, "🎉": 3, "🤞": 2, "👌": 2]
        },
        PreviewScene("first-run", "Every emoji, grouped") { _ in },
    ]

    let theme = Theme.amber

    /// How often each emoji was picked, so favourites come first.
    @Stored("uses") var uses: [String: Int] = [:]
    /// The skin tone for hands and people, by name ("None" leaves them plain).
    @Stored("skinTone") var skinTone = "None"
    var notice: String?

    struct Item: Identifiable, Sendable {
        var emoji: String
        var name: String
        var group: String
        /// The name's words, lowercased, split once instead of on every keystroke.
        var parts: [String]
        var id: String { emoji }

        init(emoji: String, name: String, group: String) {
            self.emoji = emoji
            self.name = name
            self.group = group
            parts = Emoji.words(in: name)
        }
    }

    /// Words are runs of letters and digits: "left-facing fist" is "left", "facing", "fist".
    /// Accents and apostrophes fold away too, so "pinata" finds "piñata" and "cote" finds "Côte d’Ivoire".
    nonisolated static func words(in text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .replacingOccurrences(of: "’", with: "").replacingOccurrences(of: "'", with: "")
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
    }

    static let groupSymbols: [String: String] = ["Smileys & Emotion": "face.smiling", "People & Body": "hand.wave", "Animals & Nature": "pawprint", "Food & Drink": "fork.knife", "Travel & Places": "car", "Activities": "soccerball", "Objects": "lightbulb", "Symbols": "heart", "Flags": "flag"]

    /// Words people type for an emoji, beside Unicode's names (which have no
    /// "lol" or "love"). Every key is an emoji in `table`.
    static let keywords: [String: [String]] = [
        "😀": ["happy", "smile"], "😂": ["lol", "laugh"], "🤣": ["lol", "laugh", "rofl"], "😊": ["happy", "blush"],
        "😍": ["love", "crush"], "🥰": ["love"], "😘": ["kiss"], "😢": ["sad", "cry"], "😭": ["sad", "cry", "sob"],
        "😡": ["angry", "mad"], "😠": ["angry", "mad"], "🤔": ["hmm", "think"], "🙄": ["eyeroll"], "😴": ["sleep", "tired"],
        "🤯": ["mindblown"], "🥳": ["party", "celebrate", "birthday"], "😎": ["cool"], "😅": ["phew", "nervous"],
        "😬": ["awkward", "yikes"], "🤗": ["hug"], "🤦": ["facepalm"], "🤷": ["shrug", "idk"],
        "👍": ["yes", "ok", "like", "approve", "agree"], "👎": ["no", "dislike"], "👏": ["clap", "applause", "bravo"],
        "🙏": ["thanks", "please", "pray"], "👋": ["hi", "hello", "bye", "wave"], "💪": ["strong", "flex"], "👀": ["look", "see"],
        "❤️": ["love"], "💔": ["heartbreak"], "🔥": ["lit", "hot"], "✨": ["magic", "sparkle"],
        "🎉": ["party", "celebrate", "congrats", "tada"], "✅": ["done", "yes", "ok"], "❌": ["no", "wrong"], "⚠️": ["caution"],
        "💯": ["perfect", "100"], "🚀": ["launch", "ship"], "💡": ["idea"], "🐛": ["bug"], "🤝": ["deal"],
        "🙌": ["hooray", "praise"], "😱": ["shock", "scream"], "🤞": ["luck", "hope"], "👌": ["ok", "perfect"],
        "☕": ["coffee"], "🍻": ["cheers"], "💩": ["poop"],
    ]

    /// Every emoji in Unicode's order, read once from `table`.
    static let all: [Item] = {
        var items: [Item] = []
        var group = ""
        for line in table.split(separator: "\n") {
            if line.hasPrefix("# ") {
                group = String(line.dropFirst(2))
                continue
            }
            guard let space = line.firstIndex(of: " ") else { continue }
            var item = Item(emoji: String(line[..<space]), name: String(line[line.index(after: space)...]), group: group)
            item.parts += words(in: keywords[item.emoji]?.joined(separator: " ") ?? "")
            items.append(item)
        }
        return items
    }()

    static let byEmoji: [String: Item] = Dictionary(all.map { ($0.emoji, $0) }, uniquingKeysWith: { first, _ in first })

    static let byGroup: [String: [Item]] = Dictionary(grouping: all, by: \.group)

    static let groups: [String] = {
        var seen: [String] = []
        for item in all where !seen.contains(item.group) { seen.append(item.group) }
        return seen
    }()

    // MARK: Searching

    /// Every typed word must start a word of the name ("thu up" finds
    /// thumbs up); the most used come first, then Unicode's order.
    static func matches(_ query: String, in items: [Item] = all, uses: [String: Int] = [:]) -> [Item] {
        // A pasted emoji finds itself, with or without its variation selector or skin tone.
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        let plain = String(String.UnicodeScalarView(trimmed.unicodeScalars.filter { !(0x1F3FB...0x1F3FF).contains($0.value) }))
        if let item = byEmoji[plain] ?? byEmoji[plain.replacingOccurrences(of: "\u{FE0F}", with: "")] ?? byEmoji[plain + "\u{FE0F}"],
           items.contains(where: { $0.emoji == item.emoji }) {
            return [item]
        }
        // Split like the names are, so "left-facing" and "heart-eyes" match.
        let words = Self.words(in: query)
        // Nothing typed lists everything; only separators (":", "-") match nothing.
        guard !words.isEmpty else { return query.allSatisfy(\.isWhitespace) ? items : [] }
        let found = items.filter { item in
            words.allSatisfy { word in item.parts.contains { $0.hasPrefix(word) } }
        }
        return found.enumerated().sorted { lhs, rhs in
            let left = uses[lhs.element.emoji] ?? 0
            let right = uses[rhs.element.emoji] ?? 0
            return left != right ? left > right : lhs.offset < rhs.offset
        }.map(\.element)
    }

    /// The most used, at most `limit`.
    var frequent: [Item] {
        uses.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.prefix(24).compactMap { Self.byEmoji[$0.key] }
    }

    func picked(_ item: Item) {
        uses[item.emoji, default: 0] += 1
    }

    // MARK: Skin tones

    static let toneNames = ["None", "Light", "Medium-Light", "Medium", "Medium-Dark", "Dark"]
    static let tones: [String: String] = ["Light": "\u{1F3FB}", "Medium-Light": "\u{1F3FC}", "Medium": "\u{1F3FD}", "Medium-Dark": "\u{1F3FE}", "Dark": "\u{1F3FF}"]
    /// Family, bunny-eared pairs and wrestlers: marked as modifier bases, yet with no tone variants.
    static let untoned: Set<Unicode.Scalar> = ["\u{1F46A}", "\u{1F46F}", "\u{1F93C}"]

    /// `emoji` in the chosen skin tone. Only an emoji with exactly one person
    /// or hand gets it, so families and couples stay as they are.
    static func toned(_ emoji: String, _ tone: String) -> String {
        guard let modifier = tones[tone] else { return emoji }
        let scalars = Array(emoji.unicodeScalars)
        if scalars.contains(where: { untoned.contains($0) }) { return emoji }
        let bases = scalars.indices.filter { scalars[$0].properties.isEmojiModifierBase }
        guard bases.count == 1, let at = bases.first else { return emoji }
        var out = String.UnicodeScalarView()
        for (i, scalar) in scalars.enumerated() {
            if i == at + 1, scalar == "\u{FE0F}" { continue }
            out.append(scalar)
            if i == at { out.append(contentsOf: modifier.unicodeScalars) }
        }
        return String(out)
    }

    // MARK: Commands

    static let columns = 8
    /// A grid this long is quick to send and to draw.
    static let limit = 400

    var commands: [Command] {
        Command("search", title: "Search Emoji", subtitle: "Paste an emoji by name", symbol: "face.smiling", keywords: ["emoji", "smiley", "symbol", "character"])
            .view { invocation in
                let text = invocation.text.trimmingCharacters(in: .whitespaces)
                if text.isEmpty {
                    let frequent = self.frequent
                    List {
                        if !frequent.isEmpty {
                            Section("Frequently Used") { self.grid(frequent, prefix: "f") }
                        }
                        ForEach(Self.groups) { group in
                            Section(group) { self.grid(Self.byGroup[group] ?? [], prefix: "") }
                        }
                    }
                } else {
                    let found = Self.matches(text, uses: self.uses)
                    if found.isEmpty {
                        ContentUnavailableView("No emoji for \u{201C}\(text)\u{201D}", symbol: "face.dashed", message: "Try a shorter word, like \u{201C}heart\u{201D} or \u{201C}cat\u{201D}.")
                    } else {
                        List { self.grid(Array(found.prefix(Self.limit)), prefix: "") }
                    }
                }
            }
        // ":heart" at the palette's root: the top matches, Return pastes.
        Command("inline", title: "Emoji by Name", symbol: "face.smiling", keywords: ["emoji"])
            .view { invocation in
                List {
                    ForEach(Array(Self.matches(String(invocation.text.dropFirst()), uses: self.uses).prefix(3))) { item in
                        self.row(item, key: "root-" + item.emoji)
                    }
                }
            }
            .rootSearch(section: "Emoji", matching: #":[A-Za-z0-9][A-Za-z0-9 _-]*"#)
            .stackbarOnly()
    }

    /// `prefix` keeps keys unique when an emoji shows twice (frequent and
    /// its own group).
    @ViewBuilder func grid(_ items: [Item], prefix: String) -> ViewContent {
        Grid(columns: Self.columns) {
            ForEach(items) { item in self.row(item, key: prefix + item.emoji) }
        }
    }

    func row(_ item: Item, key: String) -> Row {
        let shown = Self.toned(item.emoji, skinTone)
        return Row(shown, subtitle: item.name, key: key)
            .preview(text: shown + "  " + item.name, caption: item.group)
            .action("Paste") {
                self.picked(item)
                try await Stackbar.paste(.text(shown), restoringClipboard: true)
            }
            .action("Copy", shortcut: "cmd+shift+c") {
                self.picked(item)
                Stackbar.copy(shown)
            }
    }

    // MARK: Panel

    var panel: ViewContent {
        PanelHeader("Emoji", subtitle: notice ?? "Click to copy, or Search Emoji in the palette", symbol: "face.smiling", theme: theme)
        let frequent = self.frequent
        let shown = frequent.isEmpty ? Array(Self.all.prefix(32)) : frequent
        Card(frequent.isEmpty ? "Smileys" : "Frequently used", spacing: Space.xs, padding: Space.s) {
            Grid(columns: Self.columns, spacing: Space.xs) {
                ForEach(shown) { item in
                    Button(key: "copy-" + item.emoji, action: {
                        let emoji = Self.toned(item.emoji, self.skinTone)
                        self.picked(item)
                        Stackbar.copy(emoji)
                        self.notice = "Copied \(emoji) \(item.name)"
                    }) {
                        Text(Self.toned(item.emoji, self.skinTone)).font(size: 22)
                    }
                }
            }
        }
    }

    // MARK: Settings

    var settings: ViewContent {
        Section("Skin tone") {
            Picker("Skin tone", options: Self.toneNames, selection: skinTone) { self.skinTone = $0 }
            Text("Used for hands and people that come in skin tones.").role(.secondary)
        }
    }

    static let table: String = Stackbar.resourceText("emoji.txt") ?? ""
}
