import StingAppKit
import AppKit
import StingProtocol

/// Workspace activity and the inbox, available while another app is in front.
@MainActor
final class MenuBarController: NSObject {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    var onOpen: ((NSStatusBarButton) -> Void)?

    override init() {
        super.init()
        item.autosaveName = "StingNotifications"
        guard let button = item.button else { return }
        let image =
            Bundle.main.url(forResource: "StingAvatar", withExtension: "png")
            .flatMap(NSImage.init(contentsOf:))
            ?? NSImage(systemSymbolName: "bolt", accessibilityDescription: "Sting")
        // The source mark includes transparent margins; a larger image box
        // brings its visible feather closer to neighboring menu-bar symbols.
        image?.size = NSSize(width: 26, height: 26)
        image?.isTemplate = true
        button.image = image
        button.imageScaling = .scaleProportionallyDown
        button.imagePosition = .imageLeading
        button.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        button.target = self
        button.action = #selector(open(_:))
        update(.unread(0))
    }

    func update(_ badge: NotificationBadge) {
        guard let button = item.button else { return }
        button.title = badge.count > 0 ? " " + badge.text : ""
        let label = "Sting overview · " + badge.label
        button.toolTip = label
        button.setAccessibilityLabel(label)
    }

    @objc private func open(_ sender: NSStatusBarButton) { onOpen?(sender) }
}
