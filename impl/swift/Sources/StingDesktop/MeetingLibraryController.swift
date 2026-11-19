import AppKit
import StingSpeech

@MainActor
final class MeetingLibraryController: NSWindowController, NSTableViewDataSource,
    NSTableViewDelegate, NSWindowDelegate {
    private let history: DictationHistory
    private let table = NSTableView()
    private let status = NSTextField(labelWithString: "Loading meetings…")
    private var records: [MeetingRecord] = []
    private var refreshTask: Task<Void, Never>?
    private var refreshTimer: Timer?
    var openMeeting: ((URL) -> Void)?
    var startMeeting: (() -> Void)?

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
        let open = NSButton(title: "Open transcript", target: self, action: #selector(openSelected))
        open.bezelStyle = .rounded
        bar.addArrangedSubview(open)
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
                let refreshed = try await history.meetings()
                guard !Task.isCancelled else { return }
                let selected = records.indices.contains(table.selectedRow)
                    ? records[table.selectedRow].entry.id : nil
                records = refreshed
                table.reloadData()
                if let selected, let index = records.firstIndex(where: { $0.entry.id == selected }) {
                    table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
                }
                status.stringValue = records.isEmpty
                    ? "No meetings yet · start a recording"
                    : "\(records.count) saved meeting\(records.count == 1 ? "" : "s")"
            } catch { status.stringValue = "Could not load meetings: \(error.localizedDescription)" }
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
    @objc private func recordMeeting() { startMeeting?() }
    func windowWillClose(_ notification: Notification) {
        refreshTimer?.invalidate()
        refreshTimer = nil
        refreshTask?.cancel()
    }
}
