import OneShotUI
import Foundation
import StingProtocol

public typealias ColorTheme = OneShotUI.UIColorTheme
public typealias GlassMaterial = OneShotUI.UIGlassMaterial
public typealias GlassRefreshRate = OneShotUI.UIGlassRefreshRate
public typealias SidebarPlacement = OneShotUI.UISidebarPlacement

/// Application settings retain strict decoding while the SDK owns appearance values.
public struct Appearance: Codable, Equatable, Sendable {
    private var values: UIAppearanceValues
    public static let paneGapRange = UIAppearanceValues.paneGapRange
    public static let outerPaddingRange = UIAppearanceValues.outerPaddingRange
    public static let sidebarWidthRange = UIAppearanceValues.sidebarWidthRange
    public static let textScaleRange = UIAppearanceValues.textScaleRange
    public static let defaultGlassOpacity = UIAppearanceValues.defaultGlassOpacity
    public var theme: ColorTheme {
        get { values.theme }
        set { values.theme = newValue }
    }
    public var glass: Bool {
        get { values.glass }
        set { values.glass = newValue }
    }
    public var rounded: Bool {
        get { values.rounded }
        set { values.rounded = newValue }
    }
    public var roundedPanes: Bool {
        get { values.roundedPanes }
        set { values.roundedPanes = newValue }
    }
    public var paneGap: Double {
        get { values.paneGap }
        set { values.paneGap = newValue }
    }
    public var outerPadding: Double {
        get { values.outerPadding }
        set { values.outerPadding = newValue }
    }
    public var sidebarWidth: Double {
        get { values.sidebarWidth }
        set { values.sidebarWidth = newValue }
    }
    public var sidebarPlacement: SidebarPlacement {
        get { values.sidebarPlacement }
        set { values.sidebarPlacement = newValue }
    }
    public var textScale: Double {
        get { values.textScale }
        set { values.textScale = newValue }
    }
    public var glassBlur: Bool? {
        get { values.glassBlur }
        set { values.glassBlur = newValue }
    }
    public var glassOpacity: Double? {
        get { values.glassOpacity }
        set { values.glassOpacity = newValue }
    }
    public var glassNativeBlur: Bool? {
        get { values.glassNativeBlur }
        set { values.glassNativeBlur = newValue }
    }
    public var showsWindowFPS: Bool? {
        get { values.showsWindowFPS }
        set { values.showsWindowFPS = newValue }
    }
    public var glassBlurAmount: Double? {
        get { values.glassBlurAmount }
        set { values.glassBlurAmount = newValue }
    }
    public var glassRefreshRate: GlassRefreshRate? {
        get { values.glassRefreshRate }
        set { values.glassRefreshRate = newValue }
    }
    public var displaysFPS: Bool { values.displaysFPS }
    public var usesNativeBlur: Bool { values.usesNativeBlur }
    public var blurRefreshRate: GlassRefreshRate { values.blurRefreshRate }
    public var surfaceOpacity: Double { values.surfaceOpacity }
    public var blurAmount: Double { values.blurAmount }
    public var blurRadius: Double { values.blurRadius }
    public var blursBackground: Bool { values.blursBackground }
    public var previousTheme: ColorTheme? { values.previousTheme }
    public init() { values = UIAppearanceValues() }
    private enum CodingKeys: String, CodingKey, CaseIterable {
        case theme, glass, rounded, roundedPanes, paneGap, outerPadding, sidebarWidth,
            sidebarPlacement, textScale, glassBlur, glassOpacity, glassBlurAmount, glassRefreshRate,
            glassNativeBlur, showsWindowFPS, previousTheme
    }
    public init(from decoder: Decoder) throws {
        try SettingsDecoding.rejectUnknownKeys(in: decoder, allowing: CodingKeys.self)
        values = try UIAppearanceValues(from: decoder)
    }
    public func encode(to encoder: Encoder) throws { try values.encode(to: encoder) }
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
