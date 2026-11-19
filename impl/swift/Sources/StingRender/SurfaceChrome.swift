import OneShotUI
import Foundation

/// Common geometry for auxiliary windows; content layouts own their row density.
public enum SurfaceChrome {
    public static let contentInset = 24.0
    public static let selectionInset = 12.0
    public static let headerHeight = 44.0
    public static let controlSide = 40.0
    public static let iconSide = 16.0

    public static func closeTarget(width: Double) -> Rect {
        Rect(
            width - contentInset - (controlSide + iconSide) / 2,
            (headerHeight - controlSide) / 2, controlSide, controlSide)
    }

    public static func closeIcon(width: Double) -> Rect {
        let target = closeTarget(width: width)
        let inset = (controlSide - iconSide) / 2
        return Rect(target.x + inset, target.y + inset, iconSide, iconSide)
    }
}
