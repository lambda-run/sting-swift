import Foundation

/// Only summaries cross the desktop RPC boundary. Old file contents belong to the daemon.
public struct WorkspaceChange: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    // WireCodec's ISO dates round to seconds. Keep fast successive edits ordered.
    private let timestamp: Double
    public var date: Date { Date(timeIntervalSinceReferenceDate: timestamp) }
    public let origin: ActionContext.Origin
    public let title: String
    public let detail: String
    public var undone: Bool
    public var canRedo: Bool

    public init(id: UUID = UUID(), date: Date = Date(), origin: ActionContext.Origin,
                title: String, detail: String = "", undone: Bool = false, canRedo: Bool = false) {
        self.id = id
        self.timestamp = date.timeIntervalSinceReferenceDate
        self.origin = origin
        self.title = title
        self.detail = detail
        self.undone = undone
        self.canRedo = canRedo
    }

    public var author: String {
        switch origin {
        case .keyboard: "You"
        case .model: "Agent"
        case .connector: "Connector"
        }
    }
}
