import AppKit
import StingSpeech
import OneShotUI
import StingAppKit

private final class MeetingTableView: NSTableView {
    let actionMenu = DesktopActionMenu()
    var rowMenu: ((Int, NSPoint) -> Void)?

    override func rightMouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        rowMenu?(row(at: point), point)
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) { rightMouseDown(with: event) }
        else { super.mouseDown(with: event) }
    }
}

@MainActor
final class MeetingLibraryController: NSWindowController, NSTableViewDataSource,
    NSTableViewDelegate, NSWindowDelegate {
    private let history: DictationHistory
    private let table = MeetingTableView()
    private let status = NSTextField(labelWithString: "Loading meetings…")
    private let openTranscript = NSButton(title: "Open transcript", target: nil, action: nil)
    private let resume = NSButton(title: "Resume recording", target: nil, action: nil)
    private var records: [MeetingRecord] = []
    private var refreshTask: Task<Void, Never>?
    private var refreshTimer: Timer?
    var openMeeting: ((URL) -> Void)?
    var startMeeting: (() -> Void)?
    var resumeMeeting: ((URL) -> Void)?
    var rerunDiarization: ((URL) -> Void)?

    init(history: DictationHistory) {
        self.history = history
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1040, height: 540),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = "Meetings"
        window.minSize = NSSize(width: 800, height: 360)
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        let root = NSStackView()
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 12
        root.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        root.translatesAutoresizingMaskIntoConstraints = false
        window.contentView!.addSubview(root)
        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: window.contentView!.leadingAnchor),
            root.trailingAnchor.constraint(equalTo: window.contentView!.trailingAnchor),
            root.topAnchor.constraint(equalTo: window.contentView!.topAnchor),
            root.bottomAnchor.constraint(equalTo: window.contentView!.bottomAnchor),
        ])
        let bar = NSStackView()
        bar.orientation = .horizontal
        bar.spacing = 12
        bar.addArrangedSubview(status)
        let record = NSButton(title: "Start recording", target: self, action: #selector(recordMeeting))
        record.bezelStyle = .rounded
        bar.addArrangedSubview(record)
        openTranscript.target = self
        openTranscript.action = #selector(openSelected)
        openTranscript.bezelStyle = .rounded
        openTranscript.keyEquivalent = "\r"
        openTranscript.isEnabled = false
        bar.addArrangedSubview(openTranscript)
        resume.target = self
        resume.action = #selector(resumeSelected)
        resume.bezelStyle = .rounded
        resume.isEnabled = false
        bar.addArrangedSubview(resume)
        let refresh = NSButton(title: "Refresh", target: self, action: #selector(reload))
        refresh.bezelStyle = .rounded
        bar.addArrangedSubview(refresh)
        root.addArrangedSubview(bar)
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.borderType = .bezelBorder
        table.delegate = self
        table.dataSource = self
        table.usesAlternatingRowBackgroundColors = true
        table.rowHeight = 30
        table.allowsMultipleSelection = false
        table.target = self
        table.doubleAction = #selector(openSelected)
        table.rowMenu = { [weak self] row, point in self?.showMeetingMenu(for: row, at: point) }
        table.setAccessibilityLabel("Saved meetings")
        for (id, title, width) in [
            ("title", "Title", 260.0), ("speakers", "Speakers", 250.0),
            ("duration", "Duration", 80.0), ("recorded", "Recorded", 170.0),
            ("status", "Status", 110.0),
        ] {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            column.title = title
            column.width = width
            column.minWidth = 70
            column.isEditable = false
            table.addTableColumn(column)
        }
        scroll.documentView = table
        root.addArrangedSubview(scroll)
        scroll.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -32).isActive = true
        scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 200).isActive = true
        window.center()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func showMeetings() {
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        reload()
        refreshTimer?.invalidate()
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.reload() }
        }
    }
    @objc private func reload() {
        guard refreshTask == nil else { return }
        refreshTask = Task { [weak self] in
            guard let self else { return }
            defer { refreshTask = nil }
            do {
                let listing = try await history.meetingListing()
                guard !Task.isCancelled else { return }
                let selected = records.indices.contains(table.selectedRow)
                    ? records[table.selectedRow].entry.id : nil
                records = listing.records
                table.reloadData()
                if let selected, let index = records.firstIndex(where: { $0.entry.id == selected }) {
                    table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
                }
                updateAvailableActions()
                let meetingCount = "\(records.count) saved meeting\(records.count == 1 ? "" : "s")"
                let unreadableCount = listing.unreadableEntryCount
                if unreadableCount == 0 {
                    status.stringValue = records.isEmpty
                        ? "No meetings yet · start a recording" : meetingCount
                } else {
                    let unreadable = "\(unreadableCount) history entr\(unreadableCount == 1 ? "y couldn’t be read" : "ies couldn’t be read")"
                    status.stringValue = records.isEmpty
                        ? "No meetings to show · \(unreadable)" : "\(meetingCount) · \(unreadable)"
                }
            } catch {
                guard !Task.isCancelled else { return }
                status.stringValue = "Could not load meetings: \(error.localizedDescription)"
            }
        }
    }
    func numberOfRows(in tableView: NSTableView) -> Int { records.count }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard records.indices.contains(row), let tableColumn else { return nil }
        let record = records[row]
        let text: String
        switch tableColumn.identifier.rawValue {
        case "title": text = record.title
        case "speakers": text = record.speakers
        case "duration": text = record.duration
        case "recorded": text = record.entry.createdAt.formatted(date: .abbreviated, time: .shortened)
        default: text = record.status
        }
        let label = NSTextField(labelWithString: text)
        label.lineBreakMode = .byTruncatingTail
        label.toolTip = text
        return label
    }
    @objc private func openSelected() {
        guard records.indices.contains(table.selectedRow) else { return }
        openMeeting?(records[table.selectedRow].url)
    }
    func tableViewSelectionDidChange(_ notification: Notification) { updateAvailableActions() }

    private func updateAvailableActions() {
        let selected = records.indices.contains(table.selectedRow)
        openTranscript.isEnabled = selected
        resume.isEnabled = selected
    }
    @objc private func resumeSelected() {
        guard records.indices.contains(table.selectedRow) else { return }
        resumeMeeting?(records[table.selectedRow].url)
    }
    private func showMeetingMenu(for row: Int, at point: NSPoint) {
        guard records.indices.contains(row) else { return }
        let record = records[row]
        var items = [UIMenuItem("resume", "Resume Recording")]
        if record.entry.audioFile != nil {
            items.append(.init("rerun", "Rerun Speaker Diarization"))
        }
        table.actionMenu.show("Meeting actions", items: items, at: point, in: table) { [weak self, url = record.url] action in
            switch action {
            case "resume": self?.resumeMeeting?(url)
            case "rerun": self?.rerunDiarization?(url)
            default: return
            }
        }
    }
    @objc private func recordMeeting() { startMeeting?() }
    func windowWillClose(_ notification: Notification) {
        table.actionMenu.close()
        refreshTimer?.invalidate()
        refreshTimer = nil
        refreshTask?.cancel()
    }
}
