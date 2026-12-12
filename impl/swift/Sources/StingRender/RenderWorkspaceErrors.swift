import StingProtocol

// MARK: - Pane arrangements

extension WorkspaceError {
    static func paneUnavailable(_ pane: String) -> WorkspaceError {
        .invalid("Pane is unavailable: \(pane)")
    }

    static let paneMoveOntoItself = WorkspaceError.invalid("A pane cannot be moved beside itself")
    static let chatPaneRequired = WorkspaceError.invalid("No chat pane is open")
    static let activePaneRequired = WorkspaceError.invalid("No pane is active")
    static let paneSplitMissing = WorkspaceError.invalid("Pane has no split on that axis")
}

// MARK: - Saved layouts

extension WorkspaceError {
    static let invalidSavedPaneLayout = WorkspaceError.invalid("Invalid saved pane layout")
    static let invalidSavedTabs = WorkspaceError.invalid("Invalid saved tabs")
    static let savedPaneLayoutTooDeep = WorkspaceError.invalid("Saved pane layout is too deeply nested")
    static let invalidSavedPaneSplit = WorkspaceError.invalid("Invalid saved pane split")
}

// MARK: - Plots

extension WorkspaceError {
    static let invalidPlotData = WorkspaceError.invalid("A plot supports up to 16 series and 20,000 finite points.")
}

// MARK: - User settings

extension WorkspaceError {
    static func unsupportedSettingsVersion(_ version: Int) -> WorkspaceError {
        .invalid("Unsupported settings version: \(version)")
    }

    static let invalidPaneSpacing = WorkspaceError.invalid("Pane spacing must be between 0 and 32 points")
    static let invalidWindowPadding = WorkspaceError.invalid("Window padding must be between 0 and 48 points")
    static let invalidSidebarWidth = WorkspaceError.invalid("Sidebar width must be between 140 and 400 points")
    static let invalidTextSize = WorkspaceError.invalid("Text size must be between 75% and 200%")
    static let savedWindowLimitExceeded = WorkspaceError.invalid("Too many saved windows")
    static let invalidGlassOpacity = WorkspaceError.invalid("appearance.glassOpacity must be between 0.08 and 0.95")
    static let invalidGlassBlurAmount = WorkspaceError.invalid("appearance.glassBlurAmount must be between 0 and 1")
    static let invalidRecentFolders = WorkspaceError.invalid("Recent folders must be unique absolute paths.")
}
