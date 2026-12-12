/// Built-in action argument and result keys. Custom tools may define additional keys.
public enum ActionField: String, CaseIterable, Sendable {
    case resourceID
    case exitCode, parentID, path, machineID, host, resource, subtree, metricReports, measurement, image
    case pinned
    case resourceIDs
    case title
    case originalText
    case replacement
    case command, waitForOutput
    case text
    case directory
    case view
    case changesJSON
    case operationIDs
    case operationID, responseID
    case children
    case encoding, truncated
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
