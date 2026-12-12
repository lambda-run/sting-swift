import OneShotUI

/// Closed vocabulary shared by display-list producers and input handlers.
public enum HitAction: String, Codable, CaseIterable, Sendable, UIControlAction {
    case disclosureToggle = "disclosure.toggle"
    case adjustSlider = "input.slider.adjust"
    case editSecret = "input.secret.edit"
    case toggleSecret = "input.secret.toggle"
    case colorSwatch = "input.color.swatch"
    case editColor = "input.color.edit"
    case browseFiles = "input.files.browse"
    case removeFile = "input.files.remove"
    case retryFile = "input.files.retry"
    case calendarDay = "input.calendar.day"
    case calendarControl = "input.calendar.control"
    case editCode = "input.code.edit"
    case editTags = "input.tags.edit"
    case removeTag = "input.tags.remove"
    case removeSelection = "input.selection.remove"
    case sort
    case clearResourceSearch = "resource.search.clear"
    case resourceSort = "resource.sort"
    case resourceSortDirection = "resource.sort.direction"
    case inspectorUp = "inspector.up"
    case inspectorDown = "inspector.down"
    case openViewsSearch = "openViews.search"
    case openViewsClear = "openViews.clear"
    case browseResources = "resource.browse"
    case select
    case breadcrumb
    case transcriptLine = "transcript.line"
    case expand
    case focusPane
    case closePane
    case ungroupPane = "pane.group.ungroup"
    case tabSelect, tabClose, tabKeep, tabPlacement, paneNavigationMode
    case tabList
    case composer
    case responseCompose = "response.compose"
    case markupPreview = "resource.markupPreview"
    case resourceEdit = "resource.edit"
    case composerHistory = "composer.history"
    case composerDestination = "composer.destination"
    case followOutput = "session.followOutput"
    case chatPinToggle = "chat.pin.toggle"
    case chatPinSelect = "chat.pin.select"
    case chatOutputOpen = "chat.output.open"
    case messageRunInfo = "message.run.info"
    case messageRunClose = "message.run.close"
    case messageRunSurface = "message.run.surface"
    case navigationMode = "navigation.mode"
    case tubeStation = "tube.station"
    case tubeMessage = "tube.message"
    case tubeRoute = "tube.route"
    case tubeZoomIn = "tube.zoomIn"
    case tubeZoomOut = "tube.zoomOut"
    case tubeFit = "tube.fit"
    case tubeNewAgent = "tube.newAgent"
    case tubeOpenResource = "tube.openResource"
    case taskSelect = "task.select"
    case taskList = "task.list"
    case taskOverview = "task.overview"
    case taskTraceToggle = "task.traceToggle"
    case taskTracePanel = "task.tracePanel"
    case split
    case splitDown
    case `new`
    case nav
    case settings
    case palette
    case notifications
    case attention
    case inscription
    case windowDrag = "window.drag"
    case windowClose = "window.close"
    case windowMinimize = "window.minimize"
    case windowZoom = "window.zoom"
    case hexSelect = "hex.select"
    case sessionCompose = "session.compose"
    case editorSave = "editor.save"
    case editorDone = "editor.done"
    case editorCopy = "editor.copy"
    case mediaRetry = "media.retry"
    case imageRetry = "image.retry"
    case svgPresentation = "svg.presentation"
    case previewNavigation = "preview.navigation"
    case resourceRetry = "resource.retry"
    case resourceText = "resource.text"
    case resourceCSVTable = "resource.csv.table"
    case csvColumnMenu = "csv.column.menu"
    case activityGroup = "activity.group"
    case activityFailure = "activity.failure"
    case activityItem = "activity.item"
    case activityGraph = "activity.graph"
    case actionRaw = "action.raw"
    case actionResource = "action.resource"
    case apply
    case cancel
    case reset
    case connections
    case json
    case use
    case auto
    case toggle
    case up
    case down
    case run
    case close
    case send
    case queueMessage, queueList, queueAuto
    case meetingRenameSpeaker = "meeting.renameSpeaker"
    case meetingRecording = "meeting.recording"
    case meetingOpenTranscript = "meeting.openTranscript"
    case meetingSeek = "meeting.seek"
    case meetingFollow = "meeting.follow"
    case audioPlayback = "audio.playback"
    case copyText = "text.copy"
    case openLink = "link.open"
    case playVideo = "video.play"
    case playAudio = "audio.playSource"
    case seekAudio = "audio.seek"
    case openMedia = "media.open"
    case mention
    case attach
    case detach
    case route
    case model
    case approval
    case blur
    case paneDrag = "pane.drag"
    case backdropRefreshRate = "backdrop.refreshRate"
    case backdropAccess = "backdrop.access"
    case opacity
    case executionStatus = "execution.status"
    case feedbackStatus = "feedback.status"
    case dismissComposerFeedback = "composer.feedback.dismiss"
    case effort
    case speed
    case connection
    case authentication = "connection.authentication"
    case `protocol`
    case models
    case signin
    case chatGPTUsage = "chatgpt.usage"
    case testConnection = "connection.test"
    case claude
    case choose
    case load
    case readAll
    case noticeBack, noticeWorkspace, noticeApprove, noticeDecline
    case dismiss
    case choice
    case microphoneSettings = "microphone.settings"
    case microphoneInput = "microphone.input"
    case microphoneRequest = "microphone.request"
    case microphoneRetry = "microphone.retry"
    case choosePhoneCountry = "phone.country"
    case editPhone = "phone.edit"
    case chooseCurrency = "currency.choose"
    case editCurrency = "currency.edit"
    case accessibilitySettings = "accessibility.settings"
    case accessibilityCheck = "accessibility.check"
}
