import Foundation
import StingProtocol

public enum ColorTheme:String,Codable,CaseIterable,Sendable {
    case sting,gruvbox,mirage,atomDark,light,paper,glass
    public var title:String { switch self { case .sting:"Sting"; case .gruvbox:"Gruvbox"; case .mirage:"Ayu Mirage"; case .atomDark:"Atom Dark"; case .light:"Light"; case .paper:"Paper"; case .glass:"Glass" } }
    public var attentionInk:Ink { .hex(isLight ? 0x0879bf:0x70bfff) }
    public var isLight:Bool { [.light,.paper,.glass].contains(self) }
    public var colors:[Ink] {
        switch self {
        case .sting: return [.background,.panel,.raised,.line,.text,.muted,.accent,.selected,.syntaxString,.syntaxNumber]
        case .light: return [0xf2f5f8,0xffffff,0xe9eef4,0xc5d0db,0x1d2935,0x485d70,0x006b9d,0xd8eaf7,0x236629,0x813a99].map(Ink.hex)
        case .paper: return [0xf0eadf,0xfffaf1,0xece2d2,0xc9bda7,0x302d27,0x645c4d,0x8c4d21,0xead9b9,0x496532,0x814565].map(Ink.hex)
        case .glass: return [0xe8eeed,0xf8faf8,0xffffff,0x8a9ca4,0x15252d,0x3e5360,0x006b9d,0xbddbe7,0x27622f,0x7f3ea1].map(Ink.hex)
        case .gruvbox: return [0x282828,0x32302f,0x3c3836,0x504945,0xebdbb2,0xa89984,0x8ec07c,0x3b4b3a,0xb8bb26,0xd3869b].map(Ink.hex)
        case .mirage: return [0x1f2430,0x242936,0x2b3242,0x3d4659,0xcccac2,0x8a9199,0xffcc66,0x444132,0xbad17a,0xdfbfff].map(Ink.hex)
        case .atomDark: return [0x282c34,0x21252b,0x313640,0x3e4451,0xabb2bf,0x7f8898,0x61afef,0x2b4258,0x98c379,0xd19a66].map(Ink.hex)
        }
    }
    public func resolve(_ ink:Ink)->Ink {
        guard let role=ink.role,let index=ColorRole.allCases.firstIndex(of:role) else { return ink }
        var color=colors[index]; color.a *= ink.a; return color
    }
}
public struct Appearance:Codable,Equatable,Sendable {
    public var theme:ColorTheme = .sting
    public var glass=false
    public var rounded=true
    public var glassBlur:Bool?
    public var glassOpacity:Double?
    public static let defaultGlassOpacity=0.78
    public var surfaceOpacity:Double {
        guard let value=glassOpacity,value.isFinite else { return Self.defaultGlassOpacity }
        return min(0.95,max(0.25,value))
    }
    public mutating func adjustGlassOpacity(by change:Double) {
        guard change.isFinite else { return }
        glassOpacity=min(0.95,max(0.25,surfaceOpacity+change))
    }
    public var blursBackground:Bool { glassBlur ?? false }
    public private(set) var previousTheme:ColorTheme?
    public init() {}
    public mutating func selectTheme(_ next:ColorTheme) {
        // Keep the old palette command decodable; glass is now a material, not a colour.
        if next == .glass { glass=true }
        else { theme=next }
    }
    public mutating func toggleGlass() { glass.toggle() }
    public mutating func migrateLegacyGlass() {
        if theme == .glass { theme=previousTheme ?? .light }
        previousTheme=nil
    }
    public func usesGlass(reduceTransparency:Bool)->Bool { glass && !reduceTransparency }
    public func resolve(_ ink:Ink,reduceTransparency:Bool)->Ink {
        var result=theme.resolve(ink)
        if usesGlass(reduceTransparency:reduceTransparency) {
            let opacity=surfaceOpacity
            switch ink.role {
            case .background:result.a *= opacity*0.45
            case .panel:result.a *= opacity
            case .raised:result.a *= min(0.98,opacity+0.08)
            case .selected:result.a *= max(0.85,opacity)
            default:break
            }
        }
        return result
    }
}
public extension Ink {
    static func hex(_ value:Int)->Ink { Ink(Double((value>>16)&255)/255,Double((value>>8)&255)/255,Double(value&255)/255) }
}

public extension ColorTheme {
    var commandID:CommandID {
        switch self {
        case .sting:.themeSting
        case .gruvbox:.themeGruvbox
        case .mirage:.themeMirage
        case .atomDark:.themeAtomDark
        case .light:.themeLight
        case .paper:.themePaper
        case .glass:.themeGlass
        }
    }
    init?(commandID:CommandID) {
        guard let theme=Self.allCases.first(where:{$0.commandID==commandID}) else { return nil }
        self=theme
    }
}
