import AppKit

/// Stable native responder identities shared by window setup and focus routing.
extension NSUserInterfaceItemIdentifier {
    static let stingWorkspace = Self("sting.workspace")
    static let stingDocument = Self("sting.document")
}
