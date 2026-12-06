import Foundation

/// Writes Relay's transcription notes into Emerson's notes folder as plain
/// markdown files. There is no Emerson API: a note is a file `Folder/Title.md`
/// with a small header, and iCloud carries it to Emerson's devices.
///
/// Format reference: `Integration/README.md` in the Emerson repo
/// (~/Projects/emerson), "What a note is". The header comes from
/// `Library.blank` and the file name from `Library.fileName` and
/// `Library.free`, all in `Sources/Library.swift` there. This is a small writer
/// of Relay's own, so Relay doesn't build against Emerson's source. If Emerson's
/// note format changes, change it here to match and run the fixture test in
/// `Tools/EmersonWriterCheck`. Emerson's files are never edited.
///
/// Everything takes the notes `root` as a parameter and touches nothing
/// outside it, so it can be exercised against a throwaway folder.
enum EmersonNoteWriter {
    struct Written: Equatable {
        /// The note's `id:` header value, which stays with the note even if
        /// it is moved or renamed in Emerson.
        var id: String
        /// Where the note was written, relative to the notes root.
        var relativePath: String
    }

    enum WriterError: LocalizedError, Equatable {
        case badFolder(String)
        case locked
        case unreadable
        case noHeader

        var errorDescription: String? {
            switch self {
            case .badFolder(let name):
                return "\"\(name)\" can't be used as the Emerson folder. Pick another in Settings."
            case .locked:
                return "That note is locked in Emerson, so Relay can't change it. Unlock it there, or send to a new note."
            case .unreadable:
                return "Relay couldn't read the existing Emerson note."
            case .noHeader:
                return "The existing Emerson note has no header, so Relay left it alone."
            }
        }
    }

    /// Folders Emerson keeps for itself; Relay never writes into them.
    private static let reserved: Set<String> = ["recently deleted", "_files", "templates"]

    // MARK: Names

    /// A title made safe to name a file with: `/` and `:` become `-`, leading
    /// dots go (they'd hide the file), at most 100 characters.
    static func fileName(_ title: String) -> String {
        var name = title.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        while name.hasPrefix(".") { name.removeFirst() }
        return name.isEmpty ? "Untitled" : String(name.prefix(100))
    }

    /// `name`, numbered (`Title 2`, `Title 3`) if a note or folder in `dir`
    /// already goes by it.
    static func freeName(_ name: String, in dir: URL) -> String {
        let files = FileManager.default
        var result = name, number = 1
        while files.fileExists(atPath: dir.appendingPathComponent(result + ".md").path)
                || files.fileExists(atPath: dir.appendingPathComponent(result).path) {
            number += 1
            result = "\(name) \(number)"
        }
        return result
    }

