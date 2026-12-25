# Host screens and overrides

How a host ships screens, the state contract, run-time overrides, user components, host storage and the `meta` keys the app's screen host reads. To write a screen, read the `start` topic; this page is for screens a host presents.

[Bundled screens and overrides](#bundled-screens-and-overrides) · [Host storage](#host-storage) · [Opening a screen](#opening-a-screen) · [Screen metadata](#screen-metadata) · [Rules for app screens](#rules-for-app-screens)

## Bundled screens and overrides

- **Bundled screens.** A host screen is a file `<id>.loom` (for example `settings.main`). The host compiles it with `loomc` when it builds and ships `<id>.loomb`, which loads with no compilation at run time. Ids are 1 to 96 ASCII letters, digits, `.`, `_` and `-`; `components` and ids ending in `.default` are reserved.
- **Compiled format.** A `.loomb` carries a format version. An engine reads its own version and every older one, and refuses a newer one (`unsupported version N`).
  - The compiler writes the oldest version a document needs, so a screen that uses nothing new keeps its bytes and loads in older engines. Format 9 is written only for properties added after the first 256, such as `fontFeatures`.
  - A host that ships compiled screens outside its app build, such as an update channel, ships only documents built by an engine with the app's format version ([format versions](../../../docs/architecture.md#format-versions)).
- **The contract.** The `state` slots are the contract with the host.
  - The host sets the slots and receives `emit` events.
  - An override must keep every slot of the bundled screen, or it is rejected (`missing state: …`) and the bundled screen is shown. It may add slots of its own. Renaming a slot is removing one.
- **Overrides.** A host can read `<id>.loom` from an override folder it chooses, normally only in Debug builds.
  - The running screen reloads in place when the file changes and keeps its state. An edit that does not compile keeps the current document on screen; deleting the file brings the bundled screen back.
  - The host writes the bundled source next to it as `<id>.default.loom` to start from.
  - Only `.loom` source is accepted; a `.loomb` in the folder is always rejected.
  - Overrides run at `user` trust unless the host raises it: library functions with `app` access and `shader` blocks are rejected.
  - When the host requires signatures, a file without a valid signature (written through the host's tools) is ignored, so other programs can't replace the UI.
- **User components.** `components.loom` in the same folder holds components available to every override, compiled together with the host's prelude. A file component with the same name as a prelude component replaces it in that file.
- **The editor.** The Loom editor offers completion, a live preview, an inspector, and Save to apply. How it opens is up to the host.

More: [Screens, overrides and signing](../../../docs/overrides.md) and [the security model](../../../docs/security.md).

## Host storage

Host-only handlers (`on key` routing in the app, `on fieldKey`, `on paste`, `on swipe`) are in the `input` topic.

- **Storage.** A host `store` library gives a document its own key-value data under a namespace the host chooses: `state count = 0 from store.watch("count", 0)` follows a key, `store.set("count", count + 1)`, `store.remove(key)` and `store.clear()` change it, `store.get(key)` and `store.keys(prefix)` read it in actions (they are not reactive).
  A watched slot updates on the next main-thread turn, so an action that reads, changes and writes a value reads it with `store.get` (`let l = store.get("notes") ?? []`), not from the slot. A refused write (quota, too many keys, a bad key or value, too many writes) runs `on storeError(reason, key)`. Without a namespace from the host nothing is stored.

## Opening a screen

A document says how it opens, so the host needs no registration for it. The build writes `screens.json` next to the compiled screens: one record per document, with its `id` and, when they aren't empty, `requires` and `libraries`.

- **`requires account, peerId`** lists what the opener must supply. `account` is a signed-in account. Any other name is one of the document's `state` slots, and the opener must pass a value for it that isn't `nil`. The host refuses to open the screen when something is missing. A name that is neither is a compile error.
- **Parameters.** The opener's arguments are initial values of the document's `state` slots. Derive everything else from them in the document.
- **Opening metadata.** A `meta` value can read `state`: `meta analytics = kind == "away" ? "business.away" : "business.greeting"`. It is evaluated once, from the opener's arguments, before the screen is made. It can't follow later changes, and a source hasn't sent anything yet; use a `...State` key for a value that changes.
- **Bound libraries.** A host library can name a native type that serves one open screen, such as a session, an image source or a player (`LoomLibrary.binding`). A document that imports the library gets a new instance each time it opens. The library may declare no functions.

The compiler stores both lists as `meta requires` and `meta libraries`, so a document can't set these keys itself.

## Screen metadata

- **Metadata.** `meta key = value` tells the host how to present the screen. `title "Key"` is the localised title. The app's screen host reads these keys. LoomDesktop reads those of modals, popovers and the navigation bar that its README names. Standalone `loomc` and a plain `LoomView` accept them and ignore them:
  - `presentation`: `"modal"`, `"popover"`, or push (the default). A popover is sized by `width` and `height`, honours `autoclose` and `popoverBackground`, has no bar, and takes no focus unless `acceptsFocus`.
  - `button`: a localisation key for the modal's primary button, which runs `on primary()`. `buttonStyle` (`"destructive"`) styles it.
  - `buttonState`: the name of a state slot holding `["title": key, "enabled": Bool, "destructive": Bool]`, applied to the primary button after every update; a missing key keeps the default. `buttonEnabled`: a state slot; the primary button is enabled while it is truthy.
  - `returnKey`: the handler Return runs when no field or key handler takes it. A modal swallows a Return nothing takes, so it never reaches the window underneath. While any text field has text, a Return pressed without the user's send-key modifier (when the user sends with Cmd+Return) runs neither `returnKey` nor `done`.
  - `headerActive`: `true` keeps a modal's header in its active state, with the edge fade and blur, at any scroll offset.
  - `headerEdge`: `false` keeps a modal's header in its normal state at any scroll offset, so its edge fade and blur never cover content the screen draws under the header itself. With `header = true` and no `closeButton`, the modal keeps the 56 pt header height and its content inset without any header chrome.
  - `closeButton` and `analytics` are read by hosts that support them.
  - `done`: a localisation key for the Done button of a pushed screen; it and Return run `on done()`. `doneEnabled`: a state slot; the Done button is enabled while it is truthy. `doneState`: the name of a state slot holding `["title": key, "enabled": Bool, "loading": Bool, "hidden": Bool]`, applied to the Done button after every update.
  - `search`: a bool state slot. While it is truthy the host shows a search band at the top of the list: a search field with a cancel button that slides in. Each query change runs `on search(text)`. Hiding it, by the slot or by its cancel button (which sets the slot to false), clears the field and runs `on search("")`.
  - `rightButton`: a record state slot `["image": "icon.x", "label": "<l10n key>", "hidden": Bool]` shown as the navigation bar's right image button when there is no `done`. A click runs `on rightButton()`, and `ui.menu` from that handler opens at the button.
  - `barButtons`: a list state slot for several right bar buttons. Each item is `["id": "search", "image": "icon.chatSearch", "label": "<l10n key>"]` or `["id": "edit", "title": "<l10n key>"]`, with optional `"hidden": Bool`, `"enabled": Bool` and `"menu": true`. A click runs `on barButton(id)`;
    `"menu": true` runs it on mouse down instead, and `ui.menu` from that handler opens at the button. `label` is the VoiceOver label (a text button reads its title without one). It replaces `done` and `rightButton`, and the slot is re-read after every update. `meta barButtonsTextStyle = "navigation"` uses the navigation title font for textual `barButtons`;
    the default is the regular bar-button title font.
  - `sections`: a record state slot `["titles": [<l10n keys>], "selected": Int, "label": "<l10n key>"]`: a segmented control in the navigation bar's centre instead of the title. The host supplies one child controller per title before the view loads, and shows them over the page's own body. Each keeps its view and scroll position and gets its appear and disappear calls;
    the Tab key and a horizontal two-finger swipe page between them; swipe-back works only on the first section; the page is ready when the selected child is. A click, Tab or swipe writes `selected` and runs `on section(index)`; writing `selected` from the file switches the section.
  - `sectionScreens`: the documents of `sections`, one record per title: `["screen": "<document>", …]`, where the other fields are the initial `state` of that document. `sectionsPaging`: a Bool state slot; while it is false the swipe doesn't turn the sections. `sectionsBottom`: a number state slot, the height at the bottom that the sections leave to the page's own body.
  - `sensitive`: `true` for screens that hold payment card data. Only the bundled document runs: no override replaces it or is watched, and the host's snapshot of the current state (which a debug editor opens with) is empty.
  - `structuralAnimation`: seconds for rows inserted, removed or moved by any update, 0.2 by default in the app's screen host and 0 in LoomDesktop; 0 shows updates at once. The engine does not read it, so motion that must work everywhere uses `withAnimation` and a row `.transition` (the `animation` topic).
  - `imageReleaseDelay`: seconds after which a hidden macOS view gives up its pictures.
  - `nativesFollowAncestorScale`: `true` scales native content with the static scale of its ancestors on macOS.
  - `updateNativesOnScroll`: `false` moves native content with the scroll layer on macOS instead of updating it at every step.
  - `background`: the colour token under the screen, `background` by default; `"clear"` lets the view behind show through.
  - `tokens`: a record of theme token overrides for this document, read by the engine itself (the `theme` topic, Document tokens).
  - `tokensState`: the name of a state slot whose record of token overrides applies over `tokens` and follows the slot.
  - `keepsTimers`: `true` keeps `after`/`every` running while the view has no window (the `state` topic, Timers).
  - `acceptsFocus`: `false` keeps clicks from taking keyboard focus, so a search field above the screen stays focused.
  - `priority`: `"medium"`, `"high"`, `"modal"` or `"supreme"`, the screen's window key handler priority (`.low` by default). A pane shown as a navigation's empty placeholder sets the priority of that navigation's Escape, Return, Left and Right handlers.

## Rules for app screens

- Use theme tokens and `l10n` keys only. A screen never hard-codes user-visible text or colours that the theme owns.
- Keep geometry on whole points (no `51.5`), so nothing blurs at 1x.
- Keep every `state` slot of the bundled screen. Removing one breaks the contract, and the host rejects the override.
- Prefer prelude components (see the `prelude` topic; host only, empty in standalone `loomc`), so screens match the host's design.
