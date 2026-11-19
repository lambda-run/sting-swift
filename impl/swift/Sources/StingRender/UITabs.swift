import OneShotUI

public typealias UITab = OneShotUI.UITab
public typealias UITabStripLayout = OneShotUI.UITabStripLayout

/// Keep Sting's action defaults at the app boundary; drawing and geometry live
/// in the standalone package and are shared by every native consumer.
public enum UITabs {
    public static func draw(
        _ tabs: [UITab], selectedID: String?, layout: UITabStripLayout,
        selectionPosition: Double? = nil, hoveredID: String? = nil, focusedID: String? = nil,
        selectAction: HitAction = .tabSelect, closeAction: HitAction = .tabClose,
        overflowAction: HitAction = .tabList, overflowValue: String = "",
        into list: inout DisplayList
    ) {
        OneShotUI.UITabs.draw(
            tabs, selectedID: selectedID, layout: layout,
            selectionPosition: selectionPosition, hoveredID: hoveredID, focusedID: focusedID,
            selectAction: selectAction, closeAction: closeAction,
            overflowAction: overflowAction, overflowValue: overflowValue, into: &list)
    }
}
