import OneShotUI
import Foundation
import StingProtocol

public enum FrameCounterDetail: Int, Codable, Sendable {
    case fps = 1, timings, graph
}

public typealias ColorTheme = OneShotUI.UIColorTheme
public typealias GlassMaterial = OneShotUI.UIGlassMaterial
public typealias GlassRefreshRate = OneShotUI.UIGlassRefreshRate
public typealias SidebarPlacement = OneShotUI.UISidebarPlacement

public enum FPSMode: String, CaseIterable, Codable, Sendable {
    case none, simple, graph
    public var title: String { rawValue.capitalized }
}

/// Application settings retain strict decoding while the SDK owns appearance values.
@dynamicMemberLookup
public struct Appearance: Codable, Equatable, Sendable {
    private var values: UIAppearanceValues
    public static let paneGapRange = UIAppearanceValues.paneGapRange
    public static let outerPaddingRange = UIAppearanceValues.outerPaddingRange
    public static let sidebarWidthRange = UIAppearanceValues.sidebarWidthRange
    public static let textScaleRange = UIAppearanceValues.textScaleRange
    public static let defaultGlassOpacity = UIAppearanceValues.defaultGlassOpacity
    // Forward typed SDK properties without duplicating each getter and setter.
    public subscript<Value>(dynamicMember path: KeyPath<UIAppearanceValues, Value>) -> Value {
        values[keyPath: path]
    }
    public subscript<Value>(dynamicMember path: WritableKeyPath<UIAppearanceValues, Value>) -> Value {
        get { values[keyPath: path] }
        set { values[keyPath: path] = newValue }
    }
    private var savedDetail: FrameCounterDetail?
    public var frameCounterDetail: FrameCounterDetail {
        get { savedDetail ?? .timings }
        set { savedDetail = newValue }
    }
    public var fpsMode: FPSMode {
        get {
            guard values.displaysFPS else { return .none }
            return frameCounterDetail == .graph ? .graph : .simple
        }
        set {
            values.showsWindowFPS = newValue != .none
            switch newValue {
            case .none: break
            case .simple: frameCounterDetail = .fps
            case .graph: frameCounterDetail = .graph
            }
        }
    }
    public init() { values = UIAppearanceValues() }
    private enum CodingKeys: String, CodingKey, CaseIterable {
        case theme, syntaxColors, glass, rounded, roundedPanes, paneGap, outerPadding, sidebarWidth,
            sidebarPlacement, textScale, glassBlur, glassOpacity, glassBlurAmount, glassRefreshRate,
            glassNativeBlur, showsWindowFPS, frameCounterDetail, previousTheme
    }
    public init(from decoder: Decoder) throws {
        try SettingsDecoding.rejectUnknownKeys(in: decoder, allowing: CodingKeys.self)
        values = try UIAppearanceValues(from: decoder)
        savedDetail = try decoder.container(keyedBy: CodingKeys.self)
            .decodeIfPresent(FrameCounterDetail.self, forKey: .frameCounterDetail)
    }
    public func encode(to encoder: Encoder) throws {
        try values.encode(to: encoder)
        var settings = encoder.container(keyedBy: CodingKeys.self)
        try settings.encodeIfPresent(savedDetail, forKey: .frameCounterDetail)
    }
    public mutating func adjustTextScale(by change: Double) { values.adjustTextScale(by: change) }
    public mutating func adjustGlassOpacity(by change: Double) {
        values.adjustGlassOpacity(by: change)
    }
    public mutating func setGlassOpacity(_ opacity: Double) { values.setGlassOpacity(opacity) }
    public mutating func setGlassBlurAmount(_ amount: Double) { values.setGlassBlurAmount(amount) }
    public mutating func toggleGlassBlur() { values.toggleGlassBlur() }
    public mutating func selectTheme(_ next: ColorTheme) { values.selectTheme(next) }
    public mutating func toggleGlass() { values.toggleGlass() }
    public mutating func migrateLegacyGlass() { values.migrateLegacyGlass() }
    public func usesGlass(reduceTransparency: Bool) -> Bool {
        values.usesGlass(reduceTransparency: reduceTransparency)
    }
    public func inlineBackdropBlurRadius(reduceTransparency: Bool) -> Double {
        values.inlineBackdropBlurRadius(reduceTransparency: reduceTransparency)
    }
    public func resolve(_ ink: Ink, reduceTransparency: Bool) -> Ink {
        values.resolve(ink, reduceTransparency: reduceTransparency)
    }
}
public extension ColorTheme {
    var commandID: CommandID {
        switch self {
        case .sting: .themeSting
        case .gruvbox: .themeGruvbox
        case .mirage: .themeMirage
        case .atomDark: .themeAtomDark
        case .light: .themeLight
        case .paper: .themePaper
        case .glass: .themeGlass
        }
    }
    init?(commandID: CommandID) {
        guard let theme = Self.allCases.first(where: { $0.commandID == commandID }) else {
            return nil
        }
        self = theme
    }
}