    /// The folder setting ("Voicenotes", "Podcast/Episodes") as clean path
    /// components. Empty and dot components are dropped; hidden folders and
    /// Emerson's own (Recently Deleted, _files, Templates) are refused.
    static func folderComponents(_ setting: String) throws -> [String] {
        let parts = setting.split(separator: "/").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && $0 != "." }
        for part in parts {
            if part == ".." || part.hasPrefix(".") || reserved.contains(part.lowercased()) {
                throw WriterError.badFolder(part)
            }
        }
        return parts.map(fileName)
    }

    // MARK: Note text

    private static func quoted(_ title: String) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        return (try? encoder.encode(title)).map { String(decoding: $0, as: UTF8.self) } ?? "\"\""
    }

    /// The header every new note starts with, then the body.
    static func noteText(id: String, created: Date, title: String, body: String) -> String {
        let stamp = ISO8601DateFormatter().string(from: created)
        return ["---", "id: \(id)", "created: \(stamp)", "title: \(quoted(title))", "---", "", body]
            .joined(separator: "\n")
            .trimmingCharacters(in: .newlines) + "\n"
    }

    /// The body Relay writes: a date and length line, the summary if there is
    /// one, action items if any, the transcript, then flagged moments.
    static func body(recordedAt: Date, duration: TimeInterval, summary: String?, transcript: String, flags: [TimeInterval],
                     actionItems: [String] = []) -> String {
        var parts = ["Recorded \(recordedAt.formatted(date: .abbreviated, time: .shortened)) · \(clock(duration))"]
        if let summary, !summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            parts.append(paragraphs(summary))
        }
        if let section = actionItemsSection(actionItems) { parts.append(section) }
        parts.append("## Transcript\n\n" + paragraphs(transcript))
        if !flags.isEmpty {
            let rows = flags.sorted().map { "- \(clock($0))" }.joined(separator: "\n")
            parts.append("## Flagged moments\n\n" + rows)
        }
        return parts.joined(separator: "\n\n")
    }

    static let actionItemsHeading = "## Action items"
    /// Emerson moves a task you check off into this section at the end of a note.
    static let completedHeading = "#### Completed"

    /// One action item as plain task text: a single line, no list marker,
    /// no comment markers (Emerson keeps due dates in `<!-- -->`), not endless.
    static func cleanItem(_ raw: String) -> String? {
        var text = raw.replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "<!--", with: "").replacingOccurrences(of: "-->", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        for marker in ["- [ ] ", "- [x] ", "- ", "* ", "• "] where text.hasPrefix(marker) {
            text = String(text.dropFirst(marker.count)).trimmingCharacters(in: .whitespaces)
            break
        }
        return text.isEmpty ? nil : String(text.prefix(200))
    }

    /// `## Action items` with each item as a real open task, or nil if there
    /// is nothing to list. Repeats are dropped.
    static func actionItemsSection(_ items: [String]) -> String? {
        var seen = Set<String>(), rows: [String] = []
        for item in items {
            guard let clean = cleanItem(item), seen.insert(clean.lowercased()).inserted else { continue }
            rows.append("- [ ] " + clean)
        }
        return rows.isEmpty ? nil : actionItemsHeading + "\n\n" + rows.joined(separator: "\n")
    }

    /// A re-send writes a fresh body but never disturbs tasks: an existing
    /// `## Action items` section (with whatever was checked off, added or
    /// reworded in Emerson) and the `#### Completed` section Emerson keeps at
    /// the end are carried over as they were, and the fresh action items are
    /// dropped in their favor.
    static func merging(fresh: String, existingBody: String) -> String {
        func end(of start: Int, in lines: [String]) -> Int {
            var i = start + 1
            while i < lines.count, !lines[i].hasPrefix("## "), lines[i] != completedHeading { i += 1 }
            return i
        }
        func trimmed(_ part: ArraySlice<String>) -> [String] {
            var rows = Array(part)
            while rows.last?.trimmingCharacters(in: .whitespaces).isEmpty == true { rows.removeLast() }
            return rows
        }
        let old = existingBody.components(separatedBy: "\n")
        let oldSection = old.firstIndex(of: actionItemsHeading).map { trimmed(old[$0..<end(of: $0, in: old)]) }
        let oldCompleted = old.firstIndex(of: completedHeading).map { trimmed(old[$0...]) }
        guard oldSection != nil || oldCompleted != nil else { return fresh }

        var out = fresh.components(separatedBy: "\n")
        if let oldSection {
            if let at = out.firstIndex(of: actionItemsHeading) {
                out.replaceSubrange(at..<end(of: at, in: out), with: oldSection + [""])
            } else if let at = out.firstIndex(of: "## Transcript") {
                out.insert(contentsOf: oldSection + [""], at: at)
            } else {
                out += [""] + oldSection
            }
        }
        if let oldCompleted, !out.contains(completedHeading) { out += [""] + oldCompleted }
        return out.joined(separator: "\n")
    }

    static func clock(_ t: TimeInterval) -> String {
        String(format: "%d:%02d", Int(t) / 60, Int(t) % 60)
    }

    /// Short paragraphs with one blank line between: text that already has
    /// line breaks keeps them; one long run is split every few sentences.
    static func paragraphs(_ text: String, sentencesPerParagraph: Int = 4) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.contains("\n") {
            return trimmed.components(separatedBy: "\n")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
                .joined(separator: "\n\n")
        }
        var sentences: [String] = []
        (trimmed as NSString).enumerateSubstrings(in: NSRange(location: 0, length: (trimmed as NSString).length),
                                                  options: .bySentences) { sentence, _, _, _ in
            if let sentence = sentence?.trimmingCharacters(in: .whitespacesAndNewlines), !sentence.isEmpty {
                sentences.append(sentence)
            }
        }
        guard sentences.count > sentencesPerParagraph else { return trimmed }
        return stride(from: 0, to: sentences.count, by: sentencesPerParagraph)
            .map { sentences[$0..<min($0 + sentencesPerParagraph, sentences.count)].joined(separator: " ") }
            .joined(separator: "\n\n")
    }

    // MARK: Writing

    /// Creates a new note under `root/<folder setting>` and returns its id
    /// and path. Never overwrites: a taken name gets a number.
    static func create(title: String, body: String, folder: String, root: URL, created: Date = Date()) throws -> Written {
        var dir = root
        for part in try folderComponents(folder) { dir.appendPathComponent(part, isDirectory: true) }
        try makeDirectory(dir)
        let name = freeName(fileName(title), in: dir)
        let url = dir.appendingPathComponent(name + ".md")
        let id = UUID().uuidString
        try write(noteText(id: id, created: created, title: title, body: body), to: url)
        return Written(id: id, relativePath: relativePath(of: url, from: root))
    }

    /// Replaces the words under an existing note's header. The header lines
    /// stay exactly as they were, and so do its tasks (see `merging`). A locked
    /// note is left alone.
    static func replaceBody(at url: URL, with body: String) throws {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { throw WriterError.unreadable }
        guard let head = header(of: text) else { throw WriterError.noHeader }
        if head.fields.contains(where: { $0.hasPrefix("locked: ") }) { throw WriterError.locked }
        let lines = text.components(separatedBy: "\n")
        let kept = lines[0...head.end].joined(separator: "\n")
        let existingBody = lines[(head.end + 1)...].joined(separator: "\n")
        let merged = merging(fresh: body.trimmingCharacters(in: .newlines), existingBody: existingBody)
        try write(kept + "\n\n" + merged.trimmingCharacters(in: .newlines) + "\n", to: url)
    }

    // MARK: Finding a note again

    /// The file whose header says `id`: the remembered path first, then a
    /// walk of the notes, skipping Emerson's own folders and hidden names.
    static func locate(id: String, hint: String?, root: URL) -> URL? {
        if let hint, !hint.isEmpty {
            let url = root.appendingPathComponent(hint)
            if noteID(at: url)?.caseInsensitiveCompare(id) == .orderedSame { return url }
        }
        let keys: [URLResourceKey] = [.isDirectoryKey]
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys,
                                                          options: [.skipsHiddenFiles]) else { return nil }
        for case let url as URL in walker {
            let isFolder = (try? url.resourceValues(forKeys: Set(keys)).isDirectory) ?? false
            if isFolder {
                if reserved.contains(url.lastPathComponent.lowercased()) { walker.skipDescendants() }
                continue
            }
            guard url.pathExtension == "md" else { continue }
            if noteID(at: url)?.caseInsensitiveCompare(id) == .orderedSame { return url }
        }
        return nil
    }

    static func relativePath(of url: URL, from root: URL) -> String {
        let base = root.standardizedFileURL.path
        let path = url.standardizedFileURL.path
        return path.hasPrefix(base + "/") ? String(path.dropFirst(base.count + 1)) : url.lastPathComponent
    }

    /// Whether the note's header marks it locked in Emerson.
    static func isLocked(at url: URL) -> Bool {
        guard let text = try? String(contentsOf: url, encoding: .utf8), let head = header(of: text) else { return false }
        return head.fields.contains { $0.hasPrefix("locked: ") }
    }

    // MARK: Files

    private static func header(of text: String) -> (fields: [String], end: Int)? {
        let lines = text.components(separatedBy: "\n")
        guard lines.first == "---", let end = lines.dropFirst().firstIndex(of: "---") else { return nil }
        return (Array(lines[1..<end]), end)
    }

    /// Only the start of the file is read: enough for the header.
    private static func noteID(at url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 2048),
              let text = String(data: data, encoding: .utf8), let head = header(of: text) else { return nil }
        return head.fields.first { $0.hasPrefix("id: ") }.map { String($0.dropFirst(4)) }
    }

    /// Through a file coordinator and atomically, so iCloud and Emerson only
    /// ever see a whole note, never half of one.
    private static func write(_ text: String, to url: URL) throws {
        var failure: Error?
        var blocked: NSError?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &blocked) { target in
            do { try text.write(to: target, atomically: true, encoding: .utf8) } catch { failure = error }
        }
        if let failure { throw failure }
        if let blocked { throw blocked }
    }

    private static func makeDirectory(_ url: URL) throws {
        var failure: Error?
        var blocked: NSError?
        NSFileCoordinator().coordinate(writingItemAt: url, options: [], error: &blocked) { target in
            do { try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true) } catch { failure = error }
        }
        if let failure { throw failure }
        if let blocked { throw blocked }
    }
}
