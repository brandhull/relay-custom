import Foundation

// Fixture test for EmersonNoteWriter. Run Tools/EmersonWriterCheck/run.sh against
// a throwaway copy of the notes:
//   python3 ~/Projects/emerson/fake_notes.py <folder with "test" in its name>
precondition(CommandLine.arguments.count > 1, "usage: EmersonWriterCheck <throwaway notes folder>")
let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
precondition(root.lastPathComponent.contains("test") && !root.path.contains("Mobile Documents"),
             "only runs in a throwaway folder whose name contains \"test\" (never the real notes)")
var failures = 0
func check(_ ok: Bool, _ what: String) { print((ok ? "PASS " : "FAIL ") + what); if !ok { failures += 1 } }
func text(_ u: URL) -> String { (try? String(contentsOf: u, encoding: .utf8)) ?? "" }
let fm = FileManager.default
func url(_ w: EmersonNoteWriter.Written) -> URL { root.appendingPathComponent(w.relativePath) }

let body = EmersonNoteWriter.body(recordedAt: Date(timeIntervalSince1970: 1_796_000_000), duration: 754, summary: "A short summary.",
    transcript: "One two three. Four five six. Seven eight nine. Ten eleven twelve. Thirteen fourteen fifteen. Sixteen seventeen.", flags: [90, 12])

// 1 plain note
let a = try EmersonNoteWriter.create(title: "Plain title", body: body, folder: "Voicenotes", root: root)
check(a.relativePath == "Voicenotes/Plain title.md", "plain path \(a.relativePath)")
let at = text(url(a)); let lines = at.components(separatedBy: "\n")
check(lines[0] == "---" && lines[1].hasPrefix("id: ") && lines[2].hasPrefix("created: ") && lines[3] == "title: \"Plain title\"" && lines[4] == "---" && lines[5] == "", "header layout")
let idRe = try! NSRegularExpression(pattern: "^id: [0-9A-F]{8}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{12}$")
check(idRe.firstMatch(in: lines[1], range: NSRange(location: 0, length: lines[1].utf16.count)) != nil, "id is an uppercase UUID: \(lines[1])")
let dateRe = try! NSRegularExpression(pattern: "^created: \\d{4}-\\d{2}-\\d{2}T\\d{2}:\\d{2}:\\d{2}Z$")
check(dateRe.firstMatch(in: lines[2], range: NSRange(location: 0, length: lines[2].utf16.count)) != nil, "created is ISO8601 Z: \(lines[2])")
check(at.contains("## Transcript\n\nOne two three.") && at.contains("## Flagged moments\n\n- 0:12\n- 1:30"), "body sections and flags sorted")
check(at.hasSuffix("\n") && !at.hasSuffix("\n\n"), "ends with one newline")
print("---- sample note ----\n\(at)---------------------")

