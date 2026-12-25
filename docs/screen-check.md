# Checking a screen

`LoomDesktop --check` runs a document without a window, with generated data, and reports what goes wrong while it runs. It has been run on macOS and Linux; the Windows build has the same code and has not been run. An ordinary run of a screen does nothing differently.

```sh
./LoomDesktop screens/chats.loom --check
./LoomDesktop screens/chats.loom --check --data none,one,many --steps open,scroll,resize,close --find rows-jump --json report.json
```

The exit status is 0 without findings, 1 with findings and 2 when the document can't be run. Without options it runs every kind of data, every step and every kind of finding. It takes `--prelude`, `--mock`, `--scenario`, `--theme`, `--strings`, `--media`, `--icons`, `--size` and `--scale` like a run of the screen. A screen that imports `telegram:` modules needs the app's `prelude.loom`. On Linux and Windows the libraries of `name.libraries.json` beside the document are read too.

## What a run does

The document runs once with each kind of data:

| `--data` | State |
|---|---|
| `mock` | the document's own state and mock file |
| `none` | every list of records in the state is empty |
| `one` | every such list has one record |
| `many` | every such list has 20,000 records, made from its own, with new ids and some longer texts; 200 where the screen builds every row, as a `for` outside a `List` does: the screen is first opened with 100 and with 200, and 200 stay when the rows built outside lazy lists grow with them |

The records are made with a fixed seed, so two runs see the same data. Each run plays these steps, one frame every 1/60 s on a clock of its own:

| `--steps` | What happens |
|---|---|
| `open` | 45 frames after the screen appears |
| `scroll` | the largest scroll view that isn't a pager goes down, comes part of the way back and goes down again |
| `resize` | the window gets 60 pt narrower, 120 pt wider and returns |
| `close` | no frames of its own yet: the screen is released at the end of every run, with or without this step |

`after` and `every` follow that clock. A picture from `--media` arrives 12 to 21 frames after the screen first asks for it, the same frame on every run.

## rows-jump

What the user looks at doesn't move unless they move it ([stable lists](list-stability.md)). `rows-jump` reports a view that moves by more than a point from one frame to the next, against the scrolling of that frame, and stays where it got to.

It says nothing when:

- rows were added, removed or reordered in that frame,
- the window changed size,
- the change announced an animation (`withAnimation`), or the movement goes on over several frames,
- the view is outside the window.

Wrong, the picture has no size of its own, so every row under it moves when it arrives:

```
ScrollView {
    List(spacing: 8) {
        for r in rows key r.id {
            VStack(alignment: .leading) {
                Text(r.name)
                Image("photo")
            }
        }
    }
}
```

```
photos.loom:7: rows-jump: moves 73 pt at once although nothing moved it (scroll/list/vstack[1]/text, data mock, step open, frame 14)
```

Right, the place of the picture is there before the picture:

```
Image("photo").frame(width: 120, height: 90)
```

## The report

Each finding is one line of text, `file:line: kind: message (element, data, step, frame)`. One finding is kept for each kind and line of the document: the first, in the order of the data and the steps. `--json` writes the runs and the findings:

```json
{"document": "screens/chats.loom",
 "runs": [{"data": "many", "rows": 20000, "size": [380, 720], "steps": ["open", "scroll"], "frames": 240, "seconds": 0.8}],
 "findings": [{"kind": "rows-jump", "line": 42, "element": "scroll/list/vstack[17]/image", "data": "many", "step": "scroll", "frame": 118,
               "message": "moves 14 pt at once although nothing moved it", "values": {"before": 212, "after": 226, "scrolled": 0}}]}
```

`element` is the view's `.id`, or its path by kind with the row's index.

## Adding a kind of finding

A kind is a type conforming to `CheckKind` in a file of its own under `Devkit/desktop/Sources/LoomDesktop/ScreenCheck/`, added to the list `CheckKinds.all`. A new instance sees one run. `start` gets the screen before the first frame, for a kind that has to turn something on. `see` gets each frame:

- `items`: the views of the tree with their line, path, origin and size in the window, parent and scroll views around them, and `work`, the place for what each view cost in the frame, which is empty until a kind counts it,
- `picture()`: the pixels of the frame, drawn only when a kind asks,
- `data`, `step` and `index`,
- `changed`: what happened since the frame before: scrolled distances, a resize, an announced animation, a change of state, a change of which rows exist,
- `screen`: the running screen.

It returns the findings it is sure of. `finish` returns what was waiting for a later frame.
