import Foundation

/// A disposable inference grant passed over the private desktop→daemon pipe.
/// Never save this value in a workspace, preferences, logs or diagnostics.
public struct ChatGPTSession: Codable, Sendable {
    public let accessToken: String
    public let model: String
    public let expiresAt: Date
    public init(accessToken: String, model: String, expiresAt: Date) {
        self.accessToken = accessToken
        self.model = model
        self.expiresAt = expiresAt
    }
}
