# Time zone data

Foundation on Linux and Windows has its own time zone data. In Swift 6.2.3 it is version 2023b. LoomDesktop gives it these files at its start. They are version 2026f of `tzdata/icunew/2026f/44/le` in [unicode-org/icu-data](https://github.com/unicode-org/icu-data), with the Unicode license.

To update, replace all four `.res` files with those of a newer version, and change the version here and in `ZoneDataTests`. If a Swift release has newer data than these files, `testTheFilesAreNewerThanFoundation` fails. Then update or remove them.
