import Foundation

public extension DisplayList {
    /// Clip only newly appended hits. Callers retain their control-specific
    /// minimum size policy; hit metadata and earlier regions remain unchanged.
    mutating func clipHits(
        from first: Int, to viewport: Rect,
        minimumSize: (HitRegion) -> (width: Double, height: Double) = { _ in (0, 0) }
    ) {
        precondition(hits.indices.contains(first) || first == hits.count)
        let visible = viewport.clipped(to: Rect(0, 0, width, height))
        let clipped = hits[first...].compactMap { original -> HitRegion? in
            var hit = original
            hit.rect = hit.rect.clipped(to: visible)
            let minimum = minimumSize(hit)
            guard hit.rect.width > 0, hit.rect.height > 0,
                hit.rect.width >= minimum.width, hit.rect.height >= minimum.height
            else { return nil }
            return hit
        }
        hits.replaceSubrange(first..., with: clipped)
    }
}