// 2 title with / and :
let b = try EmersonNoteWriter.create(title: "Ep 4: Fast/Slow", body: "x", folder: "Voicenotes", root: root)
check(b.relativePath == "Voicenotes/Ep 4- Fast-Slow.md", "slash/colon replaced: \(b.relativePath)")
check(text(url(b)).contains("title: \"Ep 4: Fast/Slow\""), "header keeps the real title (no escaped slash)")
// 3 long title
let longTitle = String(repeating: "abcdefghij", count: 12)
let c = try EmersonNoteWriter.create(title: longTitle, body: "x", folder: "Voicenotes", root: root)
check((c.relativePath as NSString).lastPathComponent == String(longTitle.prefix(100)) + ".md", "name capped at 100")
// 4 collision
let d1 = try EmersonNoteWriter.create(title: "Same", body: "x", folder: "Voicenotes", root: root)
let d2 = try EmersonNoteWriter.create(title: "Same", body: "y", folder: "Voicenotes", root: root)
let d3 = try EmersonNoteWriter.create(title: "Same", body: "z", folder: "Voicenotes", root: root)
check([d1.relativePath, d2.relativePath, d3.relativePath] == ["Voicenotes/Same.md", "Voicenotes/Same 2.md", "Voicenotes/Same 3.md"], "numbered names")
check(Set([a.id, b.id, c.id, d1.id, d2.id, d3.id]).count == 6, "ids unique")
check(text(url(d1)).hasSuffix("x\n"), "collision did not overwrite the first")
// 5 nested folder created
let e = try EmersonNoteWriter.create(title: "Nested", body: "x", folder: "Podcast/Episodes", root: root)
check(e.relativePath == "Podcast/Episodes/Nested.md" && fm.fileExists(atPath: url(e).path), "nested folder created")
// 6 bad folders
for bad in ["..", "a/../b", ".hidden", "Templates", "Recently Deleted", "_files", "Work/templates"] {
    do { _ = try EmersonNoteWriter.create(title: "No", body: "x", folder: bad, root: root); check(false, "refused \(bad)") }
    catch { check(true, "refused folder \(bad)") }
}
check(!fm.fileExists(atPath: root.appendingPathComponent("Templates/No.md").path), "nothing written into Templates")
// 7 replace body keeps header byte for byte
let before = text(url(a)); let headerBefore = before.components(separatedBy: "\n")[0...4].joined(separator: "\n")
try EmersonNoteWriter.replaceBody(at: url(a), with: "New body\n\nSecond paragraph")
let after = text(url(a)); let headerAfter = after.components(separatedBy: "\n")[0...4].joined(separator: "\n")
check(headerBefore == headerAfter, "header identical after replace")
check(after.hasSuffix("---\n\nNew body\n\nSecond paragraph\n"), "body replaced under header")
// 8 locate after move + rename (stale hint)
let movedDir = root.appendingPathComponent("Work", isDirectory: true)
let moved = movedDir.appendingPathComponent("Renamed by hand.md")
try fm.moveItem(at: url(a), to: moved)
let found = EmersonNoteWriter.locate(id: a.id, hint: a.relativePath, root: root)
check(found?.standardizedFileURL == moved.standardizedFileURL, "found by id after move+rename")
check(EmersonNoteWriter.locate(id: a.id.lowercased(), hint: nil, root: root) != nil, "id match ignores case")
// locate skips Recently Deleted
let bin = root.appendingPathComponent("Recently Deleted/xyz", isDirectory: true); try fm.createDirectory(at: bin, withIntermediateDirectories: true)
let ghostID = "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA"
try "---\nid: \(ghostID)\ncreated: 2026-01-01T00:00:00Z\ntitle: \"ghost\"\n---\n\nx\n".write(to: bin.appendingPathComponent("ghost.md"), atomically: true, encoding: .utf8)
check(EmersonNoteWriter.locate(id: ghostID, hint: nil, root: root) == nil, "notes in Recently Deleted are not found")
// 9 deleted -> nil
try fm.removeItem(at: moved)
check(EmersonNoteWriter.locate(id: a.id, hint: a.relativePath, root: root) == nil, "deleted note not found")
// 10 locked
let lockedURL = url(d1); var lt = text(lockedURL).components(separatedBy: "\n"); lt.insert("locked: v1.AAAA", at: 4); try lt.joined(separator: "\n").write(to: lockedURL, atomically: true, encoding: .utf8)
check(EmersonNoteWriter.isLocked(at: lockedURL), "locked detected")
do { try EmersonNoteWriter.replaceBody(at: lockedURL, with: "nope"); check(false, "locked refused") } catch { check((error as? EmersonNoteWriter.WriterError) == .locked, "locked note refused") }
check(text(lockedURL).hasSuffix("x\n"), "locked note untouched")
// no header
let plain = root.appendingPathComponent("Voicenotes/NoHeader.md"); try "just words\n".write(to: plain, atomically: true, encoding: .utf8)
do { try EmersonNoteWriter.replaceBody(at: plain, with: "nope"); check(false, "no-header refused") } catch { check((error as? EmersonNoteWriter.WriterError) == .noHeader, "no-header note refused") }
// 12 stray temp files
let stray = (fm.enumerator(atPath: root.path)?.allObjects as? [String] ?? []).filter { $0.contains(".sb-") || $0.hasSuffix(".tmp") }
check(stray.isEmpty, "no stray temp files \(stray)")
// paragraphs
check(EmersonNoteWriter.paragraphs("One. Two.") == "One. Two.", "short text stays one paragraph")
check(EmersonNoteWriter.paragraphs("a\nb\n\nc") == "a\n\nb\n\nc", "line breaks become paragraphs")
// 13 action items
let noItems = EmersonNoteWriter.body(recordedAt: Date(timeIntervalSince1970: 1_796_000_000), duration: 5, summary: nil, transcript: "Words here.", flags: [])
check(!noItems.contains("Action items"), "no action items section when there are none")
let withItems = EmersonNoteWriter.body(recordedAt: Date(timeIntervalSince1970: 1_796_000_000), duration: 5, summary: "Sum.", transcript: "Words here.", flags: [],
    actionItems: ["Call Lori", "- [ ] Order the sweatshirt", "call lori", "  ", "Pay <!-- due: 2026-12-02 --> the bill"])
