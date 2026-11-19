import Foundation
import OneShotUI

/// Decode the legacy hit-region wire format once at the catalog boundary.
enum GalleryControlAction {
    enum ChartAction {
        case focus(String)
        case update(String)
        case replay(String)
        case select(String, Int)
    }
    enum BannerAction { case dismiss, restore, changeText }
    enum DataAction { case updateStats, cyclePresence, addTimelineEntry, removeTimelineEntry }

    case nextBadge, reverseDelta, reloadSkeleton
    case focus
    case banner(BannerAction)
    case data(DataAction)
    case compact(ChartAction)
    case more(ChartAction)

    init?(value: String) {
        switch value {
        case "badge.next": self = .nextBadge
        case "delta.reverse": self = .reverseDelta
        case "skeleton.reload": self = .reloadSkeleton
        case "banner.dismiss": self = .banner(.dismiss)
        case "banner.restore": self = .banner(.restore)
        case "banner.text": self = .banner(.changeText)
        case "data.stats.update": self = .data(.updateStats)
        case "data.presence": self = .data(.cyclePresence)
        case "data.timeline.add": self = .data(.addTimelineEntry)
        case "data.timeline.remove": self = .data(.removeTimelineEntry)
        case "data.avatars", "data.timeline.viewport", "data.stat.0", "data.stat.1",
            "data.person.0", "data.person.1", "data.person.2":
            self = .focus
        default:
            let parts = value.split(separator: ".", omittingEmptySubsequences: false)
            if value.hasPrefix("data.event."), parts.count >= 3, !parts[2].isEmpty {
                self = .focus
                return
            }
            if parts.count == 2, parts[0] == "compact" || parts[0] == "more",
                UILibrary.chartComponentIDs[String(parts[1])] != nil
            {
                let action = ChartAction.focus(String(parts[1]))
                self = parts[0] == "compact" ? .compact(action) : .more(action)
                return
            }
            guard parts.count == 3, parts[0] == "compact" || parts[0] == "more" else {
                return nil
            }
            let action: ChartAction
            if parts[1] == "update" || parts[1] == "replay" {
                let key = String(parts[2])
                guard UILibrary.chartComponentIDs[key] != nil else { return nil }
                action = parts[1] == "update" ? .update(key) : .replay(key)
            } else {
                let key = String(parts[1])
                guard UILibrary.chartComponentIDs[key] != nil,
                    let index = Int(parts[2]), index >= 0
                else { return nil }
                action = .select(key, index)
            }
            self = parts[0] == "compact" ? .compact(action) : .more(action)
        }
    }
}

extension UILibraryState {
    @discardableResult
    mutating func activate(_ action: GalleryControlAction, value: String, at time: Double) -> Bool {
        if case .banner(.dismiss) = action, !bannerOpen { return false }
        focusedValue = value
        switch action {
        case .focus: break
        case .nextBadge: badgePhase = (badgePhase + 1) % 3
        case .reverseDelta:
            deltaValue = deltaValue >= 0 ? -2.4 : 3.2
            deltaRevision += 1
        case .reloadSkeleton: skeletonReady = false
        case .banner(.dismiss):
            bannerOpen = false
            focusedValue = "banner.restore"
        case .banner(.restore): bannerOpen = true
        case .banner(.changeText): bannerLong.toggle()
        case .data(.updateStats):
            statPrevious = statUpdated ? ["14,810", "94"] : ["12,480", "120"]
            statUpdated.toggle()
            statAt = time
        case .data(.cyclePresence): presencePhase = (presencePhase + 1) % 3
        case .data(.addTimelineEntry):
            timelineCount += 1
            _ = timeline.prepend(
                .init(
                    "new\(timelineCount)", "Sam left a comment", time: "Just now", day: "Today",
                    kind: .comment, quote: "The new controls feel great."), at: time)
            timelineScroll = 0
        case .data(.removeTimelineEntry):
            if let first = timeline.items.first { _ = timeline.remove(first.id, at: time) }
        case .compact(let chart):
            switch chart {
            case .focus(let key): focusedValue = "compact." + key
            case .update(let key): Self.toggle(key, in: &compactUpdated)
            case .replay(let key): compactSeen[key] = time
            case .select(let key, let index): compactSelection["compact." + key] = index
            }
        case .more(let chart):
            switch chart {
            case .focus(let key): focusedValue = "more." + key
            case .update(let key): Self.toggle(key, in: &moreUpdated)
            case .replay(let key):
                compactSeen[key] = time
                moreSelected["more." + key] = nil
                hoveredValue = nil
            case .select(let key, let index):
                moreSelected["more." + key] = index
                focusedValue = "more." + key
            }
            bubbleHover = nil
        }
        return true
    }

    private static func toggle(_ key: String, in values: inout Set<String>) {
        if !values.insert(key).inserted { values.remove(key) }
    }
}
