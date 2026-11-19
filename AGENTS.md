# Testing on the user's Mac

Use Release builds for app delivery and launch (`scripts/build.sh release`).
Do not deliver Debug app bundles unless the user explicitly requests one.
Replace `dist/Sting.app` for each delivery; do not create separately named app bundles.

For small UI changes, use targeted checks and a Release compile. Use
`bash scripts/checks/check-ui-library.sh` for broad UI changes or explicit full-suite
requests; it runs the OneShotUI package tests and headless catalog tests.

Do not run desktop-driving tests on the user's Mac unless the user explicitly
requests them. This includes launching or activating apps, opening test windows,
changing focus, posting OS input, moving the cursor, and using computer-use tools
for testing. A task to implement or validate UI changes does not grant this
permission. A command-line consent flag alone does not grant permission either.

Offscreen command generation, image rendering and model/layout tests are allowed
when they do not create/order windows, activate applications, inspect the desktop,
post OS input or read/move the cursor. Prefer the CPU-only headless suite by default.

The legacy native gallery harness requires `--allow-desktop`; use it only after
an explicit user request, preferably on an isolated test machine. Native focus,
IME, and system interaction checks remain manual or isolated-machine checks.
