# UI catalog

These targets exercise Sting's integration with OneShotUI. They are built
independently of the Sting app.

| Directory / target | Responsibility |
| --- | --- |
| `OneShotUICatalog` | Interactive AppKit catalog, native host wiring and application entrypoint |
| `OneShotUICatalogSupport` | Catalog-only state, fixtures, drawing and layout |
| `OneShotUICatalogHeadless` | Offscreen rendering and visual checks; no desktop interaction |
| `OneShotUICatalogTests` | CPU-only catalog tests |

Run `bash scripts/prepare-ui.sh` to fetch the pinned OneShotUI revision and
apply the tested fixes. SwiftPM compiles the fixtures as test support by default.
The preview scripts set `STING_CATALOG=1` to include the two executable hosts.
Only the catalog and tests need access to internal SDK state.
Reusable components, standalone examples, and component tests belong in the
OneShotUI repository. Keep examples that exercise `StingRender`, `StingAppKit`,
or `StingProtocol` here as integration coverage. To move a generic catalog card,
first give it a fixture and host that build against the OneShotUI package alone.

Build the interactive catalog with `STING_CATALOG=1 swift build --product OneShotUICatalog`.
`scripts/previews/build-ui-library.sh` packages the app and can build the legacy
native check harness. Building does not launch either executable.

Build the offscreen tool with `STING_CATALOG=1 swift build --product OneShotUICatalogHeadless`
or `scripts/previews/build-ui-library-headless.sh`.

Run routine validation with `bash scripts/checks/check-ui-library.sh`. Native
checks that create windows or drive the desktop require an explicit user request.
