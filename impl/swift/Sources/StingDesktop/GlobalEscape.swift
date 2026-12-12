import Carbon

/// One OS hotkey, with a stack of visible surfaces. Escape goes only to the top surface.
@MainActor
private final class EscapeRouter {
    static let shared = EscapeRouter()
    private struct WeakOwner { weak var value: GlobalEscape? }
    private var owners: [WeakOwner] = []
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    init() {
        var event = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, _, _ in
                Task { @MainActor in EscapeRouter.shared.owners.compactMap(\.value).last?.pressed?()
                }
                return noErr
            }, 1, &event, nil, &handler)
    }
    func enable(_ owner: GlobalEscape) {
        owners.removeAll { $0.value == nil || $0.value === owner }
        owners.append(WeakOwner(value: owner))
        if hotKey == nil {
            var result: EventHotKeyRef?
            RegisterEventHotKey(
                UInt32(kVK_Escape), 0, EventHotKeyID(signature: 0x53544E47, id: 1),
                GetApplicationEventTarget(), 0, &result)
            hotKey = result
        }
    }
    func disable(_ owner: GlobalEscape) {
        owners.removeAll { $0.value == nil || $0.value === owner }
        if owners.isEmpty, let hotKey {
            UnregisterEventHotKey(hotKey)
            self.hotKey = nil
        }
    }
}
@MainActor
final class GlobalEscape {
    var pressed: (() -> Void)?
    func enable() { EscapeRouter.shared.enable(self) }
    func disable() { EscapeRouter.shared.disable(self) }
    isolated deinit { EscapeRouter.shared.disable(self) }
}
