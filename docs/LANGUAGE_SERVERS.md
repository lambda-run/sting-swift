# Customize language tools

Open **Settings → Settings JSON…**, or edit
`~/Library/Application Support/Sting/settings.json` in the default profile.
Merge the `languageServers` object into your existing settings. Use a lowercase
file extension without a dot for each entry. For example, to use a local build
of the Zen language server for `.zen` files, add a TOML server, and turn off
language tools for `.jsonc` files, use the following entries. Substitute the
absolute paths to the tools you have installed.

```json
{
  "languageServers": {
    "zen": {
      "language": "zen",
      "executable": "/Users/me/bin/zen-lsp"
    },
    "toml": {
      "language": "toml",
      "executable": "/opt/homebrew/bin/taplo",
      "arguments": ["lsp", "stdio"]
    },
    "jsonc": { "enabled": false }
  }
}
```

Save the file. Sting reconnects affected local editors with the current buffer
and refreshes source previews. An external settings edit takes about a second
to register. Other editors keep their connections. Add separate `z` and `zh`
entries for those Zen extensions. Delete an entry to restore the default.
When replacing the binary at the same path, reopen the document to restart it.

Use trusted executables only. A server runs as you, receives the document’s
text including unsaved edits, and can access files. Arguments are passed
directly without shell expansion. Sting reads registrations from the user
profile. Opening a project does not load registration files from its tree.
Invalid settings leave the last valid configuration in effect. A missing
override executable disables tools for that extension until corrected.

## What ships

- The Zen grammar and compiler integration live in the separate `zen-lsp`
  helper. The bundled helper skips compiler diagnostics for read-only previews.
- Sting looks for `vscode-json-language-server` on PATH and in the usual macOS
  tool directories. Otherwise the bundled `sting-json-lsp` provides local syntax
  errors, semantic colors, token hover and completion for `true`, `false` and
  `null`. JSONC accepts comments and trailing commas. The bundled helper does
  not download schemas or provide schema-specific completions.
- Use Control-Space for completion and hover over an underline for its diagnostic.
  The settings editor also validates Sting’s own preferences on save.

A replacement must speak the Language Server Protocol over standard input and
output with UTF-16 positions. Preview colors require full semantic tokens.
Language servers run in separate processes. The settings file cannot load
native libraries into the UI or add new windows or menu commands.
