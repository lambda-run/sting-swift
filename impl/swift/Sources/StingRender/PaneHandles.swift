import OneShotUI
import StingProtocol

/// A split owns its resize handle; panes only own their header drag handles.
/// Resolve one target before drawing so junctions never show overlapping grips.
public enum PaneHandle: Equatable, Sendable {
    case sidebar
    case divider([Bool])
    case junction(PaneJunction)
    case header(String)
}

public enum PaneHandles {
    public static let hitWidth = 10.0
    private static let gripLength = 40.0
    private static let gripThickness = 3.0
    private static let junctionStroke = 2.0
    private static let junctionArmLength = 24.0

    public static func sidebar(
        in workspace: Rect, paneGap: Double = 0, placement: SidebarPlacement = .left
    ) -> Rect {
        let center =
            placement == .left
            ? workspace.x + paneGap / 2 : workspace.x + workspace.width - paneGap / 2
        return Rect(center - hitWidth / 2, workspace.y, hitWidth, workspace.height)
    }

    public static func target(
        x: Double, y: Double, workspace: Rect, sidebar: Bool,
        dividers: [PaneDivider], headers: [HitRegion], paneGap: Double = 0,
        sidebarPlacement: SidebarPlacement = .left
    ) -> PaneHandle? {
        if let junction = PaneJunction.all(
            in: workspace, sidebar: sidebar, dividers: dividers, sidebarPlacement: sidebarPlacement
        ).first(where: {
            $0.hitRect(paneGap: paneGap, sidebarPlacement: sidebarPlacement).contains(x, y)
        }) {
            return .junction(junction)
        }
        if sidebar
            && self.sidebar(in: workspace, paneGap: paneGap, placement: sidebarPlacement).contains(
                x, y)
        {
            return .sidebar
        }
        if let divider = dividers.last(where: { $0.hitRect.contains(x, y) }) {
            return .divider(divider.path)
        }
        return headers.last(where: { $0.action == .paneDrag && $0.rect.contains(x, y) }).map {
            .header($0.value)
        }
    }

    public static func draw(
        _ handle: PaneHandle, x: Double, y: Double, workspace: Rect,
        dividers: [PaneDivider], headers: [HitRegion], into list: inout DisplayList,
        paneGap: Double = 0, sidebarPlacement: SidebarPlacement = .left
    ) {
        switch handle {
        case .junction(let junction):
            drawJunction(
                junction, dividers: dividers, paneGap: paneGap,
                sidebarPlacement: sidebarPlacement, into: &list)
        case .header(let id):
            guard
                let header = headers.last(where: { $0.action == .paneDrag && $0.value == id })?.rect
            else { return }
            // Titles always reserve this leading slot, even when the grip is hidden.
            let midX = header.x + 12, midY = header.y + header.height / 2
            list.commands.append(.rounded(Rect(midX - 12, midY - 10, 24, 20), 5, .raised))
            for dx in [-3.0, 3.0] {
                for dy in [-4.0, 0.0, 4.0] {
                    list.commands.append(
                        .ellipse(Rect(midX + dx - 1, midY + dy - 1, 2, 2), .accent))
                }
            }
        case .sidebar:
            drawGrip(
                in: sidebar(in: workspace, paneGap: paneGap, placement: sidebarPlacement),
                axis: .horizontal, x: x, y: y, into: &list)
        case .divider(let path):
            guard let divider = dividers.first(where: { $0.path == path }) else { return }
            drawGrip(in: divider.hitRect, axis: divider.axis, x: x, y: y, into: &list)
        }
    }

    private static func drawJunction(
        _ junction: PaneJunction, dividers: [PaneDivider],
        paneGap: Double, sidebarPlacement: SidebarPlacement,
        into list: inout DisplayList
    ) {
        let marker = junction.markerRect(paneGap: paneGap, sidebarPlacement: sidebarPlacement)
        // A T-shaped grip points into the split, while its full height makes a
        // narrow gutter discoverable. The wider target also allows imprecise drags.
        let pointsRight: Bool
        if junction.sidebar {
            pointsRight = sidebarPlacement == .left
        } else {
            let row = dividers.first { $0.axis == .vertical && junction.paths.contains($0.path) }
            pointsRight = row.map { junction.x < $0.bounds.x + $0.bounds.width / 2 } ?? true
        }
        let stem = pointsRight ? marker.x : marker.x + marker.width
        // Extend along the horizontal split even when the vertical gutter is narrow.
        let armLength = max(junctionArmLength, marker.width)
        let tip = stem + (pointsRight ? armLength : -armLength)
        list.commands.append(
            .line(stem, marker.y, stem, marker.y + marker.height, junctionStroke, .accent))
        list.commands.append(.line(stem, junction.y, tip, junction.y, junctionStroke, .accent))
    }

    private static func drawGrip(
        in track: Rect, axis: Axis, x: Double, y: Double, into list: inout DisplayList
    ) {
        let vertical = axis == .horizontal
        let length = min(gripLength, vertical ? track.height : track.width)
        guard length > 0 else { return }
        let centerX =
            vertical
            ? track.x + track.width / 2
            : min(max(x, track.x + length / 2), track.x + track.width - length / 2)
        let centerY =
            vertical
            ? min(max(y, track.y + length / 2), track.y + track.height - length / 2)
            : track.y + track.height / 2
        let grip = Rect(
            centerX - (vertical ? gripThickness : length) / 2,
            centerY - (vertical ? length : gripThickness) / 2,
            vertical ? gripThickness : length, vertical ? length : gripThickness)
        list.commands.append(.rounded(grip, gripThickness / 2, .accent))
    }
}
