import Foundation
import Combine

/// Backs most settings with `NSUbiquitousKeyValueStore` so they sync across
/// the user's devices via iCloud (requires the iCloud Key-Value Storage
/// entitlement — see Relay.entitlements). API keys/tokens are the
/// exception: they live in the Keychain instead, via `KeychainHelper`.
@MainActor
final class AppSettings: ObservableObject {
    private let kv = NSUbiquitousKeyValueStore.default
    private var externalChangeObserver: NSObjectProtocol?

    @Published var transistorAPIKey: String {
        didSet { KeychainHelper.set(transistorAPIKey, key: "transistorAPIKey") }
    }
    @Published var baserowToken: String {
        didSet { KeychainHelper.set(baserowToken, key: "baserowToken") }
    }
    @Published var baserowTableId: String {
        didSet { kv.set(baserowTableId, forKey: "baserowTableId") }
    }
    @Published var autoSyncBaserow: Bool {
        didSet { kv.set(autoSyncBaserow, forKey: "autoSyncBaserow") }
    }
    /// Whether Publish also sends a transcript/summary to Craft after a
    /// successful Transistor upload — mirrors autoSyncBaserow, off by
    /// default since transcription is a heavier operation than a metadata
    /// sync and shouldn't fire as a surprise.
    @Published var autoSendToCraft: Bool {
        didSet { kv.set(autoSendToCraft, forKey: "autoSendToCraft") }
    }
    @Published var cachedShows: [TransistorShow] {
        didSet {
            if let data = try? JSONEncoder().encode(cachedShows) {
                kv.set(data, forKey: "cachedShows")
            }
        }
    }
    /// Show new episodes are sent to unless changed per episode. Stored as the
    /// Transistor show id; empty means "not chosen yet".
    @Published var defaultShowId: String {
        didSet { kv.set(defaultShowId, forKey: "defaultShowId") }
    }
    @Published var autoDeleteAfterUpload: Bool {
        didSet { kv.set(autoDeleteAfterUpload, forKey: "autoDeleteAfterUpload") }
    }
    @Published var iCloudBackupEnabled: Bool {
        didSet { kv.set(iCloudBackupEnabled, forKey: "iCloudBackupEnabled") }
    }
    @Published var craftAPIURL: String {
        didSet { kv.set(craftAPIURL, forKey: "craftAPIURL") }
    }
    @Published var craftFolderId: String {
        didSet { kv.set(craftFolderId, forKey: "craftFolderId") }
    }
    @Published var craftFolderTitle: String {
        didSet { kv.set(craftFolderTitle, forKey: "craftFolderTitle") }
    }
    /// Where "Transcribe" sends text. Craft until the final Craft import is
    /// done; switched to Emerson by the user.
    @Published var notesDestination: NotesDestination {
        didSet { kv.set(notesDestination.rawValue, forKey: "notesDestination") }
    }
    @Published var cachedCraftFolders: [CraftFolder] {
        didSet {
            if let data = try? JSONEncoder().encode(cachedCraftFolders) {
                kv.set(data, forKey: "cachedCraftFolders")
            }
        }
    }
    /// Recordings longer than this switch from full transcript to a summary
    /// (when on-device summarization is available) when sent to Craft.
    @Published var summarizeThresholdMinutes: Int {
        didSet { kv.set(Int64(summarizeThresholdMinutes), forKey: "summarizeThresholdMinutes") }
    }
    /// Runs a full (non-summarized) transcript through a light on-device LLM
    /// pass that fixes punctuation/sentence breaks without changing wording.
    /// Off by default — an LLM asked to "only fix punctuation" can still
    /// occasionally reword something, so this trades a small wording-fidelity
    /// risk for cleaner punctuation, and shouldn't turn on silently.
    @Published var cleanupPunctuationEnabled: Bool {
        didSet { kv.set(cleanupPunctuationEnabled, forKey: "cleanupPunctuationEnabled") }
    }

    /// Adds an "Action items" list (real `- [ ]` tasks) to Emerson notes.
    /// Off by default: every item becomes an open task in Emerson's Tasks and
    /// Daily screens, so it should only happen when the user chooses.
    @Published var addActionItems: Bool {
        didSet { kv.set(addActionItems, forKey: "addActionItems") }
    }

