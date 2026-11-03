# Sting brand assets

The standalone leaf/vine mark is based on the user's approved Sting insignia concept. The normal mark inherits the current theme's foreground; attention uses ice blue. The Dock uses a rounded dark tile. White PNG backgrounds from the generated reference are not used in product UI.

- `sting-mark.svg`: self-contained vector, `currentColor`, transparent background.
- `sting-mark-white.png`, `sting-mark-black.png`, `sting-mark-blue.png`: transparent masks/variants.
- `Sting.icns`: shipping native app icon at multiple resolutions; `.iconset` is an ignored regeneration intermediate.
- `StingAppIcon.png`, `StingAppIconAttention.png`: normal/attention Dock tiles.

Generated design reference: `assets/avatar/sting-insignia-v1.png`, produced with OpenAI image generation from the user's Sting sword/leaf references, then approved in chat. Direction: a standalone black elven leaf/vine insignia with a pointed diagonal tip, inner leaf-shaped negative space and a small curled stem, no sword handle, no lettering, white background. The blue variant was generated as an ice-blue luminous treatment of that exact mark. The runtime uses the traced silhouette and its own tint/pulse rather than the raster reference background.

`scripts/assets/export-brand.swift` derives alpha masks and native icon sizes from that approved source. `scripts/assets/trace-brand.py` traces the mask into two SVG contours, preserving the inner negative space. `Sting.icns` contains PNG icon chunks and was decoded back into an iconset with Apple's `iconutil` to validate it.
