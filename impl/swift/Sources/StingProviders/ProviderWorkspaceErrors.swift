import StingProtocol

// MARK: - Risk and progress decisions

extension WorkspaceError {
    static let classifierToolCall = WorkspaceError.invalid("Classifier attempted a tool call")
    static let classifierResponseTooLarge = WorkspaceError.invalid("Classifier response too large")
    static let invalidClassifierConfidence = WorkspaceError.invalid("Invalid classifier confidence")
    static let decisionServiceUnavailable = WorkspaceError.invalid("Decision service unavailable")
    static let invalidRiskDecision = WorkspaceError.invalid("Invalid risk decision")
    static let progressDecisionTooLong = WorkspaceError.invalid("The progress decision was too long.")
    static let progressDecisionToolCall = WorkspaceError.invalid("The progress decision attempted to call a tool.")
    static let progressDecisionTimedOut = WorkspaceError.invalid("The progress decision timed out.")
}

// MARK: - File replacement

extension WorkspaceError {
    static let atomicReplacementRequiresRegularFile = WorkspaceError.invalid("Only ordinary files can be replaced atomically.")
}

// MARK: - Terminal sessions

extension WorkspaceError {
    static let shellAlreadyStarted = WorkspaceError.invalid("Shell has already started.")
    static let remoteTerminalResizeFailed = WorkspaceError.invalid("Could not resize the remote terminal.")
    static let terminalResizeOpenFailed = WorkspaceError.invalid("Could not open the running terminal for resize.")
    static let terminalResizeFailed = WorkspaceError.invalid("Could not resize the running terminal.")
    static let terminalInputClosed = WorkspaceError.invalid("That command is no longer accepting terminal input.")
    static let terminalInputNotExpected = WorkspaceError.invalid("No command is waiting for terminal input.")
    static let invalidTerminalInput = WorkspaceError.invalid("Terminal input exceeds 64 KiB or contains NUL.")
    static let shellEnded = WorkspaceError.invalid("Shell has ended. Open a new shell to continue.")
    static let invalidShellCommandID = WorkspaceError.invalid("Invalid shell command identity.")
    static let invalidShellCommand = WorkspaceError.invalid("Shell command exceeds 64 KiB or contains NUL.")
    static let shellQueueFull = WorkspaceError.invalid("Shell queue is full. Wait for pending commands.")
    static let completionDuringCommand = WorkspaceError.invalid("Wait for the current command to finish before completing.")
    static let shellCompletionTimedOut = WorkspaceError.invalid("Shell completion timed out.")
    static let shellCompletionLimitExceeded = WorkspaceError.invalid("Too many shell completions. Type more characters.")
    static let shellEndedDuringCompletion = WorkspaceError.invalid("Shell ended during completion.")
}

// MARK: - ChatGPT accounts

extension WorkspaceError {
    static let chatGPTModelRequired = WorkspaceError.invalid("Choose a ChatGPT model first")
    static let chatGPTSignInRequired = WorkspaceError.invalid("Sign in to ChatGPT first")
    static let chatGPTSignInInProgress = WorkspaceError.invalid("A ChatGPT sign-in is already in progress")
    static let chatGPTSignInDeclined = WorkspaceError.invalid("ChatGPT sign-in was not approved")
    static let chatGPTRegistrationIncomplete = WorkspaceError.invalid("ChatGPT returned an incomplete registration")
    static let chatGPTTokensMissing = WorkspaceError.invalid("ChatGPT did not return sign-in tokens")
    static let chatGPTAccountMismatch = WorkspaceError.invalid("Choose the ChatGPT account you’re editing when the browser opens.")
    static let chatGPTAccountUnavailable = WorkspaceError.invalid("This ChatGPT account is no longer saved in Sting.")
    static let chatGPTPlanUsageRequired = WorkspaceError.invalid("Sign-in succeeded, but ChatGPT plan usage was not enabled. Reconnect and allow plan usage.")
    static let chatGPTConnectionRequired = WorkspaceError.invalid("Continue with ChatGPT in Connections first")
    static let chatGPTAccountChanged = WorkspaceError.invalid("The ChatGPT account changed during refresh; retry.")
    static let chatGPTReauthenticationRequired = WorkspaceError.invalid("Your ChatGPT session expired or was revoked. Choose Sign in again in Model Accounts.")
    static let chatGPTReconnectRequired = WorkspaceError.invalid("Please reconnect ChatGPT")
    static let chatGPTTokenExchangeFailed = WorkspaceError.invalid("ChatGPT token exchange failed. Please retry sign-in.")
    static let invalidChatGPTIdentityToken = WorkspaceError.invalid("Invalid ChatGPT identity token")
    static let invalidSigningKeyLocation = WorkspaceError.invalid("Invalid identity signing-key location")
    static let chatGPTSigningKeyMissing = WorkspaceError.invalid("ChatGPT signing key was not found")
    static let invalidChatGPTSignature = WorkspaceError.invalid("ChatGPT identity signature did not verify")
    static let invalidChatGPTIdentityClaims = WorkspaceError.invalid("ChatGPT identity claims did not verify")
    static let signInChallengeFailed = WorkspaceError.invalid("Could not generate sign-in challenge")
    static let accountOperationInProgress = WorkspaceError.invalid("Wait for account sign-in or refresh to finish.")
    static let chatGPTConnectionRefreshRequired = WorkspaceError.invalid("Refresh the ChatGPT connection in Sting before sending")
}

