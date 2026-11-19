import StingAppKit
import AppKit
import StingProtocol

/// The native picker is the authority grant. Bookmarks are kept outside workspace documents.
@MainActor
final class FileAccessController {
    private let engine: any WorkspaceClient
    private let file: URL
    private var saved: [Data] = []
    private var recoveryWindow: NoticeWindow?
    init(engine: any WorkspaceClient, directory: URL) {
        self.engine = engine
        file = directory.appendingPathComponent("file-access.json")
        if let data = try? Data(contentsOf: file),
            let value = try? JSONDecoder().decode([Data].self, from: data)
        {
            saved = value
        }
    }
    func restore() async {
        for bookmark in saved {
            var stale = false
            guard
                let url = try? URL(
                    resolvingBookmarkData: bookmark, options: [.withSecurityScope, .withoutUI],
                    relativeTo: nil, bookmarkDataIsStale: &stale)
            else { continue }
            let started = url.startAccessingSecurityScopedResource()
            defer { if started { url.stopAccessingSecurityScopedResource() } }
            if let transfer = try? url.bookmarkData(
                options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
            {
                try? await engine.grantFileAccess(transfer)
            }
        }
    }
    func request(for path: String) async throws -> Bool {
        let target = URL(fileURLWithPath: path).standardizedFileURL
        let picker = NSOpenPanel()
        picker.title = "Allow folder access"
        picker.message =
            "Choose \(target.lastPathComponent) or its containing folder to give Sting access."
        picker.prompt = "Allow Access"
        picker.canChooseDirectories = true
        picker.canChooseFiles = false
        picker.allowsMultipleSelection = false
        picker.directoryURL = target.deletingLastPathComponent()
        NSApp.activate(ignoringOtherApps: true)
        guard picker.runModal() == .OK, let folder = picker.url else { return false }
        let approved = folder.resolvingSymlinksInPath().standardizedFileURL.path
        let requested = target.resolvingSymlinksInPath().standardizedFileURL.path
        guard requested == approved || requested.hasPrefix(approved + "/") else {
            throw WorkspaceError.invalid("Choose the folder that contains this file.")
        }
        let started = folder.startAccessingSecurityScopedResource()
        defer { if started { folder.stopAccessingSecurityScopedResource() } }
        let transfer = try folder.bookmarkData(
            options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        let persistent =
            (try? folder.bookmarkData(
                options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil))
            ?? transfer
        try await engine.grantFileAccess(transfer)
        if !saved.contains(persistent) { saved.append(persistent) }
        saved = Array(saved.suffix(64))
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(saved).write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        return true
    }

    func recoverAfterDeniedRetry(for path: String) async -> Bool {
        guard recoveryWindow == nil else { return false }
        return await withCheckedContinuation { continuation in
            var finished = false
            let finish: (Bool) -> Void = { [weak self] retry in
                guard !finished else { return }
                finished = true
                self?.recoveryWindow = nil
                continuation.resume(returning: retry)
            }
            do {
                recoveryWindow = try NoticeWindow(
                    title: "Folder access is still blocked",
                    message:
                        "Your edits are still open. Choose the folder containing \(URL(fileURLWithPath:path).lastPathComponent) to grant access, or review Sting in Privacy & Security → Files and Folders. A locked file or read-only folder may also need its permissions changed in Finder.",
                    choices: ["Choose Folder…", "Open Settings", "Keep Editing"]
                ) { choice in
                    if choice == 1 {
                        NSWorkspace.shared.open(
                            URL(
                                string:
                                    "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders"
                            )!)
                    }
                    finish(choice == 0)
                }
                recoveryWindow?.didClose = { finish(false) }
                recoveryWindow?.showWindow(nil)
            } catch { finish(false) }
        }
    }
}
