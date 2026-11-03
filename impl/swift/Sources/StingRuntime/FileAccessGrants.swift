import Foundation
import StingProtocol

/// The daemon retains only grants explicitly handed over by the desktop host.
actor FileAccessGrants {
    private var locations:[URL]=[]
    func grant(_ bookmark:Data) throws {
        var stale=false
        let url=try URL(resolvingBookmarkData:bookmark,options:[.withoutUI],relativeTo:nil,bookmarkDataIsStale:&stale)
        guard url.isFileURL else { throw WorkspaceError.invalid("Only local file-access grants are accepted.") }
        // Resolving an implicit security-scoped bookmark activates access for this process.
        locations.append(url)
    }
    func close() { for url in locations { url.stopAccessingSecurityScopedResource() }; locations=[] }
}
