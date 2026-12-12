import OneShotUI
/// The transcript and its input share one pane and one material surface.
public struct SessionLayout: Equatable, Sendable {
    public static let inputHeight = 88.0
    public static let minimumTranscriptHeight = 80.0
    private static let dividerHitHeight = UISpacing.md.points
    private static let gripWidth = UISpacing.xl.points
    private static let gripHeight = 3.0
    public let transcript: Rect
    public let input: Rect

    /// A stable way back to live output after the reader scrolls into history.
    public func drawFollowOutput(isFollowing: Bool, into list: inout DisplayList) {
        guard !isFollowing, transcript.width >= 120, transcript.height >= 50 else { return }
        let width = min(148, transcript.width - 24)
        let target = Rect(
            transcript.x + transcript.width - width - 12, transcript.y + transcript.height - 42,
            width, 30)
        list.commands.append(.rounded(target, 8, .selected))
        list.commands.append(.centerText(target, "Jump to latest", 11, .accent, false))
        list.hits.append(
            HitRegion(target, .followOutput, accessibility: .init(label: "Jump to latest output")))
    }

    public init(content: Rect, inputHeight: Double) {
        let height = min(max(0, inputHeight), max(0, content.height))
        transcript = Rect(content.x, content.y, content.width, max(0, content.height - height))
        input = Rect(content.x, transcript.y + transcript.height, content.width, height)
    }

    /// Keep the grab area above the input view so native text controls cannot
    /// intercept a drag intended for the divider.
    public var dividerHitRect: Rect {
        let inset = WorkspaceStyle.contentInset(for: transcript.width)
        let height = min(Self.dividerHitHeight, transcript.height)
        return Rect(
            transcript.x + inset, input.y - height,
            max(0, transcript.width - 2 * inset), height)
    }

    public static func clampedInputHeight(
        _ requested: Double, contentHeight: Double,
        minimumInputHeight: Double = inputHeight
    ) -> Double {
        let available = max(0, contentHeight)
        let minimum = min(available, max(0, minimumInputHeight))
        let maximum = max(minimum, available - minimumTranscriptHeight)
        let height = requested.isFinite ? requested : minimum
        return min(maximum, max(minimum, height))
    }

    public func resizedInputHeight(
        draggingTo y: Double, grabOffset: Double,
        minimumInputHeight: Double = Self.inputHeight
    ) -> Double {
        let bottom = input.y + input.height
        return Self.clampedInputHeight(
            bottom - (y - grabOffset),
            contentHeight: transcript.height + input.height,
            minimumInputHeight: minimumInputHeight)
    }

    public func drawDividerHandle(active: Bool, into list: inout DisplayList) {
        let hit = dividerHitRect
        guard hit.width > 0, hit.height > 0 else { return }
        let width = min(Self.gripWidth, hit.width)
        let grip = Rect(
            hit.x + (hit.width - width) / 2,
            hit.y + (hit.height - Self.gripHeight) / 2,
            width, Self.gripHeight)
        var ink: Ink = active ? .accent : .muted
        if !active { ink.a = 0.45 }
        list.commands.append(.rounded(grip, Self.gripHeight / 2, ink))
    }

    public static func drawInputBackground(
        in rect: Rect, docked: Bool, into list: inout DisplayList
    ) {
        // A docked editor must not tint an already-painted pane a second time.
        guard !docked else { return }
        WorkspaceSurface.window(rect, into: &list)
    }
}
