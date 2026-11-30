import Foundation

/// Everything around the family's app and website summaries (`AppSummary`) except Apple Intelligence itself: which
/// apps and websites still need one, what to give the model (the App Store's listing or the site's home page), the
/// prompt, tidying its answer, and which parent's phone writes them.
public enum AppSummaries {
    /// An app or website to summarize, from Apple's data.
    public struct Target: Sendable, Hashable {
        public var kind: ItemKind
        public var identifier: String

        public init(kind: ItemKind, identifier: String) {
            self.kind = kind
            self.identifier = identifier
        }

        public var id: UUID { AppSummary.id(kind: kind, identifier: identifier) }

        /// The target an item's summary is kept under: a scanned item goes by its match.
        public init?(_ item: TrackedItem, items: [UUID: TrackedItem]) {
            guard let target = AppIcons.target(for: item, items: items) else { return nil }
            self.init(kind: target.kind, identifier: target.identifier)
        }
    }

    /// What the model reads: the store's or the page's name, a few facts, and its text.
    public struct Source: Sendable, Hashable {
        public var origin: AppSummary.Origin
        public var name: String?
        /// "Category: Games", "Developer: Example Inc."
        public var facts: [String]
        public var text: String

        public init(origin: AppSummary.Origin, name: String?, facts: [String] = [], text: String) {
            self.origin = origin
            self.name = name
            self.facts = facts
            self.text = text
        }

        /// Nothing to summarize from.
        public var isEmpty: Bool { (name ?? "").isEmpty && text.isEmpty }
    }

    // MARK: - What needs one

    /// The apps and websites in `items` without a summary record yet, each once, the most recently first seen first.
    /// Scanned items are left out: their matches are items of their own.
    public static func needed(_ items: some Sequence<TrackedItem>, have: (UUID) -> Bool) -> [Target] {
        var newest: [Target: Date] = [:]
        for item in items where !item.isScanned && (item.kind == .app || item.kind == .domain) {
            let target = Target(kind: item.kind, identifier: item.identifier)
            guard !have(target.id) else { continue }
            newest[target] = max(newest[target] ?? .distantPast, item.firstSeen)
        }
        return newest.sorted { ($0.value, $0.key.identifier) > ($1.value, $1.key.identifier) }.map(\.key)
    }

    // MARK: - Who writes them

    /// A parent's phone that said it can write summaries counts for this long after it last saved its status.
    public static let writerHeardWithin: TimeInterval = 24 * 3600

    /// Whether this phone, which can write summaries, is the one that writes the family's backlog: among the parent
    /// phones that can and were heard from in the last day, the one with the smallest id. So one phone does the work
    /// and the others only show it (any parent's phone still writes the one whose details it opens, if none exists).
    public static func isWriter(thisPhone: UUID, phones: some Sequence<ParentPhone>, now: Date) -> Bool {
        !phones.contains {
            $0.id != thisPhone && $0.writesSummaries && now.timeIntervalSince($0.at) < writerHeardWithin
                && $0.id.uuidString < thisPhone.uuidString
        }
    }

    // MARK: - Sources

    /// The App Store lookup's answer (`itunes.apple.com/lookup?bundleId=`) as a source; nil when the store doesn't
    /// have the app.
    public static func appStore(lookup data: Data) -> Source? {
        struct Lookup: Decodable {
            struct App: Decodable {
                var trackName: String?
                var description: String?
                var primaryGenreName: String?
                var sellerName: String?
                var artistName: String?
            }
            var results: [App]
        }
        guard let app = (try? JSONDecoder().decode(Lookup.self, from: data))?.results.first else { return nil }
        var facts: [String] = []
        if let genre = app.primaryGenreName, !genre.isEmpty { facts.append("App Store category: \(genre)") }
        if let developer = app.sellerName ?? app.artistName, !developer.isEmpty { facts.append("Developer: \(developer)") }
        let source = Source(origin: .appStore, name: app.trackName, facts: facts, text: collapsed(app.description ?? ""))
        return source.isEmpty ? nil : source
    }

    /// Titles of pages that stand in front of a site (bot checks, errors), which say nothing about it.
    static let blockedTitles = ["just a moment", "attention required", "access denied", "forbidden", "not found",
                                "403", "404", "error", "please wait", "verifying", "security check"]

