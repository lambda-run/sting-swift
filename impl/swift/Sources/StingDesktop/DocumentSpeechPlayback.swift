import AppKit
import AVFoundation

@MainActor final class DocumentSpeechPlayback: NSObject, AVAudioPlayerDelegate {
    private let store: WorkspaceStore
    private weak var editor: NSTextView?
    private var synthesis: Task<Void, Never>?
    private var player: AVAudioPlayer?

    init(store: WorkspaceStore, editor: NSTextView) {
        self.store = store
        self.editor = editor
    }

    func addMenuItems(to menu: NSMenu, at offset: Int, selection: NSRange) {
        let canSpeak = store.geminiSpeechClient != nil
        let canStop = synthesis != nil || player?.isPlaying == true
        guard canSpeak || canStop, let editor else { return }

        let source = editor.string as NSString
        let position = offset == NSNotFound ? selection.location : offset
        guard (0...source.length).contains(position) else { return }
        let hasSelection = NSLocationInRange(position, selection)
        let range = hasSelection ? selection : source.lineRange(for: NSRange(location: position, length: 0))
        let snippet = source.substring(with: range)
        let hasSnippet = !snippet.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        guard (canSpeak && hasSnippet) || canStop else { return }

        let existing = menu.items.compactMap(\.submenu).first {
            $0.items.contains { $0.action == #selector(NSTextView.startSpeaking(_:)) }
        }
        let speech = existing ?? NSMenu(title: "Speech")
        if existing == nil {
            let item = NSMenuItem(title: speech.title, action: nil, keyEquivalent: "")
            item.submenu = speech
            menu.addItem(item)
        }
        if !speech.items.isEmpty { speech.insertItem(.separator(), at: 0) }
        if canStop {
            let item = speech.insertItem(withTitle: "Stop Gemini Speech",
                action: #selector(stopGeminiSpeech), keyEquivalent: "", at: 0)
            item.target = self
        }
        if canSpeak, hasSnippet {
            let item = speech.insertItem(withTitle: hasSelection ? "Speak Selection with Gemini" : "Speak Line with Gemini",
                action: #selector(speak(_:)), keyEquivalent: "", at: 0)
            item.target = self
            item.representedObject = snippet
        }
    }

    @objc private func speak(_ item: NSMenuItem) {
        guard let text = item.representedObject as? String, let client = store.geminiSpeechClient else { return }
        stopGeminiSpeech()
        editor?.stopSpeaking(nil)
        store.announce("Generating speech with Gemini…")
        synthesis = Task { [weak self] in
            do {
                let audio = try await client.synthesize(text)
                try Task.checkCancellation()
                guard let self else { return }
                let player = try AVAudioPlayer(data: audio)
                player.delegate = self
                guard player.play() else { throw CocoaError(.fileReadCorruptFile) }
                self.player = player
                synthesis = nil
            } catch {
                guard let self, !Task.isCancelled else { return }
                synthesis = nil
                store.error = "Couldn’t play Gemini speech. " + error.localizedDescription
            }
        }
    }

    @objc func stopGeminiSpeech() {
        synthesis?.cancel()
        synthesis = nil
        player?.stop()
        player = nil
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let id = ObjectIdentifier(player)
        Task { @MainActor [weak self] in
            guard let self, let player = self.player, ObjectIdentifier(player) == id else { return }
            self.player = nil
            if !flag { store.error = "Couldn’t play Gemini speech." }
        }
    }
}
