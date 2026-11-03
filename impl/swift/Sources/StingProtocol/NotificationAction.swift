/// Stable command IDs shared by settings, key dispatch, and notification UI.
public enum NotificationAction:String,CaseIterable,Sendable {
    case open="notice.open", read="notice.read", readAll="notice.readAll"
    case dismiss="notice.dismiss", approve="notice.approve", decline="notice.decline"
    public static let definitions:[CommandDefinition] = [
        .init(Self.open.rawValue,"Notifications: Open Selection",.notifications,"return"),
        .init(Self.read.rawValue,"Notifications: Mark Selection Read",.notifications,"r"),
        .init(Self.readAll.rawValue,"Notifications: Mark All Read",.notifications,"shift+r"),
        .init(Self.dismiss.rawValue,"Notifications: Dismiss Selection",.notifications,"d"),
        .init(Self.approve.rawValue,"Notifications: Approve Selection",.notifications,"y"),
        .init(Self.decline.rawValue,"Notifications: Decline Selection",.notifications,"n")
    ]
}