    /// A home page as a source: its title (or `og:site_name`), its description, and the words a visitor sees.
    /// Empty when the page is a bot check or an error page.
    public static func website(html: String) -> Source {
        let page = Page(html)
        let title = page.siteName ?? page.title
        let description = page.description
        if let title, blockedTitles.contains(where: { title.lowercased().hasPrefix($0) }), description == nil {
            return Source(origin: .website, name: nil, text: "")
        }
        var facts: [String] = []
        if let description { facts.append("The site describes itself as: \(description)") }
        if let siteName = page.siteName, let pageTitle = page.title, pageTitle != siteName {
            facts.append("Home page title: \(pageTitle)")
        }
        return Source(origin: .website, name: title, facts: facts, text: page.text)
    }

    // MARK: - The prompt

    /// The model's instructions.
    public static let instructions = """
        You tell a parent what an app or website is, in one or two short sentences: what it's for and what someone \
        does with it, and who makes it when that's clear. Write plainly, without marketing words, opinions or advice, \
        and don't mention the parent or kids. If it looks like an advertising, tracking or content delivery service \
        rather than something a person uses, say so. If the text is only an error, a sign-in form or a bot check and \
        you can't tell what it is, answer exactly NONE.
        """

    /// What to ask about an app or website, its text cut to `limit` characters.
    public static func prompt(for target: Target, source: Source, limit: Int = 3_000) -> String {
        var lines = [target.kind == .domain ? "Website: \(target.identifier)" : "App (bundle ID \(target.identifier))"]
        if let name = source.name, !name.isEmpty { lines.append("Name: \(name)") }
        lines += source.facts.map { cut($0, to: 600) }
        if !source.text.isEmpty {
            lines.append((source.origin == .appStore ? "App Store description: " : "Text on its home page: ")
                         + cut(source.text, to: limit))
        }
        lines.append("Write the summary.")
        return lines.joined(separator: "\n")
    }

    /// The model's answer, tidied: one paragraph, no quotes or label, at most about 400 characters. Nil for NONE or
    /// nothing.
    public static func cleaned(_ answer: String) -> String? {
        var text = collapsed(answer)
        for label in ["Summary:", "summary:", "**Summary:**"] where text.hasPrefix(label) {
            text = String(text.dropFirst(label.count)).trimmingCharacters(in: .whitespaces)
        }
        text = text.trimmingCharacters(in: CharacterSet(charactersIn: "\"“”'* ").union(.whitespaces))
        let bare = text.trimmingCharacters(in: .punctuationCharacters).uppercased()
        guard !text.isEmpty, bare != "NONE", !bare.hasPrefix("NONE ") else { return nil }
        if text.count > 400 {
            let head = text.prefix(400)
            if let end = head.lastIndex(where: { ".!?".contains($0) }), head.distance(from: head.startIndex, to: end) > 80 {
                text = String(head[...end])
            } else {
                text = String(head).trimmingCharacters(in: .whitespaces) + "…"
            }
        }
        // A sentence the model left open ends with a full stop.
        if let last = text.last, !".!?…)".contains(last) { text += "." }
        return text
    }

    // MARK: - Text

