/// Tree cursor movement and opening a resource are separate user intents.
public struct ResourcePreviewPolicy: Sendable {
    private var navigatedID: String?
    public init() {}
    public mutating func navigate(to id: String?) { navigatedID = id }
    public mutating func shouldPreview(_ id: String, explicit: Bool = false) -> Bool {
        guard explicit || id != navigatedID else { return false }
        navigatedID = nil
        return true
    }
}