// MARK: - Command collectors

extension WorkspaceError {
    static let invalidCollectorText = WorkspaceError.invalid("Collector text must be at most 4096 bytes without NUL characters.")

    static func collectorExit(status: Int32, output: String) -> WorkspaceError {
        .invalid("Collector exited \(status): \(output)")
    }
}

// MARK: - Credential storage

extension WorkspaceError {
    static func credentialUnlockFailed(_ status: Int32) -> WorkspaceError {
        .invalid("Could not unlock credential storage (Keychain status \(status)).")
    }

    static func credentialSaveFailed(_ status: Int32) -> WorkspaceError {
        .invalid("Could not save credential storage (Keychain status \(status)).")
    }

    static func credentialMigrationFailed(_ status: Int32) -> WorkspaceError {
        .invalid("Could not import old Keychain credentials (status \(status)).")
    }
}

// MARK: - Dictation cleanup

extension WorkspaceError {
    static let dictationCleanupTooLong = WorkspaceError.invalid("Dictation cleanup returned too much text.")
    static let dictationCleanupToolCall = WorkspaceError.invalid("Dictation cleanup tried to use a tool.")
    static let dictationCleanupEmpty = WorkspaceError.invalid("Dictation cleanup returned no text.")
    static let dictationCleanupTimedOut = WorkspaceError.invalid("Dictation cleanup stopped responding. Kept the original transcript.")
}

// MARK: - Language servers

extension WorkspaceError {
    static func unsupportedPositionEncoding(_ encoding: String) -> WorkspaceError {
        .invalid("Unsupported language-server position encoding: \(encoding)")
    }

    static let unsavedEditsUnsupported = WorkspaceError.invalid("This server does not accept unsaved edits.")
    static let languageServerTimedOut = WorkspaceError.invalid("Language server timed out.")
    static func languageServerFailure(_ message: String?) -> WorkspaceError {
        .invalid(message ?? "Language server failed.")
    }

    static func languageServerDisconnected(_ executable: String) -> WorkspaceError {
        .invalid(executable + " disconnected.")
    }

    static let invalidLanguageServerMessage = WorkspaceError.invalid("Invalid LSP message.")
}

// MARK: - Gemini decisions

extension WorkspaceError {
    static let geminiDecisionConnectionRequired = WorkspaceError.invalid("Gemini Decisions needs a Google Gemini API-key connection.")
    static let invalidGeminiDecision = WorkspaceError.invalid("Gemini returned an invalid decision.")

    static func geminiDecisionHTTPFailure(_ status: Int) -> WorkspaceError {
        .invalid("Gemini Decisions returned HTTP \(status).")
    }

    static let geminiDecisionTooLarge = WorkspaceError.invalid("Gemini decision response exceeds its size limit.")
    static let decisionConversationRequired = WorkspaceError.invalid("No conversation supplied for the decision.")
    static let unknownGeminiRisk = WorkspaceError.invalid("Gemini returned an unknown risk level.")
}

