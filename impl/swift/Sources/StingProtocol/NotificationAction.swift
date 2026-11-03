/// Stable command IDs shared by settings, key dispatch, and notification UI.
public enum NotificationAction:String,CaseIterable,Sendable {
    case open="notice.open", read="notice.read", readAll="notice.readAll"
    case dismiss="notice.dismiss", approve="notice.approve", decline="notice.decline"
    public static let definitions:[CommandDefinition] = [
        .init(.noticeOpen,"Notifications: Open Selection",.notifications,"return"),
        .init(.noticeRead,"Notifications: Mark Selection Read",.notifications,"r"),
        .init(.noticeReadAll,"Notifications: Mark All Read",.notifications,"shift+r"),
        .init(.noticeDismiss,"Notifications: Dismiss Selection",.notifications,"d"),
        .init(.noticeApprove,"Notifications: Approve Selection",.notifications,"y"),
        .init(.noticeDecline,"Notifications: Decline Selection",.notifications,"n")
    ]
}