    init() {
        transistorAPIKey = KeychainHelper.get(key: "transistorAPIKey") ?? ""
        baserowToken = KeychainHelper.get(key: "baserowToken") ?? ""
        baserowTableId = kv.string(forKey: "baserowTableId") ?? ""
        autoSyncBaserow = kv.object(forKey: "autoSyncBaserow") != nil ? kv.bool(forKey: "autoSyncBaserow") : true
        autoSendToCraft = kv.bool(forKey: "autoSendToCraft")
        defaultShowId = kv.string(forKey: "defaultShowId") ?? ""
        autoDeleteAfterUpload = kv.bool(forKey: "autoDeleteAfterUpload")
        iCloudBackupEnabled = kv.bool(forKey: "iCloudBackupEnabled")
        craftAPIURL = kv.string(forKey: "craftAPIURL") ?? ""
        notesDestination = kv.string(forKey: "notesDestination").flatMap(NotesDestination.init(rawValue:)) ?? .craft
        craftFolderId = kv.string(forKey: "craftFolderId") ?? ""
        craftFolderTitle = kv.string(forKey: "craftFolderTitle") ?? ""
        let threshold = kv.longLong(forKey: "summarizeThresholdMinutes")
        summarizeThresholdMinutes = threshold > 0 ? Int(threshold) : 5
        cleanupPunctuationEnabled = kv.bool(forKey: "cleanupPunctuationEnabled")
        addActionItems = kv.bool(forKey: "addActionItems")
        if let data = kv.data(forKey: "cachedShows"),
           let shows = try? JSONDecoder().decode([TransistorShow].self, from: data) {
            cachedShows = shows
        } else {
            cachedShows = []
        }
        if let data = kv.data(forKey: "cachedCraftFolders"),
           let folders = try? JSONDecoder().decode([CraftFolder].self, from: data) {
            cachedCraftFolders = folders
        } else {
            cachedCraftFolders = []
        }

        kv.synchronize()
        externalChangeObserver = NotificationCenter.default.addObserver(
            forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
            object: kv,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.reloadFromCloud() }
        }
    }

    deinit {
        if let externalChangeObserver {
            NotificationCenter.default.removeObserver(externalChangeObserver)
        }
    }

    /// Pulls in values changed on another device. Re-assigning each
    /// @Published property re-triggers its didSet, which just writes the
    /// same value back to the store — harmless, and keeps this in one path
    /// instead of a separate read-only sync routine.
    private func reloadFromCloud() {
        baserowTableId = kv.string(forKey: "baserowTableId") ?? baserowTableId
        autoSyncBaserow = kv.object(forKey: "autoSyncBaserow") != nil ? kv.bool(forKey: "autoSyncBaserow") : autoSyncBaserow
        autoSendToCraft = kv.bool(forKey: "autoSendToCraft")
        defaultShowId = kv.string(forKey: "defaultShowId") ?? defaultShowId
        autoDeleteAfterUpload = kv.bool(forKey: "autoDeleteAfterUpload")
        iCloudBackupEnabled = kv.bool(forKey: "iCloudBackupEnabled")
        craftAPIURL = kv.string(forKey: "craftAPIURL") ?? craftAPIURL
        notesDestination = kv.string(forKey: "notesDestination").flatMap(NotesDestination.init(rawValue:)) ?? notesDestination
        craftFolderId = kv.string(forKey: "craftFolderId") ?? craftFolderId
        craftFolderTitle = kv.string(forKey: "craftFolderTitle") ?? craftFolderTitle
        let threshold = kv.longLong(forKey: "summarizeThresholdMinutes")
        if threshold > 0 { summarizeThresholdMinutes = Int(threshold) }
        cleanupPunctuationEnabled = kv.bool(forKey: "cleanupPunctuationEnabled")
        addActionItems = kv.bool(forKey: "addActionItems")
        if let data = kv.data(forKey: "cachedShows"),
           let shows = try? JSONDecoder().decode([TransistorShow].self, from: data) {
            cachedShows = shows
        }
        if let data = kv.data(forKey: "cachedCraftFolders"),
           let folders = try? JSONDecoder().decode([CraftFolder].self, from: data) {
            cachedCraftFolders = folders
        }
    }

    /// The show new episodes should go to: the chosen default, or the only
    /// show when there is just one. Never guesses between several.
    var defaultShow: TransistorShow? {
        if let match = cachedShows.first(where: { $0.id == defaultShowId }) { return match }
        return cachedShows.count == 1 ? cachedShows.first : nil
    }

    var hasTransistorKey: Bool { !transistorAPIKey.isEmpty }
    var hasBaserowConfig: Bool { !baserowToken.isEmpty && !baserowTableId.isEmpty }
    var hasCraftConfig: Bool { !craftAPIURL.isEmpty && !craftFolderId.isEmpty }
}
