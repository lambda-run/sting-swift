import Foundation

/// Ex commands operate on open buffers, never delete the underlying resource.
public enum BufferCommand: String, Sendable {
    case quit = "q"
    case forceQuit = "q!"
    case quitAll = "qa"
    case forceQuitAll = "qa!"
    case write = "w"
    case writeQuit = "wq"
    case delete = "bd"
    case forceDelete = "bd!"
    case next = "bn"
    case previous = "bp"

    public init?(input: String) {
        var value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix(":") { value.removeFirst() }
        value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let aliases = [
            "quit": "q", "quit!": "q!", "qall": "qa", "qall!": "qa!",
            "write": "w", "qs": "wq", "x": "wq", "xit": "wq",
            "bdelete": "bd", "bdelete!": "bd!", "bnext": "bn", "bprevious": "bp",
        ]
        self.init(rawValue: aliases[value] ?? value)
    }
    public var force: Bool { self == .forceQuit || self == .forceQuitAll || self == .forceDelete }
    public var all: Bool { self == .quitAll || self == .forceQuitAll }
    public var writes: Bool { self == .write || self == .writeQuit }
}
