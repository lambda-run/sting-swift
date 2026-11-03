# STING inscription

The two lines render the Sindarin blade inscription:

> Maegnas aen estar nín. Dagnir in yngyl im.

“Sting is my name; I am the spider’s bane.” Wording and the Mode of Beleriand
are documented at https://elvish.org/gwaith/movie_inscriptions.htm .

This uses Tengwar Ariador's calligraphy, not a facsimile of the prop's engraved
lettering. In this full mode, vowels are separate tengwar; the long vowel in
`nín` takes an acute mark. `ae` uses the permitted separate a/e spelling.
Mode reference: https://www.tecendil.com/tengwar-handbook/#the-mode-of-beleriand-sindarin

Outlines were generated with `scripts/assets/export-inscription.swift` from Tengwar
Ariador by Igor Voloshin, pinned commit
`45f6371235c0facbf3e27fdf68da3d4e9de4f2f3`:
https://github.com/Ariador/tengwar-ariador

The fixed glyph sequences and their mapping are recorded in the export script;
they are not ordinary Latin text passed to an Elvish-looking font. The source pack includes a two-clause version and a single-line footer version.
The footer uses its natural aspect ratio; it is never squeezed into the sidebar. The generated SVG contains paths only. The app uses the transparent PNG
as a tinted mask; no font, shaping engine, or network fetch is required at runtime.
See `Tengwar-Ariador-LICENSE.txt` for the font's SIL OFL 1.1 notice.
