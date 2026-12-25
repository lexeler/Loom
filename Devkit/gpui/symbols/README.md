# Symbols of the Linux and Windows client

Pictures for the names of SF Symbols that documents use (`Image("star.fill")`, `.symbol(size:weight:)`). They are drawn from [Phosphor Icons](https://phosphoricons.com) `@phosphor-icons/core@2.1.1` (npm package `core-2.1.1.tgz`, folder `assets`), unmodified outlines, under the MIT licence in [license.txt](license.txt). No outline of Apple's SF Symbols is used or traced: [names.tsv](names.tsv) only says which Phosphor icon stands for which name (`near` marks a looser match). `lock.shield.fill`, `lock.shield`, `xmark.octagon.fill`, `xmark.diamond`, `checkmark.diamond` and `rectangle.bottomthird.inset.filled` are composed by `build.py` from Phosphor's shield, lock, octagon, x and diamond and from plain rounded rectangles and bars; `square.dashed` uses `selection`. A name that is not in the table has no picture and `symbolAvailable` is false. macOS draws the system's own symbols.

`light`, `regular` and `bold` outlines are used for weights up to 300, 400 to 500 and 600 and over. Names ending in `.fill` use the solid icon and grow a stroke for the heavier weights.

SHA-256 of the package: `313332be6190b724da24107addd781799b48bf76b13963f24501112ffe1baadd`

[boxes.tsv](boxes.tsv) holds, for 158 names, the width and height of the box as thousandths of the point size for light, regular, semibold and bold. They are fitted by `fit.py` to sizes of macOS 26.5 that `measure.swift` printed for the names in `names.txt` (sizes 10, 12, 15, 19, 24 and 44, four weights; only these numbers are used, no shape). The box is rounded to whole points; against the measured numbers at 12 to 24 pt 78 % are exact and the rest differ by 1 pt. The drawing is scaled to fit the box and centred. Names without a row keep the size of their drawing. `names.txt` lists the names that were measured, two of them (`photo.artframe`, `squareshape.split.3x3`) have no picture.

Regenerate `../src/desktop/media/symbol_set.rs` with the folder `assets` of that package:

```sh
python3 -I build.py <package>/assets names.tsv boxes.tsv ../src/desktop/media/symbol_set.rs
```

Refit the boxes from a new measurement with `python3 -I fit.py <measured.tsv> boxes.tsv`.
