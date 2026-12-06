import SwiftUI
#if os(macOS)
import AppKit
#endif

struct EditRecordingView: View {
    @EnvironmentObject var store: RecordingStore
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var backupManager: BackupManager
    @EnvironmentObject var emersonFolder: EmersonFolder
    @EnvironmentObject var router: AppRouter
    @Environment(\.dismiss) private var dismiss
    @StateObject private var player = AudioPlayer()
    @State var recording: Recording

    @State private var trimStart: CGFloat = 0
    @State private var trimEnd: CGFloat = 1
    @State private var overwriteOriginal = false
    @State private var isSaving = false
    @State private var showShareSheet = false
    @State private var showDeleteConfirm = false
    @State private var showReplaceConfirm = false
    @State private var notesPrompt: NotesPrompt?

    /// Questions a send to Emerson can ask before it changes anything.
    private enum NotesPrompt { case replace, recreate }
    @State private var errorMessage: String?
    @State private var statusMessage: String?
    @State private var isTranscribing = false
    @State private var transcribeStatus: String?
    @State private var isSuggestingTitle = false
    @FocusState private var titleFocused: Bool

    private var samples: [CGFloat] {
        WaveformView.placeholderSamples(seed: recording.id.hashValue)
    }

    var body: some View {
        ScrollView {
            content
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
        }
        .background(Theme.bg.ignoresSafeArea())
        .safeAreaInset(edge: .bottom) {
            footer
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 20)
                .padding(.top, 14)
                .padding(.bottom, 14)
                .background(Theme.bg)
        }
        .navigationTitle("Edit")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        #endif
        .onAppear {
            if !recording.audioRemovedLocally { player.load(url: recording.fileURL) }
        }
        #if os(iOS)
        .sheet(isPresented: $showShareSheet) {
            ShareSheet(items: [recording.fileURL])
        }
        #endif
        .confirmationDialog(
            "Delete this recording?",
            isPresented: $showDeleteConfirm,
            titleVisibility: .visible
        ) {
            Button("Delete Recording", role: .destructive) { deleteRecording() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This permanently deletes the audio file and removes it from your Library. This can't be undone.")
        }
        .alert(
            notesPrompt == .replace ? "Replace the Emerson note's text?" : "Make a new Emerson note?",
            isPresented: Binding(get: { notesPrompt != nil }, set: { if !$0 { notesPrompt = nil } }),
            presenting: notesPrompt
        ) { prompt in
            Button(prompt == .replace ? "Replace Text" : "Make New Note") {
                Task { await transcribeToNotes(replace: prompt == .replace, recreate: prompt == .recreate) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { prompt in
            Text(prompt == .replace
                 ? "This recording already has a note in Emerson. Replace the words in that note with the new text? The note's title and settings stay as they are; anything you wrote in it will be replaced."
                 : "The Emerson note for this recording can't be found (it may have been deleted). Make a new one?")
        }
        .confirmationDialog(
            "Replace the original recording?",
            isPresented: $showReplaceConfirm,
            titleVisibility: .visible
        ) {
            Button("Replace", role: .destructive) { Task { await saveTrimmed() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This overwrites the original audio with the trimmed version. This can't be undone.")
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    TextField("Title", text: $recording.episode.title)
                        .font(.headline)
                        .foregroundStyle(Theme.fg)
                        .focused($titleFocused)
                        .onChange(of: recording.episode.title) { _, _ in store.update(recording) }
                    if canSuggestTitle {
                        Button {
                            Task { await suggestTitle() }
                        } label: {
                            if isSuggestingTitle {
                                ProgressView().controlSize(.small)
                            } else {
                                Image(systemName: "sparkles")
                                    .foregroundStyle(Theme.accent)
                            }
                        }
                        .buttonStyle(.plain)
                        .disabled(isSuggestingTitle || isSaving || isTranscribing)
                        .help("Suggest a title from the transcript")
                    }
                }
                Text("\(recording.createdAt.formatted(date: .numeric, time: .shortened)) · \(timeString(recording.duration)) · Recorded")
                    .font(.caption)
                    .foregroundStyle(Theme.muted)
            }

            if recording.audioRemovedLocally {
                audioRemovedNotice
            } else {
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 12)
                        .fill(Theme.card)
                    WaveformView(
                        samples: samples,
                        progress: player.duration > 0 ? player.currentTime / player.duration : 0
                    )
                    .padding(.horizontal, 16)
                    TrimSelectorOverlay(trimStart: $trimStart, trimEnd: $trimEnd) { fraction in
                        // Tap-to-seek: playback (running or paused) continues
                        // from the tapped spot.
                        player.seek(to: Double(fraction) * player.duration)
                    }
                    .padding(.horizontal, 16)
                    if recording.duration > 0 {
                        FlagTicksOverlay(flags: recording.flags, duration: recording.duration)
                            .padding(.horizontal, 16)
                            .allowsHitTesting(false)
                    }
                }
                .frame(height: 84)

                HStack {
                    Text(timeString(player.currentTime))
                    Spacer()
                    if trimStart > 0 || trimEnd < 1 {
                        Text("Trim: \(timeString(Double(trimStart) * recording.duration))–\(timeString(Double(trimEnd) * recording.duration))")
                            .foregroundStyle(Theme.accent)
                    }
                    Spacer()
                    Text(timeString(recording.duration))
                }
                .font(.caption)
                .foregroundStyle(Theme.muted)

                HStack(spacing: 28) {
                    Spacer()
                    if !recording.flags.isEmpty {
                        Button {
                            jumpToFlag(before: player.currentTime)
                        } label: {
                            Image(systemName: "flag.fill")
                                .font(.system(size: 16))
                                .scaleEffect(x: -1, y: 1)
                                .foregroundStyle(previousFlag(before: player.currentTime) == nil ? Theme.muted.opacity(0.4) : Theme.accent)
                        }
                        .disabled(previousFlag(before: player.currentTime) == nil)
                        .buttonStyle(.plain)
                    }
                    Button {
                        player.togglePlay()
                    } label: {
                        Image(systemName: player.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                            .font(.system(size: 38))
                            .foregroundStyle(Theme.muted)
                    }
                    .buttonStyle(.plain)
                    .offset(y: -3)
                    if !recording.flags.isEmpty {
                        Button {
                            jumpToFlag(after: player.currentTime)
                        } label: {
                            Image(systemName: "flag.fill")
                                .font(.system(size: 16))
                                .foregroundStyle(nextFlag(after: player.currentTime) == nil ? Theme.muted.opacity(0.4) : Theme.accent)
                        }
                        .disabled(nextFlag(after: player.currentTime) == nil)
                        .buttonStyle(.plain)
                    }
                    Spacer()
                }

                VStack(spacing: 8) {
                    if trimStart > 0 || trimEnd < 1 {
                        Toggle("Replace original instead of saving a copy", isOn: $overwriteOriginal)
                            .font(.caption)
                            .foregroundStyle(Theme.muted)
                            .padding(.horizontal, 4)
                    }

                    HStack(spacing: 12) {
                        quickActionButton("scissors", overwriteOriginal ? "Replace" : "Trim") {
                            if overwriteOriginal {
                                showReplaceConfirm = true
                            } else {
                                await saveTrimmed()
                            }
                        }
                        .disabled(isSaving || (trimStart == 0 && trimEnd == 1))
                        quickActionButton("folder", "iCloud") { await saveToICloud() }
                    }
                    HStack(spacing: 12) {
                        quickActionButton("table", "Baserow") { await pushToBaserow() }
                        quickActionButton("doc.text", "Transcribe") { await transcribeToNotes() }
                    }
                    if isTranscribing {
                        HStack(spacing: 6) {
                            ProgressView()
                            Text(transcribeStatus ?? "Working…")
                        }
                        .font(.caption)
                        .foregroundStyle(Theme.muted)
                    }
                }

                if let statusMessage {
                    Text(statusMessage)
                        .font(.caption)
                        .foregroundStyle(.green)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let errorMessage {
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(Theme.danger)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
    }

    /// All three bottom actions live in one VStack with one spacing value,
    /// pinned outside the ScrollView via `.safeAreaInset(edge: .bottom)` —
    /// deliberately not split across the scrollable content and this footer
    /// with separately-guessed padding on each side, which is what made the
    /// gap between Share Recording and Continue to Episode Details collapse
    /// to near-nothing while Delete Recording got an oversized gap above it
    /// the first time this was "fixed." One VStack, one spacing, no
    /// arithmetic to get wrong. Guarantees clearance from the home
    /// indicator regardless of how tall the scrollable content above is.
    private var footer: some View {
        VStack(spacing: 14) {
            if !recording.audioRemovedLocally {
                Button {
                    #if os(iOS)
                    showShareSheet = true
                    #else
                    presentMacShareSheet()
                    #endif
                } label: {
                    Label("Share Recording", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.tintedAction)
            }

            // Both buttons stretch to the taller label's height so they stay
            // the same size if either label wraps.
            HStack(spacing: 12) {
                NavigationLink {
                    EpisodeDetailsView(recording: $recording)
                } label: {
                    Text("Episode Details")
                        .multilineTextAlignment(.center)
                        .frame(maxHeight: .infinity)
                }
                .buttonStyle(.primaryAction)

                Button {
                    player.stop()
                    router.selectedTab = .record
                    dismiss()
                } label: {
                    Text("Done")
                        .frame(maxHeight: .infinity)
                }
                .buttonStyle(.successAction)
            }
            .fixedSize(horizontal: false, vertical: true)

            Button(role: .destructive) {
                showDeleteConfirm = true
            } label: {
                Text("Delete Recording")
            }
            .buttonStyle(.destructiveAction)
        }
    }

    private var audioRemovedNotice: some View {
        VStack(spacing: 8) {
            Image(systemName: "checkmark.icloud.fill")
                .font(.system(size: 32))
                .foregroundStyle(Theme.accent)
            Text("Audio Uploaded")
                .font(.headline)
                .foregroundStyle(Theme.fg)
            Text("The local copy was removed to save space after this episode uploaded successfully. It's safely stored on Transistor.")
                .font(.caption)
                .foregroundStyle(Theme.muted)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
        .background(RoundedRectangle(cornerRadius: 12).fill(Theme.card))
    }

    private func quickActionButton(_ icon: String, _ title: String, action: @escaping () async -> Void) -> some View {
        Button {
            Task { await action() }
        } label: {
            VStack(spacing: 3) {
                Image(systemName: icon).font(.system(size: 16))
                Text(title).font(.caption)
            }
        }
        .buttonStyle(.quickAction)
        .disabled(isSaving || isTranscribing)
    }

    private func saveTrimmed() async {
        isSaving = true
        defer { isSaving = false }
        do {
            let start = Double(trimStart) * recording.duration
            let end = Double(trimEnd) * recording.duration
            let url = try await AudioPlayer.trim(sourceURL: recording.fileURL, start: start, end: end)
            let newDuration = end - start

            if settings.iCloudBackupEnabled {
                backupManager.backup(fileURL: url)
            }

            if overwriteOriginal {
                let oldURL = recording.fileURL
                recording.fileName = url.lastPathComponent
                recording.duration = newDuration
                store.update(recording)
                try? FileManager.default.removeItem(at: oldURL)
                player.load(url: recording.fileURL)
                trimStart = 0
                trimEnd = 1
                overwriteOriginal = false
            } else {
                let copy = Recording(
                    id: UUID(),
                    fileName: url.lastPathComponent,
                    createdAt: Date(),
                    duration: newDuration,
                    episode: recording.episode
                )
                store.add(copy)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func saveToICloud() async {
        errorMessage = nil
        statusMessage = nil
        #if os(macOS)
        backupManager.chooseFolderIfNeeded()
        #endif
        guard let folderName = backupManager.folderName else {
            errorMessage = "Choose a backup folder in Settings first."
            return
        }
        isSaving = true
        defer { isSaving = false }
        if backupManager.backup(fileURL: recording.fileURL) {
            recording.backedUpToICloud = true
            store.update(recording)
            statusMessage = "Saved to \(folderName)."
        } else {
            errorMessage = "Couldn't save to \(folderName) — check the folder is still accessible in Settings."
        }
    }

    #if os(macOS)
    private func presentMacShareSheet() {
        let picker = NSSharingServicePicker(items: [recording.fileURL])
        guard let window = NSApp.keyWindow, let contentView = window.contentView else { return }
        picker.show(relativeTo: .zero, of: contentView, preferredEdge: .minY)
    }
    #endif

    private func pushToBaserow() async {
        errorMessage = nil
        statusMessage = nil
        guard settings.hasBaserowConfig else {
            errorMessage = "Add your Baserow token + table ID in Settings first."
            return
        }
        guard BaserowSyncCoordinator.begin(recording.id) else {
            statusMessage = "Already syncing to Baserow — hang tight."
            return
        }
        isSaving = true
        defer { isSaving = false; BaserowSyncCoordinator.end(recording.id) }
        do {
            let baserow = BaserowAPI(token: settings.baserowToken, tableId: settings.baserowTableId)
            let uploaded = try await baserow.uploadFile(fileURL: recording.fileURL)
            if let rowId = recording.episode.baserowRowId {
                try await baserow.updateEpisodeRow(rowId: rowId, draft: recording.episode, recording: recording, uploadedFile: uploaded)
            } else {
                let rowId = try await baserow.createEpisodeRow(draft: recording.episode, recording: recording, uploadedFile: uploaded)
                recording.episode.baserowRowId = rowId
            }
            recording.episode.syncedToBaserow = true
            store.update(recording)
            statusMessage = "Pushed to Baserow."
        } catch {
            errorMessage = "Baserow push failed: \(error.localizedDescription)"
        }
    }

    /// Sends the transcript/summary to the chosen notes app (Craft or
    /// Emerson). For Emerson, a recording that already has a note asks before
    /// replacing its text (or before making a new note if the old one is gone).
    private func transcribeToNotes(replace: Bool = false, recreate: Bool = false) async {
        errorMessage = nil
        statusMessage = nil
        isTranscribing = true
        defer { isTranscribing = false; transcribeStatus = nil }

        do {
            let sent = try await NotesPublisher.send(
                recording: recording, settings: settings, emerson: emersonFolder,
                replaceExisting: replace, recreateIfMissing: recreate
            ) { status in
                Task { @MainActor in self.transcribeStatus = status }
            }
            switch settings.notesDestination {
            case .craft:
                recording.sentToCraft = true
            case .emerson:
                recording.emersonNoteID = sent.emersonNoteID
                recording.emersonNotePath = sent.emersonNotePath
            }
            store.update(recording)
            statusMessage = "\(sent.label) added to \(sent.destinationName)."
        } catch NotesPublisher.NotesError.needsReplaceConfirmation {
            notesPrompt = .replace
        } catch NotesPublisher.NotesError.needsRecreateConfirmation {
            notesPrompt = .recreate
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// The sparkles button only shows when on-device Apple Intelligence can
    /// actually write a title, and there's audio to transcribe.
    private var canSuggestTitle: Bool {
        guard !recording.audioRemovedLocally else { return false }
        if #available(iOS 26.0, macOS 26.0, *) { return SummarizationService.isAvailable() }
        return false
    }

    /// Transcribes the recording on-device, then asks the on-device model for
    /// a short title and drops it in the title field (overwriting what's
    /// there — it's a button you tap, never automatic).
    private func suggestTitle() async {
        guard #available(iOS 26.0, macOS 26.0, *) else { return }
        errorMessage = nil
        statusMessage = nil
        isSuggestingTitle = true
        defer { isSuggestingTitle = false }
        do {
            guard await TranscriptionService.requestAuthorization() else {
                throw TranscriptionError.permissionDenied
            }
            let transcript = try await TranscriptionService.transcribe(fileURL: recording.fileURL)
            let title = try await SummarizationService.suggestTitle(transcript)
            guard !title.isEmpty else {
                errorMessage = "Couldn't come up with a title for this recording."
                return
            }
            recording.episode.title = title
            store.update(recording)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func deleteRecording() {
        store.delete(recording)
        dismiss()
    }

    /// A small tolerance so re-tapping "previous" while sitting exactly on a
    /// flag jumps to the one before it, not right back to itself.
    private static let flagSeekTolerance: TimeInterval = 0.25

    private func previousFlag(before time: TimeInterval) -> TimeInterval? {
        recording.flags.filter { $0 < time - Self.flagSeekTolerance }.max()
    }

    private func nextFlag(after time: TimeInterval) -> TimeInterval? {
        recording.flags.filter { $0 > time + Self.flagSeekTolerance }.min()
    }

    private func jumpToFlag(before time: TimeInterval) {
        guard let target = previousFlag(before: time) else { return }
        player.seek(to: target)
    }

    private func jumpToFlag(after time: TimeInterval) {
        guard let target = nextFlag(after: time) else { return }
        player.seek(to: target)
    }

    private func timeString(_ t: TimeInterval) -> String {
        let m = Int(t) / 60
        let s = Int(t) % 60
        return String(format: "%d:%02d", m, s)
    }
}

/// Draggable start/end trim handles over the waveform. Values are fractions
/// of the recording's total duration (0...1).
private struct TrimSelectorOverlay: View {
    @Binding var trimStart: CGFloat
    @Binding var trimEnd: CGFloat
    var onTap: (CGFloat) -> Void

    // Fraction value at the moment each drag began, so mid-drag re-renders
    // (which move the handle under the finger) don't compound with the
    // gesture's own translation.
    @State private var startAtDragBegin: CGFloat?
    @State private var endAtDragBegin: CGFloat?

    private let minGap: CGFloat = 0.02
    private let handleWidth: CGFloat = 28

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let startX = trimStart * width
            let endX = trimEnd * width

            ZStack(alignment: .leading) {
                Rectangle()
                    .fill(Theme.bg.opacity(0.6))
                    .frame(width: startX)
                Rectangle()
                    .fill(Theme.bg.opacity(0.6))
                    .frame(width: max(0, width - endX))
                    .offset(x: endX)

                Rectangle()
                    .stroke(Theme.accent, lineWidth: 2)
                    .frame(width: max(0, endX - startX))
                    .offset(x: startX)

                handle(x: startX)
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                if startAtDragBegin == nil { startAtDragBegin = trimStart }
                                let proposed = (startAtDragBegin ?? trimStart) + value.translation.width / width
                                trimStart = min(max(0, proposed), trimEnd - minGap)
                            }
                            .onEnded { _ in startAtDragBegin = nil }
                    )

                handle(x: endX)
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                if endAtDragBegin == nil { endAtDragBegin = trimEnd }
                                let proposed = (endAtDragBegin ?? trimEnd) + value.translation.width / width
                                trimEnd = max(min(1, proposed), trimStart + minGap)
                            }
                            .onEnded { _ in endAtDragBegin = nil }
                    )
            }
            .frame(width: width, height: geo.size.height, alignment: .leading)
            .contentShape(Rectangle())
            .gesture(
                SpatialTapGesture().onEnded { value in
                    onTap(min(max(0, value.location.x / max(width, 1)), 1))
                }
            )
        }
    }

    private func handle(x: CGFloat) -> some View {
        ZStack {
            Color.clear.frame(width: handleWidth, height: 84)
            Capsule()
                .fill(Theme.accent)
                .frame(width: 6, height: 84)
        }
        .contentShape(Rectangle())
        .offset(x: x - handleWidth / 2)
    }
}

/// Small blue tick marks over the waveform at each flagged timestamp —
/// jump-points only, purely visual (hit-testing disabled by the caller).
private struct FlagTicksOverlay: View {
    let flags: [TimeInterval]
    let duration: TimeInterval

    var body: some View {
        GeometryReader { geo in
            ForEach(Array(flags.enumerated()), id: \.offset) { _, flag in
                Capsule()
                    .fill(Theme.accent)
                    .frame(width: 3, height: 20)
                    .position(x: CGFloat(flag / duration) * geo.size.width, y: 8)
            }
        }
    }
}

