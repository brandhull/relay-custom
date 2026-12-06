import Foundation

/// Where "Transcribe" sends a recording's text. Craft stays until the final
/// Craft import is done and checked; Emerson is the replacement.
enum NotesDestination: String, CaseIterable, Identifiable {
    case craft, emerson
    var id: String { rawValue }
    var title: String { self == .craft ? "Craft" : "Emerson" }
}

/// One entry point for sending a recording's transcript/summary to the chosen
/// notes app, so the Edit and Publish screens don't each know about both.
/// `CraftPublisher` is untouched and still does the Craft work.
enum NotesPublisher {
    struct Sent {
        /// What was written, e.g. "Transcript".
        var label: String
        /// Where, for the status line, e.g. "Emerson/Voicenotes".
        var destinationName: String
        var emersonNoteID: String?
        var emersonNotePath: String?
    }

    enum NotesError: LocalizedError {
        /// The recording already has an Emerson note; replacing its text needs a yes.
        case needsReplaceConfirmation
        /// The recording's Emerson note is gone; making a new one needs a yes.
        case needsRecreateConfirmation

        var errorDescription: String? {
            switch self {
            case .needsReplaceConfirmation: return "This recording already has an Emerson note."
            case .needsRecreateConfirmation: return "This recording's Emerson note can't be found any more."
            }
        }
    }

    @MainActor
    static func send(
        recording: Recording,
        settings: AppSettings,
        emerson: EmersonFolder,
        replaceExisting: Bool = false,
        recreateIfMissing: Bool = false,
        onProgress: ((String) -> Void)? = nil
    ) async throws -> Sent {
        switch settings.notesDestination {
        case .craft:
            let label = try await CraftPublisher.send(recording: recording, settings: settings, onProgress: onProgress)
            return Sent(label: label, destinationName: settings.craftFolderTitle.isEmpty ? "Craft" : settings.craftFolderTitle)
        case .emerson:
            return try await sendToEmerson(recording: recording, settings: settings, emerson: emerson,
                                           replaceExisting: replaceExisting, recreateIfMissing: recreateIfMissing,
                                           onProgress: onProgress)
        }
    }

    @MainActor
    private static func sendToEmerson(
        recording: Recording,
        settings: AppSettings,
        emerson: EmersonFolder,
        replaceExisting: Bool,
        recreateIfMissing: Bool,
        onProgress: ((String) -> Void)?
    ) async throws -> Sent {
        // Notes go straight into the folder chosen in Settings.
        let destinationName = "Emerson"

        // Find out about an earlier note before the slow transcription, so a
        // question for the user (or a refusal) comes first.
        var existing: URL?
        if let id = recording.emersonNoteID {
            existing = try emerson.withRoot { root in
                EmersonNoteWriter.locate(id: id, hint: recording.emersonNotePath, root: root)
            }
            if let existing {
                if try emerson.withRoot({ _ in EmersonNoteWriter.isLocked(at: existing) }) { throw EmersonNoteWriter.WriterError.locked }
                if !replaceExisting { throw NotesError.needsReplaceConfirmation }
            } else if !recreateIfMissing {
                throw NotesError.needsRecreateConfirmation
            }
        }
        _ = try emerson.withRoot { _ in () }

        onProgress?("Requesting permission…")
        guard await TranscriptionService.requestAuthorization() else {
            throw TranscriptionError.permissionDenied
        }
        onProgress?("Transcribing…")
        var transcript = try await TranscriptionService.transcribe(fileURL: recording.fileURL, onProgress: onProgress)

        // Same rule as Craft: long recordings get a summary (where Apple
        // Intelligence is available); shorter ones may get a punctuation pass.
        var summary: String?
        if recording.duration > Double(settings.summarizeThresholdMinutes * 60) {
            if #available(iOS 26.0, macOS 26.0, *), SummarizationService.isAvailable() {
                onProgress?("Summarizing…")
                summary = try await SummarizationService.summarize(transcript)
            }
        } else if settings.cleanupPunctuationEnabled {
            if #available(iOS 26.0, macOS 26.0, *), SummarizationService.isAvailable() {
                onProgress?("Cleaning up punctuation…")
                transcript = try await SummarizationService.cleanupPunctuation(transcript)
            }
        }

        // Opt-in, and never allowed to fail the send: a note without its
        // action items beats no note.
        var actionItems: [String] = []
        if settings.addActionItems, #available(iOS 26.0, macOS 26.0, *), SummarizationService.isAvailable() {
            onProgress?("Finding action items…")
            actionItems = (try? await SummarizationService.actionItems(transcript)) ?? []
        }

        onProgress?("Writing to Emerson…")
        let title = recording.episode.title.isEmpty
            ? "Recording \(recording.createdAt.formatted(date: .abbreviated, time: .shortened))"
            : recording.episode.title
        let body = EmersonNoteWriter.body(recordedAt: recording.createdAt, duration: recording.duration,
                                          summary: summary, transcript: transcript, flags: recording.flags,
                                          actionItems: actionItems)
        let label = summary == nil ? "Transcript" : "Summary and transcript"

        let written: EmersonNoteWriter.Written = try emerson.withRoot { root in
            if let existing {
                try EmersonNoteWriter.replaceBody(at: existing, with: body)
                return EmersonNoteWriter.Written(id: recording.emersonNoteID ?? "",
                                                 relativePath: EmersonNoteWriter.relativePath(of: existing, from: root))
            }
            return try EmersonNoteWriter.create(title: title, body: body, folder: "", root: root)
        }
        return Sent(label: label, destinationName: destinationName,
                    emersonNoteID: written.id, emersonNotePath: written.relativePath)
    }
}
