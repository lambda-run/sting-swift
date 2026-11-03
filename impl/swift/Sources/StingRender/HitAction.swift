/// Closed vocabulary shared by display-list producers and input handlers.
public enum HitAction: String, Codable, CaseIterable, Sendable {
    case sort
    case select
    case expand
    case focusPane
    case closePane
    case composer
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
    case mention
    case attach
    case detach
    case route
    case model
    case approval
    case effort
    case speed
    case connection
    case `protocol`
    case models
    case signin
    case claude
    case choose
    case load
    case readAll
    case dismiss
    case choice
    case microphoneSettings = "microphone.settings"
    case microphoneInput = "microphone.input"
    case microphoneRequest = "microphone.request"
}
