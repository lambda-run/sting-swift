import StingRender
import Foundation
import OneShotUI

public extension UILibrary {
    /// Keyboard-only copy of the draw hits. Native input anchors remain hidden
    /// to AX here; the host applies its native-editor allowlist afterwards.
    /// Raw hits continue to drive pointer dispatch and accessibility unchanged.
    static func formPortNavigation(
        _ hits: [HitRegion], async asyncState: UILibraryAsyncOptionsState, emoji: UIEmojiInput
    ) -> [HitRegion] {
        // Collapse before the host's checked-tab filter: searching deliberately
        // leaves every Emoji category unchecked, but still has one Tab stop.
        let candidates = emojiPickerNavigation(hits, model: emoji), order = asyncState.focusOrder,
            allowed = Set(order)
        func isAsync(_ hit: HitRegion) -> Bool { hit.value.hasPrefix("forms.async.") }
        var existing: [String: HitRegion] = [:]
        for hit in candidates where isAsync(hit) && allowed.contains(hit.value) && hit.acceptsInput
        {
            guard hit.accessibility.role != .option, hit.accessibility.role != .listbox,
                hit.accessibility.role != .staticText, !hit.value.hasSuffix(".focus")
            else { continue }
            if existing[hit.value] == nil { existing[hit.value] = hit }
        }
        // Retry is drawn in the global popup pass, but belongs immediately
        // after its owner's input in external navigation. Only move real hits.
        var attached: [String: [HitRegion]] = [:], attachedIDs = Set<String>()
        for owner in UILibraryAsyncOptionsState.Owner.allCases {
            let prefix = UILibraryAsyncOptionsState.id(owner), input = prefix + ".input",
                retry = prefix + ".retry"
            if existing[input] != nil, let hit = existing[retry] {
                attached[input] = [hit]
                attachedIDs.insert(retry)
            }
        }
        let ordered = order.compactMap { attachedIDs.contains($0) ? nil : existing[$0] }
        // Replace only asynchronous control slots, keeping the relative order
        // and metadata of unrelated controls even when they are interleaved.
        var output: [HitRegion] = [], seen = Set<String>(), cursor = 0
        for hit in candidates {
            guard isAsync(hit) else {
                output.append(hit)
                continue
            }
            guard existing[hit.value] != nil, seen.insert(hit.value).inserted,
                !attachedIDs.contains(hit.value)
            else { continue }
            guard ordered.indices.contains(cursor) else { continue }
            let next = ordered[cursor]
            cursor += 1
            output.append(next)
            output.append(contentsOf: attached[next.value] ?? [])
        }
        return output
    }
}
