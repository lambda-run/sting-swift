import AppKit
import StingRender

extension MetalWorkspaceView {
    func updateMeetingPlayback(
        in pane: String, notebook: Notebook, viewport: Rect, position: MediaPlaybackPosition
    ) {
        guard let recording = notebook.meetingRecording, recording.path == position.source else { return }
        let turn = notebook.meetingTurn(atAudioTime: position.time)
        let follow = meetingFollow(in: pane, source: recording.path)
        canvas.meetingPlayback[pane] = .init(activeTurn: turn?.id, hasPlayhead: true,
            isFollowing: follow.isFollowing)
        if follow.isFollowing, let turn {
            let anchor = notebook.meetingScrollAnchor(for: turn, in: viewport)
            let current = canvas.paneScroll[pane] ?? 0
            if abs(anchor - current) > 0.5 {
                canvas.scrollNotebook(in: pane, viewport: viewport, by: anchor - current)
            }
        }
    }

    func meetingDidScroll(in pane: String, notebook: Notebook, viewport: Rect, from previous: Double, to offset: Double) {
        guard let recording = notebook.meetingRecording, let position = chatContentActions.audioPosition,
            recording.path == position.source else { return }
        var follow = meetingFollow(in: pane, source: recording.path)
        let anchor = notebook.meetingTurn(atAudioTime: position.time).map {
            notebook.meetingScrollAnchor(for: $0, in: viewport)
        }
        follow.manualScroll(from: previous, to: offset, playhead: anchor)
        meetingFollows[pane] = (recording.path, follow)
        if pane == sessionPaneID, !follow.isFollowing { followSessionOutput = false }
    }

    func performMeetingPlayback(_ hit: HitRegion) {
        guard let target = PaneControlTarget.decode(hit.value),
            let pane = canvas.panes.leaves.first(where: { $0.id == target.paneID }),
            let notebook = canvas.notebook(for: pane), let recording = notebook.meetingRecording,
            renderer.frame.hits.contains(where: { $0.action == hit.action && $0.value == hit.value })
        else { return }
        switch hit.action {
        case .meetingSeek:
            guard let turn = notebook.meetingTurns.first(where: { $0.id == target.itemID }) else { return }
            canvas.activePane = pane.id
            chatContentActions.seekMeeting(recording.path, to: turn.start - recording.start, in: self)
        case .meetingFollow:
            guard notebook.rootID == target.itemID, chatContentActions.audioPosition?.source == recording.path else { return }
            var follow = meetingFollow(in: pane.id, source: recording.path)
            follow.snapBack()
            meetingFollows[pane.id] = (recording.path, follow)
            needsDisplay = true
        default: break
        }
    }

    private func meetingFollow(in pane: String, source: String) -> MeetingPlaybackFollow {
        guard let entry = meetingFollows[pane], entry.source == source else { return .init() }
        return entry.state
    }
}