    static func collapsed(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    static func cut(_ text: String, to limit: Int) -> String {
        guard text.count > limit else { return text }
        let head = text.prefix(limit)
        return String(head[..<(head.lastIndex(of: " ") ?? head.endIndex)]) + "…"
    }

    /// What a summary needs from a page's HTML, read with one pass over its bytes (a home page can be half a megabyte;
    /// regexes over all of it take seconds).
    struct Page {
        var title: String?
        var siteName: String?
        var description: String?
        /// Words outside scripts, styles and the like, collapsed, at most `textLimit` characters.
        var text = ""

        static let textLimit = 6_000
        /// Elements whose content isn't shown as text.
        private static let hidden: Set<String> = ["script", "style", "noscript", "svg", "template", "title", "iframe",
                                                  "object", "canvas", "select"]

        init(_ html: String) {
            let bytes = Array(html.utf8.prefix(600_000))
            var out: [UInt8] = []
            var metaDescription: String?
            var ogDescription: String?
            var ogTitle: String?
            var i = 0
            let n = bytes.count
            while i < n {
                guard bytes[i] == UInt8(ascii: "<") else {
                    if out.count < Self.textLimit * 2 { out.append(bytes[i]) }
                    i += 1
                    continue
                }
                if Self.starts(bytes, at: i, with: "<!--") {
                    i = Self.find(bytes, "-->", from: i + 4).map { $0 + 3 } ?? n
                    continue
                }
                guard let close = Self.find(bytes, ">", from: i + 1) else { break }
                let tag = String(decoding: bytes[(i + 1)..<close], as: UTF8.self)
                let name = Self.tagName(tag)
                i = close + 1
                if out.count < Self.textLimit * 2 { out.append(UInt8(ascii: " ")) }
                if name == "meta" {
                    let key = (Self.attribute("name", in: tag) ?? Self.attribute("property", in: tag))?.lowercased()
                    let content = Self.attribute("content", in: tag).map { Self.decoded($0) }.map(collapsed)
                    guard let content, !content.isEmpty else { continue }
                    switch key {
                    case "description": metaDescription = metaDescription ?? content
                    case "og:description", "twitter:description": ogDescription = ogDescription ?? content
                    case "og:site_name": siteName = siteName ?? content
                    case "og:title": ogTitle = ogTitle ?? content
                    default: break
                    }
                } else if Self.hidden.contains(name), !tag.hasSuffix("/") {
                    let end = Self.findCaseless(bytes, "</\(name)", from: i) ?? n
                    if name == "title", title == nil {
                        title = collapsed(Self.decoded(String(decoding: bytes[i..<end], as: UTF8.self)))
                    }
                    i = Self.find(bytes, ">", from: end).map { $0 + 1 } ?? n
                }
            }
            if title?.isEmpty == true { title = nil }
            title = title ?? ogTitle
            description = metaDescription ?? ogDescription
            text = AppSummaries.cut(collapsed(Self.decoded(String(decoding: out, as: UTF8.self))), to: Self.textLimit)
        }

        private static func starts(_ bytes: [UInt8], at index: Int, with text: String) -> Bool {
            let pattern = Array(text.utf8)
            guard index + pattern.count <= bytes.count else { return false }
            return bytes[index..<(index + pattern.count)].elementsEqual(pattern)
        }

        private static func find(_ bytes: [UInt8], _ text: String, from start: Int) -> Int? {
            let pattern = Array(text.utf8)
            guard let first = pattern.first, start < bytes.count else { return nil }
            var i = start
            while i + pattern.count <= bytes.count {
                if bytes[i] == first, bytes[i..<(i + pattern.count)].elementsEqual(pattern) { return i }
                i += 1
            }
            return nil
        }

        private static func findCaseless(_ bytes: [UInt8], _ text: String, from start: Int) -> Int? {
            let pattern = Array(text.lowercased().utf8)
            guard start < bytes.count else { return nil }
            func lower(_ byte: UInt8) -> UInt8 { byte >= 65 && byte <= 90 ? byte + 32 : byte }
            var i = start
            while i + pattern.count <= bytes.count {
                if zip(bytes[i..<(i + pattern.count)], pattern).allSatisfy({ lower($0) == $1 }) { return i }
                i += 1
            }
            return nil
        }

        /// "script" for `script type="…"`; "" for a closing tag, a doctype or a processing instruction.
        private static func tagName(_ tag: String) -> String {
            guard let first = tag.first, first.isLetter else { return "" }
            return String(tag.prefix { $0.isLetter || $0.isNumber || $0 == "-" }).lowercased()
        }

        private static func attribute(_ name: String, in tag: String) -> String? {
            let pattern = try! Regex("(?:^|\\s)\(name)\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)'|([^\\s>]+))").ignoresCase()
            guard let match = tag.firstMatch(of: pattern) else { return nil }
            return (1...3).lazy.compactMap { match.output[$0].substring.map(String.init) }.first
        }

        private static let entities: [String: String] = [
            "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ", "mdash": "—", "ndash": "–",
            "rsquo": "’", "lsquo": "‘", "rdquo": "”", "ldquo": "“", "hellip": "…", "copy": "©", "reg": "®",
            "trade": "™", "middot": "·", "bull": "•",
        ]

        /// HTML's character references, named (the common ones) and numeric.
        static func decoded(_ text: String) -> String {
            guard text.contains("&") else { return text }
            var result = ""
            var rest = Substring(text)
            while let amp = rest.firstIndex(of: "&") {
                result += rest[..<amp]
                let after = rest[rest.index(after: amp)...]
                if let semi = after.prefix(10).firstIndex(of: ";") {
                    let name = after[..<semi]
                    var value: String?
                    if name.hasPrefix("#x") || name.hasPrefix("#X") {
                        value = UInt32(name.dropFirst(2), radix: 16).flatMap(Unicode.Scalar.init).map { String(Character($0)) }
                    } else if name.hasPrefix("#") {
                        value = UInt32(name.dropFirst()).flatMap(Unicode.Scalar.init).map { String(Character($0)) }
                    } else {
                        value = entities[String(name)]
                    }
                    if let value {
                        result += value
                        rest = after[after.index(after: semi)...]
                        continue
                    }
                }
                result += "&"
                rest = after
            }
            return result + rest
        }
    }
}
