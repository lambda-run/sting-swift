import StingAppKit
import AppKit
import CoreImage
import CryptoKit
import StingProtocol
import StingLink

@MainActor
final class MobileLinkController: NSWindowController {
    private let server = WorkspaceLinkServer()
    private let codes = ShortCodePairingServer()
    private let vault: HostPairingStore
    private weak var store: WorkspaceStore?
    private let status = NSTextField(wrappingLabelWithString: "Checking saved pairing…")
    private let qr = NSImageView()
    private let code = NSTextField(labelWithString: "—")
    private let start = NSButton(title: "Start pairing", target: nil, action: nil)
    private let pause = NSButton(title: "Pause sharing", target: nil, action: nil)
    private let forget = NSButton(title: "Forget phones…", target: nil, action: nil)
    private var work: Task<Void, Never>?
    private var generation = 0
    private var active: LinkPairing?
    init(store: WorkspaceStore, directory: URL) {
        self.store = store
        let scope = SHA256.hash(data: Data(directory.standardizedFileURL.path.utf8)).map {
            String(format: "%02x", $0)
        }.joined()
        vault = HostPairingStore(workspaceID: scope)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 430, height: 650),
            styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Connect iPhone"
        window.isReleasedWhenClosed = false
        super.init(window: window)
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 430, height: 650))
        window.contentView = content
        let heading = NSTextField(labelWithString: "Your workspace, on your phone")
        heading.font = .systemFont(ofSize: 22, weight: .semibold)
        heading.frame = NSRect(x: 24, y: 590, width: 390, height: 32)
        content.addSubview(heading)
        let detail = NSTextField(
            wrappingLabelWithString:
                "Pair once using Camera or a short code. Your phone can browse this workspace, send messages, edit notes and answer approvals. Paired phones reconnect after app restarts. Model credentials stay on this Mac."
        )
        detail.frame = NSRect(x: 24, y: 494, width: 380, height: 84)
        content.addSubview(detail)
        qr.frame = NSRect(x: 105, y: 252, width: 220, height: 220)
        qr.imageScaling = .scaleProportionallyUpOrDown
        content.addSubview(qr)
        let codeTitle = NSTextField(labelWithString: "Or enter this code in Sting on your phone")
        codeTitle.alignment = .center
        codeTitle.frame = NSRect(x: 24, y: 222, width: 382, height: 24)
        content.addSubview(codeTitle)
        code.font = .monospacedDigitSystemFont(ofSize: 30, weight: .medium)
        code.alignment = .center
        code.frame = NSRect(x: 24, y: 178, width: 382, height: 42)
        content.addSubview(code)
        status.frame = NSRect(x: 24, y: 102, width: 382, height: 70)
        status.alignment = .center
        content.addSubview(status)
        start.target = self
        start.action = #selector(begin)
        start.frame = NSRect(x: 20, y: 60, width: 124, height: 32)
        start.isEnabled = false
        content.addSubview(start)
        pause.target = self
        pause.action = #selector(pauseSharing)
        pause.frame = NSRect(x: 152, y: 60, width: 124, height: 32)
        pause.isEnabled = false
        content.addSubview(pause)
        forget.target = self
        forget.action = #selector(forgetPhones)
        forget.frame = NSRect(x: 284, y: 60, width: 124, height: 32)
        forget.isEnabled = false
        content.addSubview(forget)
        let copy = NSButton(title: "Copy pairing link", target: self, action: #selector(copyLink))
        copy.frame = NSRect(x: 140, y: 20, width: 150, height: 28)
        content.addSubview(copy)
        codes.changed = { [weak self] in self?.refreshCode() }
        window.center()
        restore()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    private func restore() {
        let current = generation
        work = Task { [weak self] in
            guard let self else { return }
            do {
                let saved = try await vault.savedState()
                guard current == generation, !Task.isCancelled else { return }
                if let saved, saved.enabled {
                    let live = try await startWorkspace(saved.pairing)
                    showPairing(live)
                } else if let saved {
                    active = saved.pairing
                    start.title = "Resume sharing"
                    forget.isEnabled = true
                    status.stringValue = "Sharing is paused. Paired phones remain trusted."
                } else {
                    status.stringValue =
                        "Start pairing to connect your phone. Paused sharing stays paused after a restart."
                }
                start.isEnabled = true
            } catch {
                status.stringValue = error.localizedDescription
                start.isEnabled = true
            }
        }
    }
    private func startWorkspace(_ pairing: LinkPairing) async throws -> LinkPairing {
        if let port = server.port {
            let updated = try await vault.updateEndpoints(
                for: pairing, endpoints: LocalLinkAddresses.endpoints(port: port))
            active = updated
            return updated
        }
        let current = generation
        let port = try await server.start(
            pairing: pairing, preferredPort: pairing.endpoints.first?.port
        ) { [weak store, weak self] request in
            guard let store else {
                return LinkReply(
                    reply: WireReply(id: request.id, error: "The workspace closed."),
                    host: LinkHostInfo(name: "Sting", model: "", canSend: false))
            }
            let context = await MainActor.run {
                let parent: String?
                if case .send(let id, _, _, _, _, _, _) = request.command {
                    parent = id
                } else {
                    parent = nil
                }
                let provider = store.provider(for: parent),
                    available = store.connectedProviders.contains(provider)
                return (
                    store.engine, available ? provider : nil,
                    LinkHostInfo(
                        name: Host.current().localizedName ?? "Your Mac",
                        model: provider == LocalModel.route ? LocalModel.title : store.connectedModel, canSend: available,
                        theme: store.settings.value.appearance.theme.rawValue)
                )
            }
            let reply = await WorkspaceLinkAccess.handle(
                request, client: context.0, host: context.2, provider: { _ in context.1 })
            let routes = await MainActor.run { [weak self] in self?.active?.endpoints }
            return LinkReply(reply: reply.reply, host: reply.host, endpoints: routes)
        }
        guard current == generation, !Task.isCancelled else {
            server.stop()
            throw CancellationError()
        }
        do {
            let updated = try await vault.updateEndpoints(
                for: pairing, endpoints: LocalLinkAddresses.endpoints(port: port))
            guard current == generation, !Task.isCancelled else { throw CancellationError() }
            active = updated
            return updated
        } catch {
            server.stop()
            throw error
        }
    }
    private func showPairing(_ pairing: LinkPairing) {
        let filter = CIFilter(name: "CIQRCodeGenerator")!
        filter.setValue(Data(pairing.url.absoluteString.utf8), forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        if let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)),
            let cg = CIContext().createCGImage(output, from: output.extent)
        {
            qr.image = NSImage(cgImage: cg, size: NSSize(width: 220, height: 220))
        }
        start.title = "New code"
        start.isEnabled = true
        pause.isEnabled = true
        forget.isEnabled = true
        refreshCode()
    }
    @objc private func begin() {
        work?.cancel()
        generation += 1
        start.isEnabled = false
        pause.isEnabled = false
        forget.isEnabled = false
        status.stringValue = "Preparing pairing…"
        work = Task { [weak self] in
            guard let self else { return }
            do {
                let pairing = try await vault.enable()
                guard !Task.isCancelled else { return }
                let live = try await startWorkspace(pairing)
                showPairing(live)
                _ = try await codes.start(
                    pairing: live, displayName: Host.current().localizedName ?? "Sting on Mac")
                refreshCode()
            } catch {
                status.stringValue = error.localizedDescription
                start.isEnabled = true
                pause.isEnabled = server.port != nil
            }
        }
    }
    private func refreshCode() {
        if let invitation = codes.invitation, invitation.available {
            code.stringValue = invitation.code.formatted
            status.stringValue =
                "Code lasts 5 minutes and works once.\nUse Connect with code on your phone and choose this Mac."
        } else {
            code.stringValue = "—"
            status.stringValue =
                server.port == nil
                ? "Sharing is paused. Resume to reconnect paired phones."
                : "Sharing is on. Paired phones reconnect automatically.\nChoose New code to pair another phone."
        }
    }
    @objc private func copyLink() {
        guard let active, server.port != nil else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(active.url.absoluteString, forType: .string)
    }
    @objc private func pauseSharing() {
        stopForTermination()
        qr.image = nil
        code.stringValue = "—"
        start.isEnabled = false
        pause.isEnabled = false
        work = Task { [weak self] in
            guard let self else { return }
            do {
                try await vault.pause()
                status.stringValue = "Sharing is paused. Paired phones remain trusted."
            } catch {
                status.stringValue =
                    "Sharing stopped for this session, but the pause could not be saved: "
                    + error.localizedDescription
            }
            start.title = "Resume sharing"
            start.isEnabled = true
            forget.isEnabled = true
        }
    }
    @objc private func forgetPhones() {
        let alert = NSAlert()
        alert.messageText = "Forget all paired phones?"
        alert.informativeText =
            "Every phone paired with this workspace will lose access and need to pair again."
        alert.addButton(withTitle: "Forget phones")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        stopForTermination()
        active = nil
        qr.image = nil
        code.stringValue = "—"
        start.isEnabled = false
        pause.isEnabled = false
        forget.isEnabled = false
        work = Task { [weak self] in
            guard let self else { return }
            do {
                try await vault.forget()
                status.stringValue = "Phones forgotten. Start pairing to create a new connection."
            } catch { status.stringValue = error.localizedDescription }
            start.title = "Start pairing"
            start.isEnabled = true
        }
    }
    /// App exit stops sockets but preserves the saved enabled state and key.
    func stopForTermination() {
        generation += 1
        work?.cancel()
        work = nil
        codes.stop()
        server.stop()
    }
}
