# UI catalog

These are runnable examples and their fixtures, not dependencies of the Sting application.

| Directory / target | Responsibility |
| --- | --- |
| `OneShotUICatalog` | Interactive AppKit catalog, native host wiring and application entrypoint |
| `OneShotUICatalogSupport` | Catalog-only state, fixtures, drawing and layout |
| `OneShotUICatalogHeadless` | Offscreen rendering and visual checks; no desktop interaction |
| `OneShotUICatalogTests` | CPU-only catalog tests |

Shared components live in `Packages/OneShotUI`. Reusable text editors belong to
`OneShotUIAppKit`; Sting-specific native hosting shared by the application and
catalog belongs to `impl/swift/Sources/StingAppKit`. `StingRender` contains the
production rendering models and does not depend on the catalog.

Build the interactive catalog with `swift build --product OneShotUICatalog`.
`scripts/previews/build-ui-library.sh` packages the app and can build the legacy
native check harness. Building does not launch either executable.

Build the offscreen tool with `swift build --product OneShotUICatalogHeadless`
or `scripts/previews/build-ui-library-headless.sh`.

Run routine validation with `bash scripts/checks/check-ui-library.sh`. Native
checks that create windows or drive the desktop require an explicit user request.