// MARK: - Headless connections

extension WorkspaceError {
    static let invalidCredentialFile = WorkspaceError.invalid("Invalid credential file")
    static let credentialFileUnreadable = WorkspaceError.invalid("Could not read the provider credential file. Use a readable UTF-8 file containing only the credential.")
    static let invalidProviderCredential = WorkspaceError.invalid("The provider credential must be one non-empty token, without a Bearer prefix.")

    static func duplicateOption(_ option: String) -> WorkspaceError {
        .invalid("Specify \(option) only once.")
    }

    static func missingOptionValue(_ option: String) -> WorkspaceError {
        .invalid("\(option) requires a value.")
    }

    static let modelProviderRequired = WorkspaceError.invalid("--model requires --model-provider openai, claude or morph.")
    static let unsupportedModelProvider = WorkspaceError.invalid("Choose --model-provider openai, claude or morph.")

    static func modelSelectionRequired(_ prefix: String) -> WorkspaceError {
        .invalid("Set --model or \(prefix)_MODEL to a model available to your account.")
    }

    static func credentialSourceConflict(_ options: String) -> WorkspaceError {
        .invalid("Set exactly one of \(options). Credentials belong to your own provider account.")
    }
}

// MARK: - Browsing and model discovery

extension WorkspaceError {
    static let invalidBrowsingDirectory = WorkspaceError.invalid("Browsing directories must be absolute paths or start with ~/.")
    static let missingModelList = WorkspaceError.invalid("No model list returned")
}

// MARK: - OAuth callbacks

extension WorkspaceError {
    static let signInCallbackUnavailable = WorkspaceError.invalid("The local sign-in callback did not start. Please try again.")

    static func signInCallbackStartFailed(_ detail: String) -> WorkspaceError {
        .invalid("Could not start the local sign-in callback: \(detail)")
    }

    static let signInCancelledOrTimedOut = WorkspaceError.invalid("Sign-in was cancelled or timed out")
}

// MARK: - Private storage and accounts

extension WorkspaceError {
    static let invalidStateDirectoryOwner = WorkspaceError.invalid("State directory belongs to another account.")
    static let invalidPrivateStateFile = WorkspaceError.invalid("Private state must be an ordinary, single-link file owned by this account.")
    static let insecureSSHSocketDirectory = WorkspaceError.invalid("SSH socket directory is not private")
    static let enabledModelAccountRequired = WorkspaceError.invalid("Enable an account in Connections before sending.")
}

// MARK: - Settings files

extension WorkspaceError {
    static let settingsFileTooLarge = WorkspaceError.invalid("Settings file exceeds 1 MB")
    static let settingsRepairConflict = WorkspaceError.invalid("The settings file changed. Reopen the JSON editor before repairing it.")

    static func settingsFieldConflict(_ path: String) -> WorkspaceError {
        .invalid("Settings changed in another editor: \(path). Reload before saving this field.")
    }
}

// MARK: - Shell configuration

extension WorkspaceError {
    static let invalidShellPath = WorkspaceError.invalid("The shell must be an absolute executable path.")

    static func unsupportedIntegratedShell(_ executable: String) -> WorkspaceError {
        .invalid("The integrated terminal supports Bash and Zsh. Your configured shell is \(executable).")
    }

    static let shellCommandRequired = WorkspaceError.invalid("Enter a command.")

    static func shellSyntaxError(_ detail: String) -> WorkspaceError {
        .invalid("Shell syntax error: \(detail)")
    }
}

// MARK: - Speaker suggestions

extension WorkspaceError {
    static let speakerTranscriptTooLong = WorkspaceError.invalid("This transcript is too long for name suggestions.")
    static let speakerSuggestionToolCall = WorkspaceError.invalid("Name suggestions tried to call a tool.")
    static let speakerSuggestionsTooLong = WorkspaceError.invalid("Name suggestions exceeded the output limit.")
    static let speakerSuggestionsTimedOut = WorkspaceError.invalid("Name suggestions timed out. Speaker transcript is saved.")
}
