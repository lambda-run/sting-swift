# Settings and command audit

- The palette and keyboard list now show one Glass toggle. The old Enable Glass
  command remains a hidden alias so saved shortcut overrides still work.
- Settings and Edit Keyboard Shortcuts opened the same window. The latter is now
  a hidden alias; both old shortcuts continue to work through hidden native menu
  accelerators. There is one visible settings entry.
- Palette toggles show their current state; the active theme is marked Current.
- Glass opacity and blur commands are allowed while a text field/dialog has focus,
  matching other appearance commands. Destructive workspace shortcuts remain
  blocked while editing text.
- Reset selected now displays the actual resolved default shortcut, including an
  automatically allocated shortcut, and indicates that Apply is still required.
- Voice shortcut enablement and microphone authorization remain separate actions:
  one controls the binding, the other requests an OS permission. File access and
  working-directory selection likewise have different effects.
- Close Window/Close Pane and Focus Composer/Edit or Chat remain separate because
  they target different scopes. Their existing shortcut bindings are retained.
