import StingRender
import Foundation
import OneShotUI

public extension UILibrary {
    static func containerPortBodies(width: Double, scroll: Double = 0) -> [Int: Rect] {
        Dictionary(
            uniqueKeysWithValues: ([
                159, 160, 161, 165, 166, 168, 169, 170, 171, 172, 173, 174, 175, 176,
            ]).map { index in
                let r = card(index, width: width, scroll: scroll)
                return (index, Rect(r.x + 20, r.y, max(0, r.width - 40), r.height))
            })
    }
}

/// Reference-sized ownership keeps ten thousand tree nodes and retained panel
/// content out of the catalog's stack frames and isolates copied windows.
public struct UILibraryContainerPortsState: GalleryOwner {
    private final class Storage: @unchecked Sendable {
        var split: UILibrarySplitPanesState, tree: UILibraryVirtualTreeState,
            accordion: UILibraryComposableAccordionState
        var sidebar: UILibraryCollapsibleSidebarState, mobile: UILibraryMobileTabBarState
        var richText: UILibraryRichTextEditorState, mentions: UILibraryMentionsState,
            workflows: UILibraryWorkflowMachinesState
        var shortcuts = UILibraryShortcutSheetState(), settings = UILibrarySettingsPageState()
        var liveChat = UILibraryLiveChatState(), chat = UILibraryAssistantChatState(),
            composer = UILibraryAgentComposerState(), voice = UILibraryVoiceInputState()
        var viewport = Rect(0, 0, 0, 0)
        var mounted = true, available = false, lastTime = 0.0
        init() {
            split = UILibrarySplitPanesState()
            tree = UILibraryVirtualTreeState()
            accordion = UILibraryComposableAccordionState()
            sidebar = UILibraryCollapsibleSidebarState()
            mobile = UILibraryMobileTabBarState()
            richText = UILibraryRichTextEditorState()
            mentions = UILibraryMentionsState()
            workflows = UILibraryWorkflowMachinesState()
        }
        init(copying s: Storage) {
            split = s.split
            tree = s.tree
            accordion = s.accordion
            sidebar = s.sidebar
            mobile = s.mobile
            richText = s.richText
            mentions = s.mentions
            workflows = s.workflows
            shortcuts = s.shortcuts
            settings = s.settings
            liveChat = s.liveChat
            chat = s.chat
            composer = s.composer
            voice = s.voice
            viewport = s.viewport
            mounted = s.mounted
            available = s.available
            lastTime = s.lastTime
        }
    }
    private var storage = Storage()
    public init() {}
    private mutating func unique() {
        if !isKnownUniquelyReferenced(&storage) { storage = Storage(copying: storage) }
    }
    public var split: UILibrarySplitPanesState {
        get { storage.split }
        _modify {
            unique()
            yield &storage.split
        }
    }
    public var tree: UILibraryVirtualTreeState {
        get { storage.tree }
        _modify {
            unique()
            yield &storage.tree
        }
    }
    public var accordion: UILibraryComposableAccordionState {
        get { storage.accordion }
        _modify {
            unique()
            yield &storage.accordion
        }
    }
    public var sidebar: UILibraryCollapsibleSidebarState {
        get { storage.sidebar }
        _modify {
            unique()
            yield &storage.sidebar
        }
    }
    public var mobile: UILibraryMobileTabBarState {
        get { storage.mobile }
        _modify {
            unique()
            yield &storage.mobile
        }
    }
    public var richText: UILibraryRichTextEditorState {
        get { storage.richText }
        _modify {
            unique()
            yield &storage.richText
        }
    }
    public var mentions: UILibraryMentionsState {
        get { storage.mentions }
        _modify {
            unique()
            yield &storage.mentions
        }
    }
    public var workflows: UILibraryWorkflowMachinesState {
        get { storage.workflows }
        _modify {
            unique()
            yield &storage.workflows
        }
    }
    public var shortcuts: UILibraryShortcutSheetState {
        get { storage.shortcuts }
        _modify {
            unique()
            yield &storage.shortcuts
        }
    }
    public var settings: UILibrarySettingsPageState {
        get { storage.settings }
        _modify {
            unique()
            yield &storage.settings
        }
    }
    public var liveChat: UILibraryLiveChatState {
        get { storage.liveChat }
        _modify {
            unique()
            yield &storage.liveChat
        }
    }
    public var chat: UILibraryAssistantChatState {
        get { storage.chat }
        _modify {
            unique()
            yield &storage.chat
        }
    }
    public var composer: UILibraryAgentComposerState {
        get { storage.composer }
        _modify {
            unique()
            yield &storage.composer
        }
    }
    public var voice: UILibraryVoiceInputState {
        get { storage.voice }
        _modify {
            unique()
            yield &storage.voice
        }
    }
    public var aiFields: [UILibraryAIField] { liveChat.fields + chat.fields + composer.fields }
    public var aiOverlayPanels: [Rect] {
        liveChat.overlayPanels + chat.overlayPanels + composer.overlayPanels
    }
    public var isModal: Bool { storage.mounted && shortcuts.isModal }
    public var lastTime: Double {
        [
            storage.lastTime, richText.lastTime, mentions.lastTime, workflows.lastTime,
            settings.lastTime, shortcuts.lastTime, liveChat.lastTime, chat.lastTime,
            composer.lastTime, voice.lastTime,
        ].max() ?? 0
    }
    public var heights: [Int: Double] {
        [
            159: split.height, 160: tree.height, 161: accordion.height, 165: sidebar.height,
            166: mobile.height, 168: richText.height, 169: mentions.height, 170: workflows.height,
            171: shortcuts.height, 172: settings.height, 173: liveChat.height, 174: chat.height,
            175: composer.height, 176: voice.height,
        ]
    }
    public var isAnimating: Bool {
        storage.mounted
            && (split.isAnimating || tree.isAnimating || accordion.isAnimating
                || sidebar.isAnimating || mobile.isAnimating || richText.isAnimating
                || mentions.isAnimating || workflows.isAnimating || shortcuts.isAnimating
                || settings.isAnimating || liveChat.isAnimating || chat.isAnimating
                || composer.isAnimating || voice.isAnimating)
    }
    public var nextDeadline: Double? {
        storage.mounted
            ? [
                split.nextDeadline, tree.nextDeadline, accordion.nextDeadline, sidebar.nextDeadline,
                mobile.nextDeadline, richText.nextDeadline, mentions.nextDeadline,
                workflows.nextDeadline, shortcuts.nextDeadline, settings.nextDeadline,
                liveChat.nextDeadline, chat.nextDeadline, composer.nextDeadline, voice.nextDeadline,
            ].compactMap { $0 }.min() : nil
    }
    public var isCapturing: Bool { storage.mounted && split.isCapturing }
    public static func controlID(_ id: String) -> String {
        id.hasPrefix("slider:") ? String(id.dropFirst(7)) : id
    }
    public static func owns(_ id: String) -> Bool {
        let id = controlID(id)
        return id.hasPrefix("layout.split.") || id.hasPrefix("layout.big-tree.")
            || id.hasPrefix("data.accordion.parts.") || id.hasPrefix("nav.sidebar.")
            || id.hasPrefix("navigation.mobile.") || id.hasPrefix("forms.richtext.")
            || id.hasPrefix("forms.mentions.") || id.hasPrefix("diagrams.workflows.")
            || id.hasPrefix("data.shortcuts.") || id.hasPrefix("pages.settings.")
            || id.hasPrefix("ai.live-chat.") || id.hasPrefix("ai.chat.")
            || id.hasPrefix("ai.composer.") || id.hasPrefix("ai.voice.")
    }
    private func accepts(_ time: Double) -> Bool {
        storage.mounted && time.isFinite && time >= lastTime
    }
    public mutating func measure(_ context: GalleryMeasureContext) {
        let columnWidth = context.columnWidth, fullWidth = context.fullWidth,
            viewport = context.viewport, time = context.time, coarse = context.coarse
        guard accepts(time), columnWidth.isFinite, fullWidth.isFinite,
            (0...16384).contains(columnWidth), (0...16384).contains(fullWidth),
            viewport.width.isFinite, viewport.height.isFinite
        else { return }
        unique()
        _ = split.measure(width: fullWidth, viewportWidth: viewport.width, at: time, coarse: coarse)
        _ = tree.measure(
            width: columnWidth, viewportWidth: viewport.width, at: time, coarse: coarse)
        _ = accordion.measure(
            width: columnWidth, viewportWidth: viewport.width, at: time, coarse: coarse)
        _ = sidebar.measure(
            width: fullWidth, viewportWidth: viewport.width, at: time, coarse: coarse)
        _ = mobile.measure(
            width: columnWidth, viewportWidth: viewport.width, at: time, coarse: coarse)
        _ = richText.measure(
            width: fullWidth, viewportWidth: viewport.width, at: time, coarse: coarse)
        _ = mentions.measure(
            width: columnWidth, viewportWidth: viewport.width, at: time, coarse: coarse)
        _ = workflows.measure(
            width: fullWidth, viewportWidth: viewport.width, at: time, coarse: coarse)
        _ = shortcuts.measure(
            width: columnWidth, viewportWidth: viewport.width, at: time, coarse: coarse)
        _ = settings.measure(
            width: fullWidth, viewportWidth: viewport.width, at: time, coarse: coarse)
        _ = liveChat.measure(
            width: fullWidth, viewportWidth: viewport.width, at: time, coarse: coarse)
        _ = chat.measure(width: fullWidth, viewportWidth: viewport.width, at: time, coarse: coarse)
        _ = composer.measure(
            width: fullWidth, viewportWidth: viewport.width, at: time, coarse: coarse)
        _ = voice.measure(
            width: columnWidth, viewportWidth: viewport.width, at: time, coarse: coarse)
    }
    public mutating func prepare(_ context: GalleryPlacementContext) {
        let bodies = context.bodies, viewport = context.viewport,
            overlayViewport = context.overlayViewport, time = context.time,
            available = context.available, reducedMotion = context.reducedMotion,
            coarse = context.coarse
        guard accepts(time) else { return }
        unique()
        storage.lastTime = time
        storage.available = available
        storage.viewport = viewport
        if let r = bodies[171] {
            shortcuts.prepare(
                in: r, viewport: overlayViewport ?? viewport, at: time, available: available,
                reducedMotion: reducedMotion, coarse: coarse)
        }
        let contentAvailable = available && !shortcuts.isModal
        if let r = bodies[159] {
            split.prepare(
                in: r, viewport: viewport, at: time, available: contentAvailable,
                reducedMotion: reducedMotion, coarse: coarse)
        }
        if let r = bodies[160] {
            tree.prepare(
                in: r, viewport: viewport, at: time, available: contentAvailable,
                reducedMotion: reducedMotion, coarse: coarse)
        }
        if let r = bodies[161] {
            accordion.prepare(
                in: r, viewport: viewport, at: time, available: contentAvailable,
                reducedMotion: reducedMotion, coarse: coarse)
        }
        if let r = bodies[165] {
            sidebar.prepare(
                in: r, viewport: viewport, at: time, available: contentAvailable,
                reducedMotion: reducedMotion, coarse: coarse)
        }
        if let r = bodies[166] {
            mobile.prepare(
                in: r, viewport: viewport, at: time, available: contentAvailable,
                reducedMotion: reducedMotion, coarse: coarse)
        }
        if let r = bodies[168] {
            richText.prepare(
                in: r, viewport: viewport, at: time, available: contentAvailable,
                reducedMotion: reducedMotion, coarse: coarse)
        }
        if let r = bodies[169] {
            mentions.prepare(
                in: r, viewport: viewport, at: time, available: contentAvailable,
                reducedMotion: reducedMotion, coarse: coarse)
        }
        if let r = bodies[170] {
            workflows.prepare(
                in: r, viewport: viewport, at: time, available: contentAvailable,
                reducedMotion: reducedMotion, coarse: coarse)
        }
        if let r = bodies[172] {
            settings.prepare(
                in: r, viewport: viewport, at: time, available: contentAvailable,
                reducedMotion: reducedMotion, coarse: coarse)
        }
        if let r = bodies[173] {
            liveChat.prepare(
                in: r, viewport: viewport, at: time, available: contentAvailable,
                reducedMotion: reducedMotion, coarse: coarse)
        }
        if let r = bodies[174] {
            chat.prepare(
                in: r, viewport: viewport, at: time, available: contentAvailable,
                reducedMotion: reducedMotion, coarse: coarse)
        }
        if let r = bodies[175] {
            composer.prepare(
                in: r, viewport: viewport, at: time, available: contentAvailable,
                reducedMotion: reducedMotion, coarse: coarse)
        }
        if let r = bodies[176] {
            voice.prepare(
                in: r, viewport: viewport, at: time, available: contentAvailable,
                reducedMotion: reducedMotion, coarse: coarse)
        }
    }
    @discardableResult public mutating func activate(_ id: String, at time: Double) -> Bool {
        guard accepts(time), storage.available else { return false }
        let id = Self.controlID(id)
        if id.hasPrefix("data.shortcuts.") { return shortcuts.activate(id, at: time) }
        guard !isModal else { return false }
        if id.hasPrefix("ai.live-chat.") { return liveChat.activate(id, at: time) }
        if id.hasPrefix("ai.chat.") { return chat.activate(id, at: time) }
        if id.hasPrefix("ai.composer.") { return composer.activate(id, at: time) }
        if id.hasPrefix("ai.voice.") { return voice.activate(id, at: time) }
        if id.hasPrefix("pages.settings.") { return settings.activate(id, at: time) }
        if id.hasPrefix("layout.split.") { return split.activate(id, at: time) }
        if id.hasPrefix("layout.big-tree.") { return tree.activate(id, at: time) }
        if id.hasPrefix("data.accordion.parts.") { return accordion.activate(id, at: time) }
        if id.hasPrefix("nav.sidebar.") { return sidebar.activate(id, at: time) }
        if id.hasPrefix("navigation.mobile.") { return mobile.activate(id, at: time) }
        if id.hasPrefix("forms.richtext.") { return richText.activate(id, at: time) }
        if id.hasPrefix("forms.mentions.") { return mentions.activate(id, at: time) }
        if id.hasPrefix("diagrams.workflows.") { return workflows.activate(id, at: time) }
        return false
    }
    @discardableResult public mutating func activate(_ hit: HitRegion, at time: Double) -> Bool {
        guard accepts(time), storage.available else { return false }
        let id = Self.controlID(hit.keyboardID ?? hit.value)
        if isModal { return activate(id, at: time) }
        if id.hasPrefix("ai.composer."), hit.slider != nil, let value = Double(hit.value),
            value.isFinite
        {
            return composer.setSlider(id, value: value, at: time)
        }
        if id.hasPrefix("layout.split."), hit.slider != nil, let value = Double(hit.value),
            value.isFinite
        {
            return split.setDividerValue(value, for: id, at: time)
        }
        return activate(id, at: time)
    }
    @discardableResult public mutating func key(
        _ key: String, focused: String?, at time: Double, modifiers: UICompositeModifiers = [],
        isEditing: Bool = false, isComposing: Bool = false
    ) -> Bool {
        guard accepts(time), storage.available else { return false }
        if shortcuts.key(
            key, focused: focused, at: time, modifiers: modifiers, isEditing: isEditing,
            isComposing: isComposing)
        {
            return true
        }
        guard !isModal else { return false }
        if !liveChat.overlayPanels.isEmpty,
            liveChat.key(
                key, focused: focused, at: time, modifiers: modifiers, isEditing: isEditing,
                isComposing: isComposing)
        {
            return true
        }
        if !chat.overlayPanels.isEmpty,
            chat.key(
                key, focused: focused, at: time, modifiers: modifiers, isEditing: isEditing,
                isComposing: isComposing)
        {
            return true
        }
        if !composer.overlayPanels.isEmpty,
            composer.key(
                key, focused: focused, at: time, modifiers: modifiers, isEditing: isEditing,
                isComposing: isComposing)
        {
            return true
        }
        if focused?.hasPrefix("ai.live-chat.") == true {
            return liveChat.key(
                key, focused: focused, at: time, modifiers: modifiers, isEditing: isEditing,
                isComposing: isComposing)
        }
        if focused?.hasPrefix("ai.chat.") == true {
            return chat.key(
                key, focused: focused, at: time, modifiers: modifiers, isEditing: isEditing,
                isComposing: isComposing)
        }
        if focused.map(Self.controlID)?.hasPrefix("ai.composer.") == true {
            return composer.key(
                key, focused: focused, at: time, modifiers: modifiers, isEditing: isEditing,
                isComposing: isComposing)
        }
        if focused?.hasPrefix("ai.voice.") == true {
            return voice.key(
                key, focused: focused, at: time, modifiers: modifiers, isEditing: isEditing,
                isComposing: isComposing)
        }
        if focused?.hasPrefix("pages.settings.") == true {
            return settings.key(
                key, focused: focused, at: time, modifiers: modifiers, isEditing: isEditing,
                isComposing: isComposing)
        }
        if key == "[" {
            return sidebar.key(
                key, focused: focused, at: time, modifiers: modifiers, isEditing: isEditing,
                isComposing: isComposing)
        }
        guard let id = focused else { return false }
        if id.hasPrefix("forms.richtext.") {
            return richText.key(
                key, focused: id, at: time, modifiers: modifiers, isEditing: isEditing,
                isComposing: isComposing)
        }
        if id.hasPrefix("forms.mentions."),
            modifiers.intersection([.command, .control, .option]).isEmpty
        {
            return mentions.key(
                key, focused: id, at: time, shift: modifiers.contains(.shift),
                isComposing: isComposing)
        }
        if id.hasPrefix("diagrams.workflows.") {
            return workflows.key(
                key, focused: id, at: time, modifiers: modifiers, isEditing: isEditing,
                isComposing: isComposing)
        }
        if id.hasPrefix("nav.sidebar.") {
            return sidebar.key(
                key, focused: id, at: time, modifiers: modifiers, isEditing: isEditing,
                isComposing: isComposing)
        }
        if id.hasPrefix("navigation.mobile.") {
            return mobile.key(
                key, focused: id, at: time, modifiers: modifiers, isEditing: isEditing,
                isComposing: isComposing)
        }
        if id.hasPrefix("layout.split.") {
            return split.key(
                key, focused: id, at: time, modifiers: modifiers, isEditing: isEditing,
                isComposing: isComposing)
        }
        if id.hasPrefix("layout.big-tree.") {
            return tree.key(key, focused: id, at: time, modifiers: modifiers)
        }
        if id.hasPrefix("data.accordion.parts.") {
            return accordion.key(
                key, focused: id, at: time, modifiers: modifiers, isEditing: isEditing,
                isComposing: isComposing)
        }
        return false
    }
    public mutating func focus(_ id: String?, at time: Double) {
        guard accepts(time) else { return }
        liveChat.focus(id?.hasPrefix("ai.live-chat.") == true ? id : nil, at: time)
        chat.focus(id?.hasPrefix("ai.chat.") == true ? id : nil, at: time)
        composer.focus(
            id.map(Self.controlID)?.hasPrefix("ai.composer.") == true ? id : nil, at: time)
        voice.focus(id?.hasPrefix("ai.voice.") == true ? id : nil, at: time)
        shortcuts.focus(id?.hasPrefix("data.shortcuts.") == true ? id : nil, at: time)
        settings.focus(id?.hasPrefix("pages.settings.") == true ? id : nil, at: time)
        split.focus(id?.hasPrefix("layout.split.") == true ? id : nil, at: time)
        tree.focus(id?.hasPrefix("layout.big-tree.") == true ? id : nil, at: time)
        accordion.focus(id?.hasPrefix("data.accordion.parts.") == true ? id : nil, at: time)
        sidebar.focus(id?.hasPrefix("nav.sidebar.") == true ? id : nil, at: time)
        mobile.focus(id?.hasPrefix("navigation.mobile.") == true ? id : nil, at: time)
        workflows.focus(id?.hasPrefix("diagrams.workflows.") == true ? id : nil, at: time)
    }
    public func navigationCandidates(_ hits: [HitRegion]) -> [HitRegion] {
        let treeIDs = Set(tree.navigationCandidates(hits: hits).map(\.value))
        let accordionIDs = Set(accordion.navigationCandidates(hits: hits).map(\.value))
        let splitIDs = Set(split.navigationCandidates(hits: hits).map(\.value))
        let composerIDs = Set(
            composer.navigationCandidates(hits: hits).map { $0.keyboardID ?? $0.value })
        let liveIDs = Set(liveChat.navigationCandidates(hits: hits).map(\.value))
        let chatIDs = Set(chat.navigationCandidates(hits: hits).map(\.value))
        return settings.navigationCandidates(hits: richText.navigationCandidates(hits: hits)).filter
        { hit in
            if Self.controlID(hit.keyboardID ?? hit.value).hasPrefix("ai.composer.") {
                return composerIDs.contains(hit.keyboardID ?? hit.value)
            }
            if hit.value.hasPrefix("ai.live-chat.") { return liveIDs.contains(hit.value) }
            if hit.value.hasPrefix("ai.chat.") { return chatIDs.contains(hit.value) }
            if hit.value.hasPrefix("layout.big-tree.") { return treeIDs.contains(hit.value) }
            if hit.value.hasPrefix("data.accordion.parts.") {
                return accordionIDs.contains(hit.value)
            }
            if hit.value.hasPrefix("layout.split.") { return splitIDs.contains(hit.value) }
            return true
        }.map { hit in
            // Navigation copies retain a selected virtual row as a Tab anchor
            // even when wheel scrolling moved it offscreen. The original hits
            // keep their real row/AX-only semantics for pointer and OS access.
            guard hit.accessibility.role == .row, Self.owns(hit.value) else { return hit }
            var anchor = hit
            anchor.accessibility.role = .button
            anchor.accessibility.only = false
            return anchor
        }
    }
    public mutating func cancel(at time: Double) {
        guard accepts(time) else { return }
        split.cancel(at: time)
    }
    public mutating func unmount(at time: Double) {
        guard accepts(time) else { return }
        split.unmount(at: time)
        tree.unmount(at: time)
        accordion.unmount(at: time)
        sidebar.unmount(at: time)
        mobile.unmount(at: time)
        richText.unmount(at: time)
        mentions.unmount(at: time)
        workflows.unmount(at: time)
        shortcuts.unmount(at: time)
        settings.unmount(at: time)
        liveChat.unmount(at: time)
        chat.unmount(at: time)
        composer.unmount(at: time)
        voice.unmount(at: time)
        unique()
        storage.mounted = false
        storage.available = false
        storage.lastTime = time
    }
    public func drawOverlays(
        nativeInputs: Set<String> = [], focused: String? = nil, hovered: String? = nil,
        into list: inout DisplayList
    ) {
        guard storage.mounted else { return }
        sidebar.drawOverlays(into: &list)
        settings.drawOverlays(
            viewport: storage.viewport, nativeInputs: nativeInputs, focused: focused,
            hovered: hovered, into: &list)
        richText.drawOverlays(
            nativeInputs: nativeInputs, focused: focused, hovered: hovered, into: &list)
        mentions.drawOverlays(
            nativeInputs: nativeInputs, focused: focused, hovered: hovered, into: &list)
        liveChat.drawOverlays(
            viewport: storage.viewport, nativeInputs: nativeInputs, focused: focused,
            hovered: hovered, into: &list)
        chat.drawOverlays(
            viewport: storage.viewport, nativeInputs: nativeInputs, focused: focused,
            hovered: hovered, into: &list)
        composer.drawOverlays(
            viewport: storage.viewport, focused: focused, hovered: hovered,
            nativeInputs: nativeInputs, into: &list)
    }
    public func draw(
        _ index: Int, in body: Rect, nativeInputs: Set<String> = [], focused: String? = nil,
        hovered: String? = nil, into list: inout DisplayList
    ) {
        guard storage.mounted else { return }
        switch index {
        case 159: split.draw(in: body, focused: focused, hovered: hovered, into: &list)
        case 160: tree.draw(in: body, focused: focused, hovered: hovered, into: &list)
        case 161: accordion.draw(in: body, focused: focused, hovered: hovered, into: &list)
        case 165: sidebar.draw(in: body, focused: focused, hovered: hovered, into: &list)
        case 166: mobile.draw(in: body, focused: focused, hovered: hovered, into: &list)
        case 168:
            richText.draw(
                in: body, nativeInputs: nativeInputs, focused: focused, hovered: hovered,
                into: &list)
        case 169:
            mentions.draw(
                in: body, nativeInputs: nativeInputs, focused: focused, hovered: hovered,
                into: &list)
        case 170: workflows.draw(in: body, focused: focused, hovered: hovered, into: &list)
        case 171: shortcuts.draw(in: body, focused: focused, hovered: hovered, into: &list)
        case 172:
            settings.draw(
                in: body, nativeInputs: nativeInputs, focused: focused, hovered: hovered,
                into: &list)
        case 173:
            liveChat.draw(
                in: body, nativeInputs: nativeInputs, focused: focused, hovered: hovered,
                into: &list)
        case 174:
            chat.draw(
                in: body, nativeInputs: nativeInputs, focused: focused, hovered: hovered,
                into: &list)
        case 175:
            composer.draw(
                in: body, focused: focused, hovered: hovered, nativeInputs: nativeInputs,
                into: &list)
        case 176:
            voice.draw(
                in: body, nativeInputs: nativeInputs, focused: focused, hovered: hovered,
                into: &list)
        default: break
        }
    }
}
