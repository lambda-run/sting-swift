/// Built-in action argument and result keys. Custom tools may define additional keys.
public enum ActionField: String, CaseIterable, Sendable {
    case resourceID
    case pinned
    case resourceIDs
    case title
    case originalText
    case replacement
    case command
    case text
    case directory
    case view
    case changesJSON
    case operationID
    case children
    case truncated
    case removed
    case totalCount
    case id
    case kind
    case status
    case content
    case output
    case opened
    case renamed, saved, undoable
    case count
    case definitionJSON, columnID, columns, value
}
