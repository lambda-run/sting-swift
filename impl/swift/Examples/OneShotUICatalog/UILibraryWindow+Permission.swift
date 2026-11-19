import StingAppKit
import AppKit
import OneShotUI
import OneShotUIAppKit
import QuartzCore
import StingProtocol
import StingRender
import OneShotUICatalogSupport

extension UILibraryWindow {
    func configurePermissionEditors() {
        permissionSubject = NativeSearchInput(in: surface, label: "Subject", placeholder: "")
        permissionSubject.field.setAccessibilityIdentifier("permission.request.subject")
        permissionSubject.field.font = .systemFont(ofSize: 12)
        permissionSubject.field.isHidden = true
        permissionMessage = FormTextArea(in: surface, label: "Message", placeholder: "")
        permissionMessage.textView.setAccessibilityIdentifier("permission.request.message")
        permissionMessage.scroll.isHidden = true
        permissionSubject.changed = { [weak self] _ in
            self?.synchronizePermissionDraft()
            self?.invalidate()
        }
        permissionMessage.changed = { [weak self] in
            self?.synchronizePermissionDraft()
            self?.invalidate()
        }
        permissionSubject.focusChanged = { [weak self] focused in
            guard let self else { return }
            if focused { self.state.focusedValue = "permission.request.subject" }
            self.synchronizePermissionDraft()
            self.invalidate()
        }
        permissionMessage.focusChanged = { [weak self] in
            guard let self else { return }
            if self.permissionMessage.focused {
                self.state.focusedValue = "permission.request.message"
            }
            self.synchronizePermissionDraft()
            self.invalidate()
        }
        permissionSubject.command = { [weak self] selector in
            guard let self,
                (self.permissionSubject.field.currentEditor() as? NSTextView)?.hasMarkedText()
                    != true
            else { return false }
            if selector == #selector(NSResponder.insertTab(_:)) {
                if !self.permissionMessage.scroll.isHidden {
                    self.window?.makeFirstResponder(self.permissionMessage.textView)
                } else {
                    self.window?.makeFirstResponder(self.surface)
                    self.state.focusedValue = "permission.request.subject"
                    self.moveFocus(backward: false)
                }
                return true
            }
            if selector == #selector(NSResponder.insertBacktab(_:)) {
                self.window?.makeFirstResponder(self.surface)
                self.state.focusedValue = "permission.request.subject"
                self.moveFocus(backward: true)
                return true
            }
            if selector == #selector(NSResponder.insertNewline(_:)) {
                self.handlePermission("permission.request.send")
                return true
            }
            if selector == #selector(NSResponder.cancelOperation(_:)) {
                self.handlePermission("permission.request.back")
                return true
            }
            return false
        }
        permissionMessage.command = { [weak self] selector in
            guard let self, !self.permissionMessage.textView.hasMarkedText() else { return false }
            if selector == #selector(NSResponder.insertBacktab(_:)) {
                if !self.permissionSubject.field.isHidden {
                    self.permissionSubject.focus()
                } else {
                    self.window?.makeFirstResponder(self.surface)
                    self.state.focusedValue = "permission.request.message"
                    self.moveFocus(backward: true)
                }
                return true
            }
            if selector == #selector(NSResponder.insertTab(_:)) {
                self.window?.makeFirstResponder(self.surface)
                self.state.focusedValue = "permission.request.message"
                self.moveFocus(backward: false)
                return true
            }
            return false
        }
        permissionMessage.submit = { [weak self] in
            guard let self, !self.permissionMessage.textView.hasMarkedText() else { return }
            self.handlePermission("permission.request.send")
        }
        permissionMessage.dismiss = { [weak self] in
            guard let self, !self.permissionMessage.textView.hasMarkedText() else { return }
            self.handlePermission("permission.request.back")
        }
    }
    func synchronizePermissionDraft(settled: Bool = false) {
        guard state.permissionRequest.phase == .edit else { return }
        let subjectEditor = permissionSubject.field.currentEditor() as? NSTextView
        if settled {
            if subjectEditor?.hasMarkedText() == true { subjectEditor?.unmarkText() }
            if permissionMessage.textView.hasMarkedText() {
                permissionMessage.textView.unmarkText()
            }
        }
        _ = state.permissionRequest.updateDraft(
            .init(
                subject: subjectEditor?.string ?? permissionSubject.text,
                body: permissionMessage.text))
    }
    func placePermissionEditors(_ p: UILibraryPresentation, width: Double, height: Double) {
        let body = UILibrary.permissionRequestBody(width: width, scroll: offset)
        guard !closed, !state.drawerOpen, !drawerPresented, state.permissionRequest.phase == .edit,
            body.y + body.height > UILibrary.contentTop - 8, body.y < height
        else {
            if permissionSubject.focused || permissionMessage.focused {
                synchronizePermissionDraft(settled: true)
                window?.makeFirstResponder(surface)
            }
            permissionSubject.field.isHidden = true
            permissionMessage.scroll.isHidden = true
            return
        }
        let layout = state.permissionRequest.layout(
            in: body, at: p.hintTime, reducedMotion: p.reduceMotion)
        func shown(_ rect: Rect) -> Bool {
            !closed && !state.drawerOpen && !drawerPresented
                && state.permissionRequest.phase == .edit
                && rect.y >= UILibrary.contentTop - 8 && rect.y + rect.height <= height
                && rect.y + rect.height <= body.y + (p.permissionHeight ?? layout.bounds.height)
                    + 0.5
        }
        let subjectShown = shown(layout.subjectEditor)
        let messageShown = shown(layout.messageEditor)
        if !messageShown, permissionMessage.focused {
            synchronizePermissionDraft(settled: true)
            window?.makeFirstResponder(surface)
        }
        permissionSubject.place(in: layout.subjectText, hidden: !subjectShown)
        permissionMessage.place(in: layout.messageText, hidden: !messageShown)
        if permissionNeedsFocus, subjectShown {
            permissionNeedsFocus = false
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.closed, self.state.permissionRequest.phase == .edit,
                    !self.permissionSubject.field.isHidden
                else { return }
                self.permissionSubject.focus()
            }
        }
    }
    func handlePermission(_ value: String) {
        guard
            let action = UIPermissionRequest.Action(
                rawValue: String(value.dropFirst("permission.request.".count)))
        else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if action == .subject {
            permissionSubject.focus()
            return
        }
        if action == .message {
            window?.makeFirstResponder(permissionMessage.textView)
            return
        }
        synchronizePermissionDraft(settled: true)
        switch action {
        case .preview: _ = state.permissionRequest.togglePreview()
        case .always: _ = state.permissionRequest.setAlways(!state.permissionRequest.always)
        case .edit:
            if state.permissionRequest.beginEditing(at: now) {
                permissionSubject.text = state.permissionRequest.draft.subject
                permissionMessage.text = state.permissionRequest.draft.body
                permissionNeedsFocus = true
            }
        case .back: _ = state.permissionRequest.back(at: now)
        case .allow, .send, .deny:
            if let request = state.permissionRequest.beginDecision(
                allowed: action != .deny, at: now)
            {
                runPermissionDemo(request)
            }
        case .undo:
            if let request = state.permissionRequest.beginUndo(at: now) {
                runPermissionDemo(request)
            }
        case .reset:
            permissionTask?.cancel()
            permissionTask = nil
            state.permissionRequest.reset(at: now)
        case .subject, .message: break
        }
        state.focusedValue = value
        if action != .edit { window?.makeFirstResponder(surface) }
        invalidate()
    }
    func invalidatePermissionIfVisible() {
        let card = UILibrary.card(100, width: surface.bounds.width, scroll: offset)
        if !closed, window?.isVisible == true, window?.isMiniaturized == false,
            card.y + card.height > UILibrary.contentTop - 8, card.y < surface.bounds.height
        {
            invalidate()
        }
    }
    func runPermissionDemo(_ request: UIPermissionRequest.Request) {
        permissionTask?.cancel()
        if request.kind == .allow {
            _ = state.permissionRequest.updateProgress(
                .init(sent: 0, total: 12), for: request, at: ProcessInfo.processInfo.systemUptime)
        }
        permissionTask = Task { [weak self] in
            if request.kind == .allow {
                let delays: [Double] = [
                    0.14, 0.18, 0.13, 0.16, 0.19, 0.12, 0.15, 0.17, 0.14, 0.19, 0.12, 0.16,
                ]
                for (index, delay) in delays.enumerated() {
                    do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                    guard let self, !self.closed, !Task.isCancelled else { return }
                    guard
                        self.state.permissionRequest.updateProgress(
                            .init(sent: index + 1, total: 12), for: request,
                            at: ProcessInfo.processInfo.systemUptime)
                    else { return }
                    self.invalidatePermissionIfVisible()
                }
                do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
            } else if request.kind == .undo {
                do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
            }
            guard let self, !self.closed, !Task.isCancelled else { return }
            _ = self.state.permissionRequest.resolve(
                request, outcome: .settled(request.kind == .undo ? true : nil),
                at: ProcessInfo.processInfo.systemUptime
            )
            self.permissionTask = nil
            self.invalidatePermissionIfVisible()
        }
    }
}
