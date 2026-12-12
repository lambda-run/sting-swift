/// A dot repeats a workspace change at the current selection, never its old target.
public struct CommandRepeatState: Sendable {
    public struct Entry: Equatable, Sendable {
        public let id: CommandID
        public let count: Int
        public let bufferCommand: BufferCommand?
    }
    public private(set) var last: Entry?
    public init() {}
    public static func isRepeatable(_ id: CommandID) -> Bool {
        if PaneResizeCommand(rawValue: id.rawValue) != nil || PaneMoveCommand(rawValue: id.rawValue) != nil { return true }
        if let tab = TabCommand(rawValue: id.rawValue) {
            return [.close, .keep, .horizontal, .vertical].contains(tab)
        }
        return [CommandID.remove, .removeLine, .deleteTextLine, .rename, .split, .splitDown, .closePane,
            .folder, .workspace, .conversation, .terminal, .sidebar, .sidebarSwap, .inspector,
            .filesHidden, .guides, .viewAutomatic, .viewText, .viewMarkdown, .viewImage, .viewHex,
            .viewChart, .viewCSV, .textSizeIncrease, .textSizeIncreasePlus, .textSizeDecrease,
            .textSizeReset,
            .styleGlass, .styleRounded, .styleRoundedPanes, .glassOpacityIncrease,
            .glassOpacityDecrease, .glassOpacityReset].contains(id)
    }
    public static func count(_ count: Int, for id: CommandID) -> Int {
        // A dialog changes one value; repetitions remain one review, never a stack of prompts.
        if [CommandID.rename, .folder, .workspace].contains(id) { return 1 }
        return min(128, max(1, count))
    }
    public mutating func record(_ id: CommandID, count: Int = 1) {
        guard Self.isRepeatable(id) else { return }
        last = Entry(id: id == .remove ? .removeLine : id, count: Self.count(count, for: id), bufferCommand: nil)
    }
    /// Call only after a buffer actually closes. Opening ':' and failed commands
    /// must not overwrite the last change; buffer navigation is still a motion.
    public mutating func recordBufferClose(_ command: BufferCommand, count: Int = 1) {
        guard command != .next, command != .previous, command != .write else { return }
        last = Entry(id: .bufferCommand,
            count: command.all || command.writes ? 1 : Self.count(count, for: .bufferCommand),
            bufferCommand: command)
    }
    public func replay(count: Int? = nil) -> Entry? {
        guard let last else { return nil }
        let repetitions = last.bufferCommand.map { $0.all || $0.writes } == true
            ? 1 : Self.count(count ?? last.count, for: last.id)
        return Entry(id: last.id, count: repetitions, bufferCommand: last.bufferCommand)
    }
}
