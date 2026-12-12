import AppKit
import StingAppKit
import StingProtocol
import StingRender
import WebKit

@MainActor
private final class HTMLFilePreview: NSViewController, WKNavigationDelegate {
    private var initialURL: URL?
    private var awaitingLoad = true

    init(source: String?, file: URL?) {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        let web = WKWebView(frame: .zero, configuration: configuration)
        super.init(nibName: nil, bundle: nil)
        view = web
        web.navigationDelegate = self
        if let file, source == nil {
            initialURL = file
            web.loadFileURL(file, allowingReadAccessTo: file.deletingLastPathComponent())
        } else {
            let base = file?.deletingLastPathComponent()
            initialURL = base
            web.loadHTMLString(source ?? "", baseURL: base)
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
        let url = navigationAction.request.url
        let initial = awaitingLoad && navigationAction.navigationType == .other
            && navigationAction.targetFrame?.isMainFrame == true
            && (url == initialURL || url?.absoluteString == "about:blank" || url?.scheme == "applewebdata")
        if initial { awaitingLoad = false }
        decisionHandler(initial ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
        withError error: Error) {
        guard (error as NSError).code != NSURLErrorCancelled else { return }
        view = NSTextField(wrappingLabelWithString: error.localizedDescription)
    }
}

@MainActor
final class MarkupPreviewPopover: NSPopover, NSPopoverDelegate {
    func present(_ format: MarkupFileFormat, node: ResourceNode, draft: String?, at target: Rect,
        in parent: NSView) throws {
        if isShown { close() }
        let size = NSSize(width: min(760, max(320, parent.bounds.width - 40)),
            height: min(540, max(200, parent.bounds.height - 80)))
        let controller: NSViewController
        switch format {
        case .html:
            let file = node.remoteFileSource == nil ? node.filePath.map { URL(fileURLWithPath: $0) } : nil
            if file == nil, draft == nil, case .artifact = node.content {
                throw WorkspaceError.htmlSourceUnavailable
            }
            controller = HTMLFilePreview(source: draft ?? (file == nil ? node.content.text : nil), file: file)
        case .markdown:
            let source = draft ?? node.content.text
            let surface = try SurfaceCanvas(width: size.width, height: size.height)
            let id = node.id
            surface.headerDragHeight = 0
            var scroll = 0.0
            surface.compose = { [weak surface] width, height in
                var list = DisplayList(width: width, height: height)
                let rect = Rect(0, 0, width, height)
                list.fill(rect, .background)
                UIDocumentPreview.draw(source, resourceID: id, prepared: surface?.preparedDocuments[id],
                    defersPreparation: true, in: rect, scroll: scroll, into: &list)
                surface?.prepareImagePreviews(&list)
                return list
            }
            surface.pixelScrollAction = { [weak surface] delta in
                guard let surface else { return }
                let width = min(820, surface.bounds.width)
                let height = surface.preparedDocuments[id]?.height
                    ?? MarkdownRenderer.height(markdown: source, width: width)
                scroll = min(max(0, height - surface.bounds.height), max(0, scroll + delta))
            }
            controller = NSViewController()
            controller.view = surface
        }
        delegate = self
        behavior = .transient
        contentViewController = controller
        contentSize = size
        let anchor = NSRect(x: target.x, y: target.y, width: target.width, height: target.height)
        show(relativeTo: anchor, of: parent, preferredEdge: .maxY)
    }

    func popoverDidClose(_ notification: Notification) { contentViewController = nil }
}

extension MetalWorkspaceView {
    func showMarkupPreview(_ hit: HitRegion) {
        guard let owner = PaneControlTarget.decode(hit.value),
            let pane = canvas.panes.leaves.first(where: { $0.id == owner.paneID && $0.resourceID == owner.itemID }),
            let node = store.index.node(owner.itemID), let format = node.markupFormat,
            canvas.hexEditing[pane.id] == nil, canvas.tubeInspection?.paneID != pane.id else { return }

        canvas.activePane = pane.id
        lastPreviewedResourceID = node.id
        store.selectedID = node.id
        let editor = documentEditor.flatMap {
            $0.paneID == pane.id && $0.document.resourceID == node.id ? $0 : nil
        }
        if format == .markdown, editor == nil {
            let rendered = format.isRendered(in: pane.view)
            canvas.panes = canvas.panes.displaying(pane.id, as: rendered ? .text : .markdown)
            canvas.paneScroll[pane.id] = 0
            textSelection.clear()
            rememberPaneLayout()
            needsDisplay = true
            return
        }
        if let editor, !canvas.normalMode { editor.focus(in: self) }
        do {
            try markupPopover.present(format, node: node, draft: editor?.previewText, at: hit.rect, in: self)
        } catch { store.error = error.localizedDescription }
    }
}
