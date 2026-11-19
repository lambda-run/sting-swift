import Foundation
import StingProtocol

/// Feature-owned metadata and typed accessors; the settings window knows only
/// control kinds and does not need a case for each appearance preference.
public enum AppearanceSettings {
    public static let group = SettingGroup(
        id: .init(rawValue: "settings.appearance"), title: "Appearance", order: 0,
        detail: "Choose your theme, text size, and window materials.")
    public static let layoutGroup = SettingGroup(
        id: .init(rawValue: "settings.layout"), title: "Layout", order: 1,
        detail: "Adjust pane corners and spacing around your workspace.")
    private static let invalidTheme = "Glass is a material, not a color theme"
    private static let invalidNumber = "Setting value is outside its supported range"
    public static let paneGapRange = Appearance.paneGapRange
    public static let theme = SettingDefinition<ColorTheme>(
        id: SettingID(rawValue: "appearance.theme"), title: "Theme", group: group, order: 0,
        searchAliases: ["color", "colour", "palette"],
        read: { $0.appearance.theme }, write: { $0.appearance.selectTheme($1) },
        validate: { value in
            guard value != .glass else { throw WorkspaceError.invalid(invalidTheme) }
        })
    public static let glass = SettingDefinition<Bool>(
        id: SettingID(rawValue: "appearance.glass"), title: "Glass", group: group, order: 3,
        searchAliases: ["material", "transparent", "transparency"],
        read: { $0.appearance.glass }, write: { $0.appearance.glass = $1 })
    public static let opacity = SettingDefinition<Double>(
        id: SettingID(rawValue: "appearance.glassOpacity"), title: "Tint opacity", group: group,
        order: 4, searchAliases: ["glass", "transparency", "transparent"],
        read: { $0.appearance.surfaceOpacity }, write: { $0.appearance.setGlassOpacity($1) },
        validate: { try validateNumber($0, in: GlassMaterial.opacityRange) })
    public static let blur = SettingDefinition<Double>(
        id: SettingID(rawValue: "appearance.glassBlurAmount"), title: "Background blur",
        group: group, order: 5, searchAliases: ["glass", "frosted"],
        read: { $0.appearance.blurAmount }, write: { $0.appearance.setGlassBlurAmount($1) },
        validate: { try validateNumber($0, in: GlassMaterial.blurRange) })
    public static let blurRefreshRate = SettingDefinition<GlassRefreshRate>(
        id: SettingID(rawValue: "appearance.glassRefreshRate"), title: "Blur capture rate",
        group: group, order: 6,
        searchAliases: [
            "blur refresh rate", "blur update rate", "glass", "transparency", "fps", "performance",
        ],
        read: { $0.appearance.blurRefreshRate }, write: { $0.appearance.glassRefreshRate = $1 })
    public static let showFPS = SettingDefinition<Bool>(
        id: SettingID(rawValue: "appearance.showsWindowFPS"), title: "Show window FPS",
        group: group, order: 7,
        searchAliases: ["performance", "frame rate", "counter"],
        read: { $0.appearance.displaysFPS }, write: { $0.appearance.showsWindowFPS = $1 })
    public static let roundedWindows = SettingDefinition<Bool>(
        id: SettingID(rawValue: "appearance.rounded"), title: "Rounded windows", group: group,
        order: 2,
        read: { $0.appearance.rounded }, write: { $0.appearance.rounded = $1 })
    public static let roundedPanes = SettingDefinition<Bool>(
        id: SettingID(rawValue: "appearance.roundedPanes"), title: "Rounded panes",
        group: layoutGroup, order: 5,
        read: { $0.appearance.roundedPanes }, write: { $0.appearance.roundedPanes = $1 })
    public static let paneGap = SettingDefinition<Double>(
        id: SettingID(rawValue: "appearance.paneGap"), title: "Pane spacing", group: layoutGroup,
        order: 6, searchAliases: ["padding", "gap", "gutter", "spacing between panes"],
        read: { $0.appearance.paneGap }, write: { $0.appearance.paneGap = $1 },
        validate: { try validateNumber($0, in: paneGapRange) })

    public static let outerPadding = SettingDefinition<Double>(
        id: SettingID(rawValue: "appearance.outerPadding"), title: "Window padding",
        group: layoutGroup, order: 7,
        searchAliases: ["outer padding", "window inset", "margin", "edge spacing"],
        read: { $0.appearance.outerPadding }, write: { $0.appearance.outerPadding = $1 },
        validate: { try validateNumber($0, in: Appearance.outerPaddingRange) })

    public static let sidebarWidth = SettingDefinition<Double>(
        id: SettingID(rawValue: "appearance.sidebarWidth"), title: "Sidebar width",
        group: layoutGroup, order: 8,
        read: { $0.appearance.sidebarWidth }, write: { $0.appearance.sidebarWidth = $1 },
        validate: { try validateNumber($0, in: Appearance.sidebarWidthRange) })

    public static let sidebarPlacement = SettingDefinition<SidebarPlacement>(
        id: SettingID(rawValue: "appearance.sidebarPlacement"), title: "Sidebar side",
        group: layoutGroup, order: 9,
        read: { $0.appearance.sidebarPlacement }, write: { $0.appearance.sidebarPlacement = $1 })

    public static let textSize = SettingDefinition<Double>(
        id: SettingID(rawValue: "appearance.textScale"), title: "Text size", group: group, order: 1,
        searchAliases: ["font size", "zoom", "larger text", "smaller text"],
        read: { $0.appearance.textScale }, write: { $0.appearance.textScale = $1 },
        validate: { try validateNumber($0, in: Appearance.textScaleRange) })

    private static func validateNumber(_ value: Double, in range: ClosedRange<Double>) throws {
        guard value.isFinite, range.contains(value) else {
            throw WorkspaceError.invalid(invalidNumber)
        }
    }

    public static let definitions: [AnySettingDefinition] = [
        theme.choices(
            ColorTheme.allCases.filter { $0 != .glass }.map {
                SettingOption(id: $0.rawValue, title: $0.title, value: $0)
            }),
        glass.toggle(accessory: SettingAccessory(title: "Adjust…", command: .glassOpacity)),
        opacity.number(
            range: GlassMaterial.opacityRange, step: 0.01, unit: "%",
            format: { "\(Int(($0 * 100).rounded()))%" }),
        blur.number(
            range: GlassMaterial.blurRange, step: 0.05, unit: "px",
            format: { "\(Int(($0 * GlassMaterial.maximumBlurRadius).rounded())) px" }),
        blurRefreshRate.choices(
            GlassRefreshRate.allCases.map {
                SettingOption(id: String($0.rawValue), title: $0.title, value: $0)
            },
            detail: "Limits how often custom blur captures the display."),
        showFPS.toggle(),
        roundedWindows.toggle(), roundedPanes.toggle(),
        paneGap.number(
            range: paneGapRange, step: 2, unit: "pt",
            format: { "\($0.formatted(.number.precision(.fractionLength(0...1)))) pt" }),
        outerPadding.number(
            range: Appearance.outerPaddingRange, step: 2, unit: "pt",
            format: { "\($0.formatted(.number.precision(.fractionLength(0...1)))) pt" }),
        // Legacy sidebar preferences remain decodable; drag its pane to size or place it.
        textSize.number(
            range: Appearance.textScaleRange, step: 0.1, unit: "%",
            format: { "\(Int(($0*100).rounded()))%" }),
    ]
}
