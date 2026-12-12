struct ChatMessageLayout {
    let inset: Double
    let numberWidth: Double
    let contentWidth: Double

    init(width: Double, lineNumbers: Bool) {
        inset = WorkspaceStyle.contentInset(for: width)
        let available = max(0, width - 2 * inset)
        numberWidth = lineNumbers ? min(Notebook.lineNumberGutter, available / 3) : 0
        contentWidth = available - numberWidth
    }
}
