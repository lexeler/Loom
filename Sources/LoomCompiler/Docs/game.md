# Game core (Loom2D and Loom3D)

The fixed-step game loop, collision layers, game cameras, pixel art, tilemaps, sprite sheets, platformer controllers and pathfinding. Read it when a `Physics` or `Scene3D` becomes a game.

Games use a fixed-step loop, collision layers, a game camera, tilemaps, sprite sheets, a platformer controller and pathfinding. The full guide is the [game core guide](../../../docs/game-core.md).

```loom
import p2d
pixels tiles(palette: ["g": "#5bbf4a", "d": "#7a4b2a"], size: [16, 8], data: """
gggggggg dddddddd
gggggggg dddddddd
dddddddd dddddddd
dddddddd dddddddd
dddddddd dddddddd
dddddddd dddddddd
dddddddd dddddddd
dddddddd dddddddd
""")
pixels heroArt(palette: ["r": "#e53935", "k": "#222222"], size: [32, 8], data: """
..rrrr.. ..rrrr.. ..rrrr.. ..rrrr..
.rrrrrr. .rrrrrr. .rrrrrr. .rrrrrr.
.rkrrkr. .rkrrkr. .rkrrkr. .rkrrkr.
.rrrrrr. .rrrrrr. .rrrrrr. rrrrrrrr
..rrrr.. ..rrrr.. ..rrrr.. ..rrrr..
.rrrrrr. .rrrrrr. .rrrrrr. .rrrrrr.
.r....r. ..r..r.. .r...r.. r......r
.k....k. .k....k. ..k.k... k......k
""")
spritesheet hero(image: "heroArt", frame: 8, clips: ["idle": ["frames": [0]], "run": ["frames": [1, 2], "fps": 10], "jump": ["frames": [3]], "fall": ["frames": [3]]])
tilemap level(tileset: "tiles", tile: 8, legend: ["#": 0, "=": 1], collision: ["#": .solid, "=": .oneWay], markers: ["@": "spawn"], data: """
.@..........
......===...
############
""")
on land(id, speed) { if speed > 400 { p2d.cameraShake(0.4) } }
Physics(gravity: [0, 900], layers: ["hero", "ground"], world: [96, 24], camera: .follow("hero", deadZone: [16, 8])) {
    Tilemap("level", layer: "ground")
    Sprite("hero").offset(x: 8, y: 0).body(.platformer, layer: "hero", collidesWith: ["ground"], speed: 80, jumpHeight: 24).id("hero")
}.frame(height: 200)
```

In `pixels` data `.` is a transparent pixel and whitespace is ignored. `tilemap` data rows use the `legend` and `markers` characters (`.` is empty), so `############` is a row of solid ground tiles.

- Input capture: a game's keys reach `on key(code, down)` once the player clicks the game, which gives it keyboard focus; Esc gives focus back and still runs `on key("escape")`.
  Add `.onLook { yaw = yaw + dx * 0.2 }` to the game view for mouse look: the click then also locks the pointer (the cursor hides and the mouse turns the camera) and `locked` tells the game whether it is captured.
  While captured, scrolls and pinches over the game go only to its `onScroll`, `onSwipe`, `onMagnify` and `onRotate`. The host shows a "Press Esc to exit" notice by itself; don't draw one. See `onLook` in input.
- Loop: `Physics(timeScale:, tickHz:, paused:)` and `Scene3D(timeScale:, tickHz:, paused:)`; `on fixedTick(dt)` runs on fixed game time before physics steps; `p2d.time()` / `g3d.fixedTime()`. Results are identical on 60 Hz and 120 Hz displays.
- Layers: `Physics(layers: [names])` / `Scene3D(layers:)`, `.body(layer:, collidesWith:)` / `.body3d(layer:, collidesWith:)`; sensors and character controllers respect them; raycasts and shape casts take an optional `layers` last argument.
- Camera: `Physics(world: [w, h], camera: .follow(id, smoothing:, deadZone: [w, h], lookAhead: [sx, sy], lookAheadSmoothing:, bounds: [x, y, w, h], zoom:, shake:, shakeDecay:))` or `.fixed(at: [x, y])`; `Scene3D(camera: .follow(id, offset:, smoothing:, deadZone: [x, y, z], lookAhead:, bounds: [[x, y, z], [x, y, z]], shake:, shakeDecay:))`;
  `p2d.cameraShake(amount)`, `g3d.cameraShake(amount)`, `p2d.camera()`.
