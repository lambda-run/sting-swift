# Developer tools

Run from any directory with `zsh /path/to/sting/scripts/dev.sh …`.

- `build.sh [debug|release]`: compile, package and sign the application. `make build` / `make release` call this.
- `dev.sh check interactions`: native text selection, pasteboard/drop and button geometry.
- `dev.sh check glow` / `check clipping`: execute the actual Metal shaders.
- `dev.sh check agent`: real daemon + local HTTP fixture; requires a build first.
- `dev.sh preview workspace <snapshot.json> <output-directory>`: render a supplied snapshot without changing app state.
- `dev.sh preview models <output-directory>` / `preview activity`: native model controls and notebook/action examples.
- `dev.sh profile workspace [node-counts…]` / `profile metal` / `profile notebook`: optimized, reproducible performance measurements.

`checks/`, `previews/`, and `profiling/` hold the tool implementations. The runner builds shared modules under `.build/tools`; it does not depend on Xcode's internal object-file layout. Outputs go under `.build` or `dist`, both ignored by Git.

`assets/` contains optional artwork regeneration tools. `models/fetch-parakeet.py` downloads pinned speech weights to ignored `.models`; it is never part of a normal build. Asset regeneration and model downloads are deliberate manual steps, not tests. Python tools use the standard library only.
