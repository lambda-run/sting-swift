import Foundation
import StingProtocol

/// The daemon retains only grants explicitly handed over by the desktop host.
actor FileAccessGrants {
    private var locations: [URL] = []
    func grant(_ bookmark: Data) throws {
        #if os(macOS)
            var stale = false
            let url = try URL(
                resolvingBookmarkData: bookmark, options: [.withoutUI], relativeTo: nil,
                bookmarkDataIsStale: &stale)
            guard url.isFileURL else {
                throw WorkspaceError.localFileGrantRequired
            }
            // Resolving an implicit security-scoped bookmark activates access for this process.
            locations.append(url)
        #else
            throw WorkspaceError.fileBookmarksUnavailable
        #endif
    }
    func close() {
        #if os(macOS)
            for url in locations { url.stopAccessingSecurityScopedResource() }
        #endif
        locations = []
    }
}
