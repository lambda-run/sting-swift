import Foundation

public enum InputRoute: String, Sendable { case shell, model }

/// Syntax alone is insufficient: "write a poem" is valid shell grammar too.
/// Resolve the first command without executing it; unresolved prose goes to the model.
public enum InputRouter {
    private static let builtins: Set<String> = ["cd","pwd","echo","printf","export","unset","alias","unalias","source",".","true","false","test","[","read","set","typeset","which","command","exec","exit","return","wait","jobs","fg","bg","kill","umask","ulimit","history","pushd","popd","dirs"]
    public static func route(_ input: String, path: String = ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin", directory: String = FileManager.default.currentDirectoryPath) -> InputRoute {
        let input=input.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !input.isEmpty else { return .model }
        if input.hasPrefix("!") { return .shell }
        let lower=input.lowercased()
        let naturalPrefixes=["what is ","what are ","what does ","how do ","how does ","how can ","why ","can you ","could you ","please ","tell me ","explain ","write a story","write a poem"]
        if naturalPrefixes.contains(where:{lower.hasPrefix($0)}) { return .model }
        let tokens=input.split(whereSeparator:{ $0.isWhitespace })
        guard let first=tokens.first.map(String.init) else { return .model }
        if asksForHelp(input,command:first) { return .model }
        if ["for","while","until","if","case","function","{","("].contains(first) { return .shell }
        let command=first.trimmingCharacters(in:CharacterSet(charactersIn:"'\""))
        if builtins.contains(command) { return .shell }
        if command.range(of:#"^[A-Za-z_][A-Za-z0-9_]*="#,options:.regularExpression) != nil { return .shell }
        if command.contains("/") {
            let resolved=command.hasPrefix("/") ? command:URL(fileURLWithPath:directory).appendingPathComponent(command).path
            return FileManager.default.isExecutableFile(atPath:resolved) ? .shell:.model
        }
        for folder in path.split(separator:":") {
            if FileManager.default.isExecutableFile(atPath:String(folder)+"/"+command) { return .shell }
        }
        return .model
    }

    /// Recognize request language outside quoted/escaped operands. This is intent
    /// detection, not a Bash validator: `ls please` is syntactically valid Bash.
    private static func asksForHelp(_ input:String,command:String)->Bool {
        // These commands commonly take arbitrary text as their first argument.
        let textCommands:Set<String>=["echo","printf","grep","egrep","fgrep","rg","sed","awk"]
        if textCommands.contains(URL(fileURLWithPath:command).lastPathComponent) { return false }
        var words:[String]=[],word="",quoted=false,quote:Character?,escaped=false
        func finish() {
            if !word.isEmpty { words.append(quoted ? "":word.lowercased().trimmingCharacters(in:CharacterSet(charactersIn:".,!?"))) }
            word=""; quoted=false
        }
        for character in input {
            if escaped { word.append(character); quoted=true; escaped=false; continue }
            if character=="\\",quote != "'" { escaped=true; continue }
            if let current=quote {
                if character==current { quote=nil } else { word.append(character) }
                continue
            }
            if character=="'" || character=="\"" { quote=character; quoted=true; continue }
            if character.isWhitespace { finish() } else { word.append(character) }
        }
        finish()
        // `--` explicitly marks literal operands, including a file named please.
        if input.split(whereSeparator:{$0.isWhitespace}).contains("--") { return false }
        if words.dropFirst().contains("please") { return true }
        let phrases=[["can","you"],["could","you"],["would","you"],["for","me"],
                     ["and","explain"],["and","tell"],["and","show"],["why","did"],["what","does"]]
        return phrases.contains { phrase in
            words.count>=phrase.count && (0...words.count-phrase.count).contains { Array(words[$0..<$0+phrase.count])==phrase }
        }
    }
}
