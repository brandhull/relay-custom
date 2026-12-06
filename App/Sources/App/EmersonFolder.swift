import Foundation
#if os(macOS)
import AppKit
#endif

/// The Emerson notes folder Relay writes into: chosen once by the user
/// (iPhone and iPad: iCloud Drive > Emerson in the document picker; Mac: an
/// open panel), then reached again through a security-scoped bookmark. The
/// bookmark lives on this device only — a bookmark means nothing on another.
@MainActor
final class EmersonFolder: ObservableObject {
    @Published private(set) var folderName: String?
    /// The folder with its parent, e.g. "Emerson / Voicenotes", so which
    /// folder notes go into is clear at a glance.
    @Published private(set) var folderDisplay: String?

    private let bookmarkKey = "emersonFolderBookmark"

    init() {
        let url = resolve()
        folderName = url?.lastPathComponent
        folderDisplay = url.map(Self.display)
    }

    private static func display(_ url: URL) -> String {
        let parent = url.deletingLastPathComponent().lastPathComponent
        return parent.isEmpty || parent == "/" ? url.lastPathComponent : "\(parent) / \(url.lastPathComponent)"
    }

    var isSet: Bool { folderName != nil }

    #if os(macOS)
    /// Emerson's iCloud container on this Mac, where the open panel starts.
    private static var containerDocuments: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Mobile Documents/iCloud~com~brandonhull~emerson/Documents", isDirectory: true)
    }

    @discardableResult
    func pickFolder() -> Bool {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        panel.message = "Choose Emerson's notes folder."
        panel.directoryURL = Self.containerDocuments
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        setFolder(url)
        return true
    }
    #endif

    func setFolder(_ url: URL) {
        guard url.startAccessingSecurityScopedResource() else { return }
        defer { url.stopAccessingSecurityScopedResource() }
        do {
            UserDefaults.standard.set(try url.bookmarkData(), forKey: bookmarkKey)
            folderName = url.lastPathComponent
            folderDisplay = Self.display(url)
        } catch {
            print("Failed to bookmark the Emerson folder: \(error)")
        }
    }

    /// Forgets the folder. Nothing in it is touched.
    func clearFolder() {
        UserDefaults.standard.removeObject(forKey: bookmarkKey)
        folderName = nil
        folderDisplay = nil
    }

    /// Runs `work` with the notes folder open for access, and closes it again.
    func withRoot<T>(_ work: (URL) throws -> T) throws -> T {
        guard let root = resolve() else { throw EmersonFolderError.notChosen }
        guard root.startAccessingSecurityScopedResource() else { throw EmersonFolderError.noAccess }
        defer { root.stopAccessingSecurityScopedResource() }
        return try work(root)
    }

    private func resolve() -> URL? {
        guard let bookmark = UserDefaults.standard.data(forKey: bookmarkKey) else { return nil }
        var isStale = false
        guard let url = try? URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &isStale) else { return nil }
        if isStale, url.startAccessingSecurityScopedResource() {
            defer { url.stopAccessingSecurityScopedResource() }
            if let fresh = try? url.bookmarkData() { UserDefaults.standard.set(fresh, forKey: bookmarkKey) }
        }
        return url
    }
}

enum EmersonFolderError: LocalizedError {
    case notChosen, noAccess

    var errorDescription: String? {
        switch self {
        case .notChosen: return "Choose Emerson's notes folder in Settings first."
        case .noAccess: return "Relay can't open the Emerson folder any more. Choose it again in Settings."
        }
    }
}
