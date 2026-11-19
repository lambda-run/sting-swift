import StingAppKit
import AppKit
import StingProtocol
import StingRender

@MainActor
final class ResourceWindowController: SurfaceWindowController {
    private let store: WorkspaceStore
    private let resourceID: String
    private var offset = 0.0
    private var focusedControl: String?
    private var selectedView: ResourceViewKind = .automatic
    private let fullTextPreviews = FullTextPreviews()
    init(
        store: WorkspaceStore, id: String, copyText: ((String) -> Void)? = nil,
        openLink: ((URL) -> Void)? = nil, documentLoader: DocumentPreviewController.Loader? = nil,
        view: ResourceViewKind = .automatic
    ) throws {
        self.store = store
        resourceID = id
        selectedView = view
        try super.init(
            title: store.snapshot.node(id)?.title ?? "Resource", width: 760, height: 600,
            copyText: copyText, openLink: openLink, documentLoader: documentLoader)
        surface.keyAction = { [weak self] event in self?.navigate(event) ?? false }
        store.observe(self) { [weak self] in self?.invalidate() }
    }
    required init?(coder: NSCoder) { fatalError() }
    override func render(_ list: inout DisplayList, width: Double, height: Double) {
        let resource = store.index.node(resourceID)
        fullTextPreviews.update(
            resource.map { [($0, selectedView)] } ?? [], store: store
        ) { [weak self] in self?.invalidate() }
        guard let node = resource?.withFullPreviewText(fullTextPreviews.text[resourceID]) else {
            UIControls.emptyState(
                "Resource unavailable", detail: "This resource is no longer in the workspace.",
                icon: .artifact,
                in: Rect(0, 44, width, max(0, height - 44)), into: &list)
            return
        }
        let chart =
            (selectedView == .automatic ? ResourceViewKind.preferred(for: node) : selectedView)
            == .chart
        let svg =
            node.filePath.map { URL(fileURLWithPath: $0).pathExtension.lowercased() == "svg" }
            == true
        let owner = PaneControlTarget("detached", resourceID).encoded
        RendererRegistry().draw(
            node, snapshot: store.snapshot, in: Rect(0, 44, width, height - 44), scroll: offset,
            view: selectedView,
            previewLoading: fullTextPreviews.loading.contains(resourceID),
            owner: chart || svg ? owner : nil, preparedDocuments: surface.preparedDocuments,
            defersDocumentPreparation: true,
            contentFocused: focusedControl == HitAction.resourceText.rawValue + "|" + owner,
            into: &list)
        for hit in list.hits
        where UIDocumentControls.isNavigable(hit) && identity(hit) == focusedControl {
            UIDocumentControls.focus(hit, among: list.hits, into: &list)
        }
    }
    override func handle(_ hit: HitRegion) {
        if hit.action == .resourceText {
            guard window?.isVisible == true,
                hit.value == PaneControlTarget("detached", resourceID).encoded,
                let node = store.snapshot.node(resourceID),
                (selectedView == .automatic ? ResourceViewKind.preferred(for: node) : selectedView)
                    == .chart
                    || node.filePath.map({
                        URL(fileURLWithPath: $0).pathExtension.lowercased() == "svg"
                    }) == true
            else { return }
            var current = DisplayList(width: surface.bounds.width, height: surface.bounds.height)
            render(&current, width: current.width, height: current.height)
            guard
                current.hits.contains(where: { $0.action == .resourceText && $0.value == hit.value }
                )
            else { return }
            selectedView = .text
            offset = 0
            focusedControl = nil
            if node.filePath.map({ URL(fileURLWithPath: $0).pathExtension.lowercased() == "svg" })
                == true
            {
                Task {
                    await store.discover(resourceID, reportError: false)
                    invalidate()
                }
            }
            invalidate()
            return
        }
        if hit.action == .openMedia {
            surface.perform(hit)
        }
    }
    private func navigate(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty else {
            return false
        }
        var list = DisplayList(width: surface.bounds.width, height: surface.bounds.height)
        render(&list, width: list.width, height: list.height)
        surface.prepareImagePreviews(&list)
        let actions = UIDocumentControls.navigation(
            list.hits.filter {
                [
                    .resourceText, .imageRetry, .mediaRetry, .playAudio, .audioPlayback, .playVideo,
                    .seekAudio,
                ].contains($0.action) || UIDocumentControls.isNavigable($0)
            })
        guard !actions.isEmpty else { return false }
        if event.keyCode == 48 {
            let current = actions.firstIndex { identity($0) == focusedControl }
            let step = event.modifierFlags.contains(.shift) ? -1 : 1
            let next =
                current.map { ($0 + step + actions.count) % actions.count }
                ?? (step > 0 ? 0 : actions.count - 1)
            focusedControl = identity(actions[next])
            surface.focusedImage = actions[next].value
            invalidate()
            return true
        }
        if event.keyCode == 53, focusedControl != nil {
            focusedControl = nil
            surface.focusedImage = nil
            invalidate()
            return true
        }
        if let action = actions.first(where: { identity($0) == focusedControl }) {
            if action.action == .seekAudio, [123, 124, 115, 119].contains(event.keyCode) {
                let parts = action.value.split(separator: "\n", maxSplits: 1)
                if parts.count == 2, let progress = Double(parts[0]) {
                    let next =
                        event.keyCode == 115
                        ? 0
                        : (event.keyCode == 119
                            ? 1 : min(1, max(0, progress + (event.keyCode == 124 ? 0.05 : -0.05))))
                    surface.perform(HitRegion(action.rect, .seekAudio, "\(next)\n\(parts[1])"))
                    invalidate()
                    return true
                }
            }
            if event.keyCode == 36 || event.keyCode == 49 {
                surface.perform(action)
                invalidate()
                return true
            }
        }
        return false
    }
    private func identity(_ hit: HitRegion) -> String {
        if let id = hit.keyboardID { return id }
        return hit.action.rawValue + "|"
            + (hit.action == .seekAudio
                ? String(hit.value.split(separator: "\n", maxSplits: 1).last ?? "") : hit.value)
    }
    override func scroll(_ delta: Double) { offset = max(0, offset + delta) }
}