check(withItems.contains("## Action items\n\n- [ ] Call Lori\n- [ ] Order the sweatshirt\n- [ ] Pay  due: 2026-12-02  the bill\n\n## Transcript"), "real tasks under the heading, before the transcript, repeats and markers cleaned")
check(withItems.range(of: "Sum.")!.lowerBound < withItems.range(of: "## Action items")!.lowerBound, "summary comes before action items")
check(EmersonNoteWriter.cleanItem(String(repeating: "x", count: 500))!.count == 200, "long item capped")
// 14 re-send keeps tasks
let t1 = try EmersonNoteWriter.create(title: "Tasks note", body: withItems, folder: "Voicenotes", root: root)
var tt = text(url(t1))
tt = tt.replacingOccurrences(of: "- [ ] Call Lori\n", with: "- [ ] Call Lori Friday\n").replacingOccurrences(of: "- [ ] Order the sweatshirt\n", with: "")
tt += "\n#### Completed\n\n- [x] Order the sweatshirt <!-- from: Action items -->\n"
try tt.write(to: url(t1), atomically: true, encoding: .utf8)
let fresh = EmersonNoteWriter.body(recordedAt: Date(timeIntervalSince1970: 1_796_000_000), duration: 5, summary: nil, transcript: "New words.", flags: [],
    actionItems: ["A different task"])
try EmersonNoteWriter.replaceBody(at: url(t1), with: fresh)
let afterResend = text(url(t1))
check(afterResend.contains("New words.") && !afterResend.contains("Words here."), "re-send replaced the transcript")
check(afterResend.contains("- [ ] Call Lori Friday") && !afterResend.contains("A different task"), "re-send kept the edited task, dropped the fresh one")
check(afterResend.contains("#### Completed\n\n- [x] Order the sweatshirt <!-- from: Action items -->"), "re-send kept the Completed section")
check(!afterResend.contains("- [ ] Order the sweatshirt"), "a task checked off stays checked off")
check(afterResend.components(separatedBy: "## Action items").count == 2 && afterResend.components(separatedBy: "#### Completed").count == 2, "no repeated sections")
// 15 re-send into a note with no tasks adds them when the setting is on; leaves none when off
let n1 = try EmersonNoteWriter.create(title: "Plain note", body: noItems, folder: "Voicenotes", root: root)
try EmersonNoteWriter.replaceBody(at: url(n1), with: EmersonNoteWriter.body(recordedAt: Date(), duration: 5, summary: nil, transcript: "Words here.", flags: [], actionItems: ["Do it"]))
check(text(url(n1)).contains("## Action items\n\n- [ ] Do it"), "re-send adds action items to a note that had none")
let n2 = try EmersonNoteWriter.create(title: "Plain note off", body: noItems, folder: "Voicenotes", root: root)
try EmersonNoteWriter.replaceBody(at: url(n2), with: noItems)
check(!text(url(n2)).contains("Action items") && text(url(n2)).hasSuffix("Words here.\n"), "re-send with the setting off adds nothing")
print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
