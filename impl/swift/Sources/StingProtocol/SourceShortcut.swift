import Foundation

public enum SourceMotion: String, CaseIterable, Sendable {
    case nextWord, previousWord, wordEnd, nextWORD, previousWORD, WORDEnd
    case lineStart, firstNonblank, lineEnd

    var key: String {
        switch self {
        case .nextWord: "w"
        case .previousWord: "b"
        case .wordEnd: "e"
        case .nextWORD: "shift+w"
        case .previousWORD: "shift+b"
        case .WORDEnd: "shift+e"
        case .lineStart: "0"
        case .firstNonblank: "^"
        case .lineEnd: "$"
        }
    }

    var title: String {
        switch self {
        case .nextWord: "Next Word Start"
        case .previousWord: "Previous Word Start"
        case .wordEnd: "Next Word End"
        case .nextWORD: "Next Whitespace-Delimited Word Start"
        case .previousWORD: "Previous Whitespace-Delimited Word Start"
        case .WORDEnd: "Next Whitespace-Delimited Word End"
        case .lineStart: "Line Start"
        case .firstNonblank: "First Nonblank Character"
        case .lineEnd: "Line End"
        }
    }
}

public enum SourceEditOperation: String, CaseIterable, Sendable {
    case delete, change, yank

    var key: String { String(rawValue.prefix(1)) }
    var title: String { self == .yank ? "Copy" : rawValue.capitalized }
}

public enum SourceEditTargetRange: Sendable {
    case motion(SourceMotion), insideWord, aroundWord

    static let all = SourceMotion.allCases.map(Self.motion) + [.insideWord, .aroundWord]

    var id: String {
        switch self {
        case .motion(let motion): motion.rawValue
        case .insideWord: "insideWord"
        case .aroundWord: "aroundWord"
        }
    }

    var key: String {
        switch self {
        case .motion(let motion): motion.key
        case .insideWord: "i w"
        case .aroundWord: "a w"
        }
    }

    var title: String {
        switch self {
        case .motion(let motion): "to " + motion.title
        case .insideWord: "Inner Word"
        case .aroundWord: "Around Word"
        }
    }
}

public enum SourceAction: String, CaseIterable, Sendable {
    case searchForward, searchBackward, nextMatch, previousMatch
    case visualCharacter, visualLine, visualBlock

    var key: String {
        switch self {
        case .searchForward: "/"
        case .searchBackward: "?"
        case .nextMatch: "n"
        case .previousMatch: "shift+n"
        case .visualCharacter: "v"
        case .visualLine: "shift+v"
        case .visualBlock: "ctrl+v"
        }
    }

    var title: String {
        switch self {
        case .searchForward: "Find Forward"
        case .searchBackward: "Find Backward"
        case .nextMatch: "Repeat Search"
        case .previousMatch: "Repeat Search in Reverse"
        case .visualCharacter: "Visual Character Selection"
        case .visualLine: "Visual Line Selection"
        case .visualBlock: "Visual Block Selection"
        }
    }
}

/// Source-only key bindings. Operator combinations share the motion and text-object definitions.
public enum SourceShortcut: Sendable {
    case motion(SourceMotion), edit(SourceEditOperation, SourceEditTargetRange), visualEdit(SourceEditOperation), action(SourceAction)

    private var definition: CommandDefinition {
        switch self {
        case .motion(let motion):
            .init(.init(rawValue: "source.motion." + motion.rawValue), "Source: " + motion.title, .source, motion.key)
        case .edit(let operation, let target):
            .init(.init(rawValue: "source.edit.\(operation.rawValue).\(target.id)"),
                "Source: \(operation.title) \(target.title)", .source, operation.key + " " + target.key)
        case .visualEdit(let operation):
            .init(.init(rawValue: "source.visual.\(operation.rawValue)"),
                "Source: \(operation.title) Visual Selection", .sourceVisual, operation.key)
        case .action(let action):
            .init(.init(rawValue: "source." + action.rawValue), "Source: " + action.title, .source, action.key)
        }
    }

    private static let commands = SourceMotion.allCases.map(Self.motion) + SourceAction.allCases.map(Self.action)
        + SourceEditOperation.allCases.flatMap { operation in SourceEditTargetRange.all.map { .edit(operation, $0) } }
        + SourceEditOperation.allCases.map(Self.visualEdit)
    static let definitions = commands.map(\.definition)
    private static let byID = Dictionary(uniqueKeysWithValues: zip(definitions.map(\.id), commands))

    public init?(_ id: CommandID) {
        guard let command = Self.byID[id] else { return nil }
        self = command
    }
}
