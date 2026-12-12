import StingAppKit
import AppKit
import OneShotUI
import OneShotUIAppKit
import QuartzCore
import StingProtocol
import StingRender
import OneShotUICatalogSupport

extension UILibraryWindow {
    func configureHierarchyInputs() {
        for (id, label, placeholder) in [
            ("hierarchy.files.search", "Search files", "Search files…"),
            ("hierarchy.json.search", "Filter JSON keys", "Filter keys…"),
            ("hierarchy.rename", "Rename file", "Name"),
        ] {
            let input = NativeTextInput(in: surface, id: id, label: label, placeholder: placeholder)
            hierarchyInputs[id] = input
            input.changed = { [weak self, weak input] in
                guard let self, let input, id != "hierarchy.rename" else { return }
                let text = input.text
                let json = id == "hierarchy.json.search"
                if json {
                    self.state.jsonTree.search(text, filter: false)
                } else {
                    self.state.fileTree.search(text, filter: true)
                }
                self.revealHierarchy(json)
                self.invalidate()
            }
            input.focusChanged = { [weak self] focused in
                guard let self else { return }
                if !focused, id == "hierarchy.rename" {
                    self.finishHierarchyRename(commit: true)
                    return
                }
                if focused {
                    self.state.focusedValue = id
                } else if self.state.focusedValue == id {
                    self.state.focusedValue = nil
                }
                self.invalidate()
            }
            input.command = { [weak self, weak input] selector in
                guard let self, let input,
                    (input.field.currentEditor() as? NSTextView)?.hasMarkedText() != true
                else {
                    return false
                }
                if id == "hierarchy.rename" {
                    if selector == #selector(NSResponder.cancelOperation(_:)) {
                        self.finishHierarchyRename(commit: false)
                        return true
                    }
                    if selector == #selector(NSResponder.insertNewline(_:)) {
                        self.finishHierarchyRename(commit: true)
                        return true
                    }
                } else if selector == #selector(NSResponder.insertNewline(_:))
                    || selector == #selector(NSResponder.moveDown(_:))
                {
                    self.state.focusedValue =
                        id == "hierarchy.json.search" ? "hierarchy.json" : "hierarchy.files"
                    self.window?.makeFirstResponder(self.surface)
                    self.invalidate()
                    return true
                }
                if selector == #selector(NSResponder.insertTab(_:))
                    || selector == #selector(NSResponder.insertBacktab(_:))
                {
                    if id == "hierarchy.rename" {
                        self.finishHierarchyRename(commit: true)
                    } else {
                        self.window?.makeFirstResponder(self.surface)
                        self.state.focusedValue = id
                    }
                    self.moveFocus(backward: selector == #selector(NSResponder.insertBacktab(_:)))
                    return true
                }
                return false
            }
        }
    }
    func placeHierarchyInputs(
        _ presentation: UILibraryPresentation, width: Double, height: Double
    ) {
        func visible(_ r: Rect) -> Bool {
            !closed && !state.drawerOpen && !drawerPresented && r.y >= UILibrary.contentTop - 8
                && r.y + r.height <= height
        }
        for json in [false, true] {
            let toolbar = UILibrary.hierarchyToolbar(json, width: width, scroll: offset)
            let rect = Rect(toolbar.x + 30, toolbar.y + 8, toolbar.width - (json ? 174 : 60), 20)
            hierarchyInputs[json ? "hierarchy.json.search" : "hierarchy.files.search"]?.place(
                rect, font: 13, ink: playgroundAppearance.theme.resolve(.text), hidden: !visible(toolbar))
        }
        var rect = Rect(0, 0, 1, 20)
        var shown = false
        if let id = state.hierarchyEditing,
            let row = UIHierarchyView.rows(state.fileTree, progress: presentation.fileTreeProgress)
                .first(where: {
                    !$0.closing && state.fileTree.document.entries[$0.index].id == id
                })
        {
            let body = UILibrary.hierarchyViewport(false, width: width, scroll: offset)
            let entry = state.fileTree.document.entries[row.index]
            let indent = min(Double(entry.depth) * 16, max(0, body.width - 136))
            let box = Rect(body.x, body.y + row.y - state.fileTreeScroll, body.width, row.height)
            rect = Rect(body.x + 48 + indent, box.y + 6, max(20, body.width - indent - 116), 20)
            shown = visible(box) && body.contains(box) && row.opacity >= 0.999
        }
        if !shown, state.hierarchyEditing != nil {
            finishHierarchyRename(commit: true, focus: false)
        }
        hierarchyInputs["hierarchy.rename"]?.place(rect, font: 13, ink: playgroundAppearance.theme.resolve(.text), hidden: !shown)
        if shown, renameNeedsFocus {
            renameNeedsFocus = false
            DispatchQueue.main.async { [weak self] in
                guard let self, self.state.hierarchyEditing != nil, !self.closed,
                    let input = self.hierarchyInputs["hierarchy.rename"]
                else { return }
                input.focus()
                let text = input.text as NSString
                let dot = text.range(of: ".", options: .backwards)
                (input.field.currentEditor() as? NSTextView)?.setSelectedRange(
                    NSRange(
                        location: 0,
                        length: dot.location != NSNotFound && dot.location > 0
                            ? dot.location : text.length
                    ))
            }
        }
    }
    func revealHierarchy(_ json: Bool) {
        let body = UILibrary.hierarchyViewport(json, width: surface.bounds.width, scroll: offset)
        if json {
            state.jsonTreeScroll = UIHierarchyView.reveal(
                state.jsonTree.selected, state: state.jsonTree, height: body.height,
                scroll: state.jsonTreeScroll,
                json: true)
        } else {
            state.fileTreeScroll = UIHierarchyView.reveal(
                state.fileTree.selected, state: state.fileTree, height: body.height,
                scroll: state.fileTreeScroll)
        }
    }
    func scrollRemainder(_ delta: Double) { if delta != 0 { scroll(delta) } }
    func scrollHierarchy(_ delta: Double, at point: CGPoint) -> Bool {
        for json in [false, true] {
            let body = UILibrary.hierarchyViewport(
                json, width: surface.bounds.width, scroll: offset)
            if body.contains(point.x, point.y) {
                let model = json ? state.jsonTree : state.fileTree
                let total = UIHierarchyView.height(model, json: json)
                let next = UIScrollTransfer(
                    delta: delta, offset: json ? state.jsonTreeScroll : state.fileTreeScroll,
                    maximum: total - body.height)
                if json {
                    state.jsonTreeScroll = next.offset
                } else {
                    state.fileTreeScroll = next.offset
                }
                scrollRemainder(next.remainder)
                invalidate()
                return true
            }
        }
        return false
    }
    func beginHierarchyRename(_ id: String) {
        guard let index = state.fileTree.document.indices[id] else { return }
        state.fileTree.select(id)
        state.hierarchyEditing = id
        hierarchyInputs["hierarchy.rename"]?.synchronize(
            state.fileTree.label(state.fileTree.document.entries[index]))
        renameNeedsFocus = true
        revealHierarchy(false)
        invalidate()
    }
    func finishHierarchyRename(commit: Bool, focus: Bool = true) {
        guard let id = state.hierarchyEditing else { return }
        state.hierarchyEditing = nil
        renameNeedsFocus = false
        if commit, let input = hierarchyInputs["hierarchy.rename"],
            state.fileTree.rename(id, to: input.text)
        {
            state.hierarchyStatus =
                "Renamed to \(input.text.trimmingCharacters(in:.whitespacesAndNewlines))."
        }
        if focus {
            window?.makeFirstResponder(surface)
            state.focusedValue = "hierarchy.files"
        }
        invalidate()
    }
    func copyHierarchyPath(_ id: String) {
        guard let i = state.jsonTree.document.indices[id],
            let path = state.jsonTree.document.entries[i].path,
            !path.isEmpty
        else { return }
        state.jsonPathStatus =
            hierarchyCopy(path) ? "Copied \(path)" : "Couldn’t copy path. Try again."
    }
    func handleHierarchy(_ value: String) {
        let json = value.hasPrefix("hierarchy.json")
        let base = json ? "hierarchy.json" : "hierarchy.files"
        if value == base + ".search" {
            hierarchyInputs[value]?.focus()
            return
        }
        if value == base + ".clear" {
            hierarchyInputs[base + ".search"]?.synchronize("")
            if json {
                state.jsonTree.search("", filter: false)
            } else {
                state.fileTree.search("", filter: true)
            }
        } else if value == "hierarchy.json.all" {
            state.jsonTree.expandAll(state.jsonTree.expanded.filter { !$0.isEmpty }.isEmpty)
        } else if value.hasPrefix(base + ".toggle.") {
            let id = String(value.dropFirst((base + ".toggle.").count))
            if json { state.jsonTree.toggle(id) } else { state.fileTree.toggle(id) }
        } else if value.hasPrefix(base + ".row.") {
            let id = String(value.dropFirst((base + ".row.").count))
            if json {
                state.jsonTree.select(id)
                copyHierarchyPath(id)
            } else {
                state.fileTree.select(id)
                if let i = state.fileTree.document.indices[id],
                    state.fileTree.document.entries[i].folder
                {
                    state.fileTree.toggle(id)
                }
            }
        }
        state.focusedValue = base
        window?.makeFirstResponder(surface)
        revealHierarchy(json)
        invalidate()
    }
    func navigateHierarchy(_ event: NSEvent) -> Bool {
        guard let focus = state.focusedValue, ["hierarchy.files", "hierarchy.json"].contains(focus)
        else {
            return false
        }
        let json = focus == "hierarchy.json"
        if event.keyCode == 53 { return true }
        if json, event.keyCode == 8, event.modifierFlags.contains(.command) {
            if let id = state.jsonTree.selected {
                copyHierarchyPath(id)
                invalidate()
            }
            return true
        }
        guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty else {
            return false
        }
        if !json, event.keyCode == 120 {
            if let id = state.fileTree.selected { beginHierarchyRename(id) }
            return true
        }
        let keys: [UInt16: UIHierarchyKey] = [
            126: .up, 125: .down, 123: .left, 124: .right, 115: .home, 119: .end, 116: .pageUp,
            121: .pageDown,
            36: .activate, 76: .activate,
        ]
        guard let key = keys[event.keyCode] else { return false }
        if json {
            if key == .activate, let id = state.jsonTree.selected {
                copyHierarchyPath(id)
            } else {
                state.jsonTree.move(key)
            }
        } else if case .open(let id) = state.fileTree.move(key),
            let i = state.fileTree.document.indices[id]
        {
            state.hierarchyStatus =
                "Opened \(state.fileTree.label(state.fileTree.document.entries[i]))."
        }
        revealHierarchy(json)
        invalidate()
        return true
    }
}
