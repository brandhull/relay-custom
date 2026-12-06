# Changelog

Relay uses `MAJOR.MINOR.PATCH` versioning, shared by the iOS and Mac apps:

- **PATCH** for bug fixes and small polish.
- **MINOR** for new features or visible improvements that don't break anything.
- **MAJOR** for rare, large shifts (a redesign, dropping older OS versions).

The version lives in `project.yml` (`MARKETING_VERSION`), along with the build
number (`CURRENT_PROJECT_VERSION`), which goes up on every build shipped to a
device and never resets. Each release is tagged `vMAJOR.MINOR.PATCH`.

## 1.4.0 (build 7) — 2026-12-06

### Added
- "Add action items" setting (Settings > Emerson), off by default and only
  shown where Apple Intelligence is available. When on, Transcribe lists the
  tasks it hears as real `- [ ]` lines under an "Action items" heading in the
  Emerson note, before the transcript. Each one becomes an open task in
  Emerson's Tasks and Daily screens, which is why it is opt-in. Nothing is
  added when no tasks are found.

### Changed
- Sending a recording to Emerson again no longer disturbs tasks: an existing
  Action items section (including edits and checked-off tasks) and Emerson's
  "Completed" section are kept as they are; only the summary and transcript are
  replaced.

## 1.3.1 (build 6) — 2026-12-06

### Changed
- Emerson settings are one row, "Save notes in", showing the folder and its
  parent (for example "Emerson / Voicenotes"). The separate Subfolder field,
  "Notes go to" line and Remove Folder button are gone; notes are saved
  directly in the folder you pick.

## 1.3.0 (build 5) — 2026-12-05

### Added
- Emerson as a notes destination. Settings > Notes Destination switches
  "Transcribe" between Craft (the default) and Emerson. With Emerson, each
  transcribed recording becomes a markdown note in the folder you pick under
  Settings > Emerson > Save notes in: the date and length, the summary (for long
  recordings), the transcript, and flagged moments.
- Sending a recording again asks before replacing the note's text, never makes
  a duplicate, and finds the note again even if you moved or renamed it in
  Emerson. If the note was deleted, it asks before making a new one. Locked
  notes are left alone.
- "Emerson" badge in the Library for recordings sent to Emerson.
- Tools/EmersonWriterCheck: a fixture test for the note writer, run against a
  throwaway folder.

## 1.2.1 (build 4) — 2026-12-05

### Fixed
- The Record screen timer now returns to 00:00 after a recording ends. Before,
  it could show the last recording's length (a timer tick queued at stop time
  put the old value back).

## 1.2.0 (build 3) — 2026-10-23

### Added
- "Suggest title" button (sparkles) next to the title on the Edit screen. It
  transcribes the recording on-device and writes a short sentence-case title
  with Apple Intelligence. Only appears where Apple Intelligence is available;
  never runs automatically.

## 1.1.0 (build 2) — 2026-10-08

### Added
- Default Show picker in Settings.
- Tap the waveform on the Edit screen to move the playhead; play resumes from there.
- Green Done button on the Edit screen: stops playback and returns to Record.
- Tapping the Library tab while already in Library returns to the Library list.
- Version and build number shown under Settings → About.

### Changed
- "Continue to Episode Details" is now "Episode Details", at half width.
- Baserow token and Craft API URL fields are masked, like the Transistor API key.

### Fixed
- Uploads failing with "No show selected": Episode Details showed the first
  show but never saved it on the episode.
- iOS: resuming a paused recording while the mic is still in use (e.g. mid-call)
  now stays paused with a message instead of showing "Recording" while capturing nothing.

## 1.0.0

Initial release: iOS/iPadOS recorder with Transistor, Baserow and Craft
publishing, plus the Mac app (Record, Library, Edit, Settings).
