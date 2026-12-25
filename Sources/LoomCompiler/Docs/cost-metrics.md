# Screen cost metrics

`loomc check` estimates screen cost after compilation by scanning the already-built `Document` once. It does not parse source again and is not used by ordinary compilation, live reload or the application compile service.

The five static metrics are:

| Metric | Meaning |
| --- | --- |
| `views` | Materialized view nodes. Structural conditionals, groups, bindings and repetitions are transparent. |
| `layers` | Renderer surfaces and layer-affecting modifiers such as opacity, clipping, transforms and effects. |
| `blurs` | Blur, backdrop, glass, shadow and shader effects. |
| `workPerRow` | View, effect and expression work below a list, grid, horizontal list or repetition. |
| `workPerFrame` | Animation, timer, scroll and frame-driven update work. |

A top entry includes the compiled source location and reason. Its text form is `file:line:column — kind metric=value; rowMultiplier=n; frameMultiplier=n; reason=text`; a missing column is printed as `file:line`. Repeated row and frame scopes increase the corresponding multiplier.

## Wrong and right

Both examples compile. The first puts an expensive effect in repeated content; its sibling budget can produce a cost warning. The second keeps the effect at screen scope and keeps row content simple.

```loom
List { Text("message").blur(8).shadow(radius: 4) }
```

```loom
VStack { Text("message").blur(8).shadow(radius: 4); List { Text("message") } }
```

The warning is diagnostic and does not change `report.ok`. It is not a compile warning and does not claim a runtime failure.

## Limits and output

A sibling `screen.budget.json` keeps existing numeric runtime limits and may add a `cost` object:

```json
{"frameMs":16.67,"cost":{"views":120,"layers":40,"blurs":8,"workPerRow":24,"workPerFrame":12}}
```

`loomc check --json` preserves `files`, `checked`, `nodes`, `issues` and `ok`. For one screen, `cost`, `costLimit`, `costLimitSource` and `costRegressions` are single-screen values. For a directory they are file-keyed objects.

For a directory the text output and the `top` list name only the screens over their limits. Cost limits reject unknown names, negative or non-finite values and fractional `hitches`; a violation is a warning.

## Calibration

Static estimates are ordinal planning signals. Runtime profiling measures the actual host and fixture. The calibration below records representative Release measurements; the runtime columns are `openMs/updateMs/scrollMs`, `layers/flatLayers`, `evaluations/renderPasses`, and `memoryDeltaBytes`.

| Screen | static views/layers/blurs/row/frame | runtime open/update/scroll ms | runtime layers/flatLayers | runtime evaluations/renderPasses | memoryDeltaBytes |
| --- | --- | --- | --- | --- | --- |
| chat.recipe.loom | 46/15/0/106/2 | 0.605/0.086/0.419 | 83/0 | 284/1 | 507904 |
| profile.recipe.loom | 59/21/0/38/1 | 0.357/0.019/0.374 | 41/9 | 120/1 | 360448 |
| media.recipe.loom | 51/12/0/75/2 | 0.932/0.284/0.001 | 58/18 | 140/1 | 770048 |

The layers of the chat and the media recipe show why static `layers` is an estimate from the source and doesn't replace profiling in the host: a row counts once, however many rows the data has. Use the hotspot locations to choose the next measurement.