- Assets (top level, constants): `pixels name(palette:, size:, data:)`, `spritesheet name(image:, frame:, columns:, margin:, spacing:, clips:)` or `spritesheet name(aseprite: "hero.aseprite")`, `tilemap name(tileset:, tile:, columns:, margin:, spacing:, legend:, collision:, triggers:, markers:, data: | layers:, collides:)` or `tilemap name(tiled: "map.tmx")` (Tiled, `.tmx` or `.tmj` with its tileset files).
- Views inside `Physics`: `Tilemap(name, scale:, layer:, collidesWith:, friction:, draw:, collide:)` and `Sprite(sheet, clip:, flip:, speed:, playing:, scale:)`. A sprite can carry any `.body`. Both compile to the element's `game` property (the asset constant plus these options).
- Platformer: `.body(.platformer, speed:, acceleration:, airControl:, jumpHeight:, coyote:, buffer:, slope:, airJumps:, snap:, fallGravity:, lowJumpGravity:, maxFall:, keys:)`; `p2d.input(id, move, jump, down?)`, `p2d.controller(id)`, `on land(id, speed)`, `on jump(id)`.
- Feel: `haptic.tap("levelChange")` and `haptic.pattern(["generic", 60, "levelChange"])` (`import haptic`) give Force Touch trackpad taps for hits, pickups and level-ups; under an add-on budget only within 2 s of the player's click, key or command (see `haptic` in input).
- Sprites: `p2d.play(id, clip, restart?)`, `on spriteEvent(name, id, clip)`, `on spriteEnd(id, clip)`. A sprite on a body moved by `p2d.steer` plays `walk` while it moves and `idle` when it stops, and faces the way it goes.
- Under an effect budget (Telegram plugins) a sprite draws only `pixels` art declared in the document, at most 65536 pixels and 64 frames per sheet, 262144 pixels of sheets and 64 sprites per view; an image atlas or anything over the caps isn't shown. Tilemaps aren't available there.
- Tiles: `p2d.tile(x, y, layer?)`, `p2d.setTile(x, y, tile, layer?)` (tile numbers as `p2d.tile` returns them: legend index + 1, 0 for empty), `p2d.objects(type?)`, `p2d.path(x1, y1, x2, y2, diagonal?)`; tile triggers run `on sensor(triggerName, id)`.
- 3D navmesh: `.navmesh()` on scene nodes; `g3d.navPath(x1, y1, z1, x2, y2, z2)`, `g3d.navNearest(x, y, z)`, `g3d.navigate(id, x, y, z, speed?)`, `on arrive3d(id)`.

### NavGrid

`NavGrid("farm", origin: [x, z], size: [w, d], cell: 0.5, blocked: […], open: […])` inside a `Scene3D` is an invisible walking grid over the ground in world x and z: `origin` is its corner with the smallest x and z (default `[0, 0]`), `cell` defaults to 0.5.
Characters find routes on it with `g3d.path`, so a layout the player changes at runtime is followed at once, with no waypoint graph to maintain.

- Shapes: `[x, z, r]` circles, `[x, z, w, d]` boxes and `[x, z, w, d, degrees]` boxes turned about y like `.rotation([0, degrees, 0])`, or records `["x":, "z":, "r":]` and `["x":, "z":, "w":, "d":, "rot":]`. `open:` shapes cut back through `blocked:` ones, like a bridge over a pond.
- Updates: bind `blocked:` to state. When it changes, only the cells around the added, moved or removed shapes are rebuilt (a few hundred cells per item), and queries see the new layout from the next frame.
- `g3d.path(grid, from, to, radius?)` returns smoothed `[x, z]` waypoints starting at `from` that keep `radius` (default 0, at most 4 cells) away from blocked shapes: the straight line when it is clear, otherwise A* over the cells, then straight lines wherever they stay clear.
  The whole segment is checked, so a fence can block movement even between cell centres. Touching a boundary is allowed. A crossing through a blocked shape must stay inside one or more `open:` shapes inset by `radius`, with no gaps between the usable parts.
  When `to` is blocked or cut off, the route ends at the nearest point it can reach; a `from` inside a shape first steps out to the nearest free cell. `nil` when no free cell is available or a free `from` can see neither `to` nor a nearby free cell centre.
- `g3d.reachable(grid, from, to, radius?)` tells whether `to` is free and connected to `from`. `g3d.nearestFree(grid, point, radius?)` is the point itself when the agent fits there, otherwise the centre of the nearest free cell. Both suit a build mode's placement preview.
- Points are `[x, z]` or `[x, y, z]` (so `g3d.position(id)` works); points outside the grid are clamped to its edge, and the edge itself isn't a wall. The same layout and arguments always give the same route.
- Limits: under the add-on budget a grid has at most 65,536 cells (256 × 256) and 512 shapes (262,144 cells and 4,096 shapes in user documents), a search expands at most 20,000 cells, and a scene answers about 120 grid queries a second; the rest return `nil`.

```loom
import g3d
state route = []
on tap3d(id, x, y, z) { route = g3d.path("yard", [-8, -8], [x, z], 0.3) ?? [] }
Scene3D(camera: .perspective(position: [0, 14, 14])) {
    NavGrid("yard", origin: [-10, -10], size: [20, 20], blocked: [[2, 0, 1.2], [-3, 2, 4, 1, 30]])
    Mesh(.plane).size([20, 1, 20])
    Mesh(.cylinder).position([2, 0.5, 0]).size([2.4, 1, 2.4])
    Mesh(.box).position([-3, 0.5, 2]).rotation([0, 30, 0]).size([4, 1, 1])
    for p in slice(route, 0, 32) { Mesh(.sphere).position([p[0], 0.1, p[1]]).size([0.2, 0.2, 0.2]) }
}.frame(height: 240)
```
