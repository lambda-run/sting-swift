import StingProtocol

// MARK: - Connections and file access

extension WorkspaceError {
    static let connectionTestEmpty = WorkspaceError.invalid("The connection test returned no text.")
    static let modelListEmptyInEditor = WorkspaceError.invalid("No models returned. Enter a model in the account editor.")
    static let fileAccessFolderRequired = WorkspaceError.invalid("Choose the folder that contains this file.")
}

// MARK: - Composer and previews

extension WorkspaceError {
    static let composerModelRequired = WorkspaceError.invalid("Connect a model to send this message.")
    static let workspaceLoading = WorkspaceError.invalid("The workspace is still loading.")
    static let chatCommandResultMissing = WorkspaceError.invalid("The chat command did not return a result.")
    static let htmlSourceUnavailable = WorkspaceError.invalid("HTML source is unavailable")
    static let editorResponseMismatch = WorkspaceError.invalid("The editor response did not match this resource.")
    static let hexSaveResponseMismatch = WorkspaceError.invalid("The save response did not match these byte edits. Your edits remain open.")
}

// MARK: - Accounts and models

extension WorkspaceError {
    static let enabledAccountAndModelRequired = WorkspaceError.invalid("Choose an enabled account and model.")
    static let browserOpenFailed = WorkspaceError.invalid("macOS could not open the browser. Check your default browser setting and retry.")
    static let chatGPTTestEmpty = WorkspaceError.invalid("The direct ChatGPT test returned no text.")
    static let speakerSuggestionModelRequired = WorkspaceError.invalid("Connect and select a model in Settings to suggest names.")
    static let dictationCleanupConnectionRequired = WorkspaceError.invalid("Connect OpenAI or ChatGPT in Settings to use dictation cleanup.")
}

// MARK: - Attachments and workspace resources

extension WorkspaceError {
    static let attachmentLimitExceeded = WorkspaceError.invalid("Attach up to 16 files at a time.")
    static let attachmentDestinationRequired = WorkspaceError.invalid("Choose local files and a workspace group or chat.")
    static let localWorkspaceLoading = WorkspaceError.invalid("The local workspace is still loading. Try again.")
    static let attachmentChatRequired = WorkspaceError.invalid("Choose a chat before attaching files.")
    static let chatMediaFolderCreationFailed = WorkspaceError.invalid("Could not create the chat media folder.")
    static let attachmentFileRequired = WorkspaceError.invalid("Attach files or reference an existing folder.")
    static let workspaceAssistantCreationFailed = WorkspaceError.invalid("Could not create the workspace assistant.")
    static let agentCreationFailed = WorkspaceError.invalid("The agent was not created.")
    static let resourceCreationFailed = WorkspaceError.invalid("The resource was not created.")
    static let existingFolderRequired = WorkspaceError.invalid("Choose an existing folder.")
    static let folderOpenFailed = WorkspaceError.invalid("The folder could not be opened.")
    static let workspaceUnavailable = WorkspaceError.invalid("Workspace is unavailable")
    static let requestedPathUnavailable = WorkspaceError.invalid("The requested path is no longer available.")
}
