# 3D scenes (Loom3D)

3D scenes: cameras, meshes, lights, voxels, models and skeletal animation, views in 3D, 3D physics, vehicles and terrain. Read it for any `Scene3D`; the engine page [loom3d](../../../docs/loom3d.md) has the full guide.

```loom
voxels hopper(palette: ["w": "#f4efe6", "o": "#ff9f43", "k": "#222222"], size: [3, 3, 2], data: """
www www
wkw www
.o. .o.
""", scale: 0.2)

import g3d
state x = 0
on key(code) { if code == "right" { x += 1 } }
on tick(dt) { if g3d.hit("hero", "car") != nil { x = 0 } }

Scene3D(camera: .follow("hero", offset: [1, 7, 6], smoothing: 0.15), background: "#a8dcff", fog: [12, 30]) {
    Light(.ambient, intensity: 0.5)
    Light(.directional, intensity: 0.8, direction: [-0.4, -1, -0.5])
    Mesh(.plane).size([40, 1, 40]).color("#7bc96f")
    Voxels("hopper").position([x, 0, 0]).animation(0.12).id("hero")
    for i in range(6) key i {
        Mesh(.box).size([1.6, 0.8, 0.9]).position([i * 4, 0.4, -2]).move([3, 0, 0], wrap: [-12, 12]).color("#e5484d").tag("car")
    }
}.frame(height: 480)
```

### Scene3D

- `Scene3D(camera:, background:, fog: [near, far], fogColor:, shadows: true, paused: false) { … }` is a 3D scene drawn by Metal. The host must link Loom3D (`Loom3D.install()`); without it, or without a Metal device, it is an empty view.
  It needs a size (`.frame`, or the space its stack gives it). LoomDesktop on Linux and Windows draws it on the CPU ([limits](../../../docs/loom3d.md)).
  Its children are 3D nodes (`Mesh`, `Light`, `Voxels`, `Terrain`, `Model`, `GlyphGrass`, `Emitter3D`, `Group`, `Panel3D`), `for`, `if` and components; they get no layout and no layers (except the views inside a `Panel3D`). The scene's arguments are its `scene3d` property, and each node's arguments and 3D modifiers are one `node3d` record.
- Shadows: the directional light's shadow map (1024²) is fitted to the ground the camera sees, with 3 × 3 taps and an offset along the normal. `shadowStrength: 0.65` is the share of direct light a shadow removes and `shadowAmbient: 1` the share of ambient light kept in shade (lower it for clearly darker shade).
  Skinned models also darken the ground at their feet and block point lights as soft capsules (`contactShadows: false` turns that off).
- Tilt-shift: `tiltShift: [focus, band, blur]` makes the scene look like a miniature. The focus line sits at `focus` (a share of the height from the top, 0…1) and rows within `band` of it (0…0.5 of the height) stay sharp.
  The blur eases in from the band's edge to a radius of `blur` points (0…24, the Gaussian's standard deviation) at the top and bottom edges; `[0.55, 0.12, 5]` suits a camera looking down at the ground. It's off by default and with `nil`.
  The blur is in screen space: it follows the rows, not the depth of what is drawn. It blurs the scene and `.texture` panels, not `.layers` panels, and on an `.ascii(…)` scene it blurs the finished glyph frame.

- Several scenes: a view draws up to 4 `Scene3D`s at once (an inventory with its own small scene next to a full-screen world). Each has its own camera, renderer, drawables, tilt-shift and nodes; a scene that leaves the tree gives back its drawables at once, and models load once and are shared by every scene.
  Leave `background:` out (or give it alpha 0) to see the views behind a scene, and use `.ortho(size:)` for an item shown flat. Clicks and hovers go to the topmost scene under the pointer (the later one in the source), so an empty spot of a small scene never picks the world behind it; `g3d` calls by id reach the scene that holds the node.
  The first scene in the tree is the main one: only it runs `on tick`, `on fixedTick` and `on key`, holds `Panel3D`s and the audio listener; a `.sound` on a node in another scene plays as a 2D sound from its place on screen. Several scenes are drawn only when the document has more than one `Scene3D` or a `Scene3D` inside `for`; a fifth one stays empty.

### Glyph and glossy looks

`.ascii(…)` turns the frame into character cells; `.material(.glyphs(…))` and `GlyphGrass` draw glyphs on surfaces: [glyphs3d](glyphs3d.md).
`linear: true` with `.gloss` and `Emitter3D` are on [emitters3d](emitters3d.md).

### Cameras

- Cameras: `.perspective(fov: 50, position: [0, 6, 10], target: [0, 0, 0])`, `.ortho(size: 10, position:, target:)` (`size`: visible height), `.follow("id", offset: [0, 7, 7], smoothing: 0.15, fov: 45)` (looks at that node from `offset`, eased with time constant `smoothing` s; `size:` makes it orthographic).
  y is up; the default camera looks along −z. `shift: [x, y]`, a lens shift, moves the picture by that share of half the view, at most 4.

### Mesh

- `Mesh(.box | .sphere | .plane | .cylinder)`: unit primitives (a 1×1×1 box, a sphere and a cylinder of diameter 1, a 1×1 plane facing up), all centred on the origin. `.size([w, h, d])` (or one number) scales the mesh itself;
  `.position([x, y, z])`, `.rotation([x, y, z])` (degrees, applied x, then y, then z) and `.scale(s or [x, y, z])` make the node's transform, which a `Group { … }` passes on to its children. `.color("#rrggbb")` (also `#rgb`, `#rrggbbaa`, `0xRRGGBB`) or `.material(.lambert(c) | .unlit(c) | .pbr(c, roughness: 0.5, metalness: 0) | .glyphs(c, alphabet:))` (glyph materials: `loom docs glyphs3d`).
  `.castShadow(false)`, `.receiveShadow(false)`, `.visible(false)`.

### Light

- `Light(.ambient, color:, intensity: 0.4)`, `Light(.directional, color:, intensity: 1, direction: [x, y, z], shadow: true)` (the first one casts the scene's shadow map), `Light(.point, color:, intensity:, range: 8).position(…)` (at most 4) A scene without lights gets a soft ambient light and a sun with shadows.

### Voxels

- Voxels: `voxels name(palette: ["a": "#rrggbb", …], size: [x, y, z], data: """…""", scale: 1/16)` at the top level declares a model. `data` lists `y` layers from the ground up; each layer is `z` rows from back (−z) to front, each row `x` cells from left to right.
  `.` is empty, any other character is a palette key, and whitespace is ignored, so a layer per line or a row per line both work. The compiler checks it and stores it in the `.loomb` as a run-length grid (at most 64 per side and 60 colours). `Voxels("name")` places it (origin at the centre of its bottom face); `Voxels(palette:, size:, data:, scale:)` declares one inline.
  Every model is meshed once, with per-vertex ambient occlusion, and all its uses are instances of a single draw.

### Model

- Models and skeletal animation: `Model("hero.usdz")` (optional `color:`, `material:`) places a validated 3D asset: glTF 2.0 (`.glb`, or `.gltf` with embedded buffers), USDZ or OBJ, from a plugin package's `assets/` or from models the host registers (`Loom3D.registerModel(name:payload:)`, `Loom3D.registerModelPayload(name:data:)`).
  The renderer only consumes a validated model payload; a host should parse untrusted files out of process. glTF brings its meshes, metal/roughness materials, base colour texture, node hierarchy (animated nodes become joints, so a rigid propeller spins), skins and clips (LINEAR, STEP and CUBICSPLINE); morph targets are baked at their default weights.
  All `Model` nodes of the same asset share one GPU mesh, texture, skeleton and clip cache and render with GPU linear blend skinning in instanced draws; off-screen models are frustum-culled before skin evaluation and upload.
  - Playback modifiers: `.play("run", loop: true, blend: 0.2, speed?: 1, time?: 0)` starts a clip with optional cross-fade blending (lerp translation and scale, shortest-path slerp rotation); `.stop()` or `.stop(cond)` pauses playback; `.speed(1.5)` scales the playback rate; `.time(0.4)` seeks to a time in seconds;
    `.events(["walk": [[0.25, "step"]]])` adds keyframe events to any stored in the asset.
  - Layered blending: `.mix("run", weight: w, joint?: "chest", sync?:, loop?: true)` blends another clip over the playing one (up to 4 layers, applied in order; weight 0…1). Without `joint:` the layer follows the base clip's phase, so `.play("walk").mix("run", weight: speed)` is a locomotion blend;
    with `joint:` it moves only that joint's subtree and runs on its own clock, so `.mix("wave", joint: "chest")` waves while the legs keep walking. `sync:` overrides either default. Joints the layer clip doesn't animate keep the base pose; a changing `weight` costs nothing per frame.
  - Joint attachment: a `Model` may contain child 3D nodes (`Mesh`, `Group`, `Light`, `Model`, `Panel3D`) with `.attach("rightHand")` to follow a joint's animated world transform, or any sibling node may use `.attach(to: "hero", joint: "rightHand")`.
  - Parts: `.part("crop.tomato.ripe")` draws only that node or joint with its children, in every pass, and pick and hit see only it; an unknown name draws nothing and is logged.
  - Animation events and queries: `on animationEvent(name)` (or `(name, id)` / `(name, id, clip)`) runs when playback crosses a keyframe event; `g3d.play(id, clip, loop?, blend?, speed?)`, `g3d.stop(id)`, `g3d.setSpeed(id, s)`, `g3d.setTime(id, t)`, `g3d.jointPosition(id, joint)`, `g3d.clips(id)` and `g3d.joints(id)` control or inspect models from actions.
    `g3d.time()` reads the scene clock (rounded to 0.1 ms; it stops while the scene is paused or hidden, so it is not wall time).

- Leaf cards: a glTF primitive with a `_CARD` attribute (VEC2 corner offsets in model units, four vertices sharing the card's centre position) draws each card facing the camera around its centre (and facing the sun in the shadow pass), skinned like any vertex, so crowns stay full from every angle with few triangles. With `.glyphs(…, cutout:)` each card is one glyph-shaped leaf.
- `.materialColors(["hood": "#111111", "*": ["color": c, "texture": false, "tint": true]])` gives a Model's glTF materials their own colour by name, `"prefix.*"` or `"*"`, in every look; see [glyphs3d](glyphs3d.md#per-material-colour). Plugins need engine 1.9.0.
- `.meshes(hide: ["wear.*"], show: ["wear.legs.hakama"])` hides a Model's glTF mesh nodes by name (`prefix.*` matches a prefix; `show` wins over `hide`) in drawing, shadows, picking and bounds, while the skeleton, clips and rig keep running once for the whole model: outfits, hats and props on one character. It works with `.part`.

### Character animation

On a skinned `Model`, after its clips and before skinning, in the normal and ASCII renderers:
```loom
state x = 0.0
Scene3D(camera: .follow("farmer", offset: [0, 4, 7])) {
    Model("farmer.glb").position([x, 0, 0]).play("idle")
        .locomotion(walk: "walk", run: "jog", idle: "idle", speeds: [1.2, 2.8], face: true)
        .footIK(["foot_L", "foot_R"]).lookAt(target: "dog", joints: ["head", "neck", "spine_3"])
        .springBones(["scarf_1", "scarf_2", "scarf_3"], wind: [1, 0, 0.4]).mix("blink", additive: true).id("farmer")
}
```
- `.footIK(feet, weight:, maxStep: 0.45, align: true, tilt: 35, events: true)`: each foot (parent shin, grandparent thigh) lands on the Terrain, Mesh or Voxels under it (static, at least 0.25 wide), the hips follow the lower foot within `maxStep`, feet tilt to the slope, and a foot touching down sends `footstep` (third value: the foot) to `on animationEvent`.
  `dust: "#c9b48a"` also kicks up a small puff of glyphs at each footstep, drawn by the engine with no document work.
- `.lookAt(target: [x, y, z] | "id", joints: ["head", "neck"], eyes:, weight:, limits: [70, 40], smoothing: 0.15)`: the listed joints share the turn, head first; yaw and pitch stop at `limits` (degrees) and a target far behind fades out.
- `.springBones(chain, stiffness: 0.6, damping: 0.2, gravity: 0.6, wind: [x, y, z] | true)`: the chain lags behind motion and sways; `true` takes the scene's `.wind` fields. Up to 8 chains of 12 joints per model, fixed 120 Hz steps.
- `.locomotion(walk:, run:, idle:, speeds: [walk, run], lean: 1, face: false, turn: 10, blend: 0.25)`: the node's real speed picks idle or walk and blends run in phase; `speeds` are the speeds the clips were made for, so planted feet don't slide. The body leans into turns; `face: true` turns it to its motion. A playing clip other than these wins.
- `.mix(clip, additive: true)` adds the clip's motion relative to its first frame on its own clock.

### Motion, handlers and queries

- `.sway(wind: true, push: ["farmer"], radius: 1.2, stiffness: 6, damping: 0.6, amount: 1, kick: value)` tilts a node (and its children) around its origin on a spring with a slight squash: it leans with the scene's wind (gusts travel across a field as a wave), bends away from the nodes in `push` within `radius` and springs back with overshoot,
  and shakes once whenever `kick` changes (a counter for harvests or watering).
  It runs in the engine with no document work, deterministically, for up to 2048 nodes a scene, skipping nodes outside the view; the clock runs only while something sways. 2000 swaying nodes cost about 0.11 ms of CPU a frame.

- Motion: state drives every value, so a node moves when its state changes, and `.animation(seconds)` on it tweens position, rotation and scale to the new value (eased in and out) instead of jumping.
  `.animation(duration:, curve: "linear")`, the named curves, `cubicBezier` and springs time it like in 2D. A new value mid-tween starts from where the node is; a linear leg that arrives as the last one ended continues at the same speed.
  `.move([vx, vy, vz], wrap: [lo, hi])` moves a node at a constant velocity on the scene clock, wrapping each moving axis into `[lo, hi]`, with no document work: at scene time `t` it is at `position + velocity · t`. `.spin([x, y, z])` turns it in degrees per second.
- Handlers: `on tick(dt)` runs every frame while the scene is visible (at most 30 times per second in untrusted documents and 60 in user documents; `dt` in seconds); `on key(code, down)` as in Physics (`"left"`, `"right"`, `"up"`, `"down"`, `"space"`, letters; with one parameter only key downs);
  `on tap3d(id, x, y, z)` for a click on a node (its id or its nearest ancestor's, and the world point) or on the ground `y = 0` (`id` `""`). It runs on release, when the pointer moved at most 4 points; a longer drag goes to the scene's `.onDrag` and never taps, and control or right clicks don't tap. Clicks on interactive views above the scene go to them. A click focuses the scene for keys.
  `on hover3d(id, x, y, z)` runs only when the node under the pointer changes (`""` off nodes, over views or on exit); `.hoverable(false)` skips a node.
  It holds while a button is down or a drag, pinch or rotate is on, and while `.hoverPaused(true)` is on the scene (for a document's own camera glide), then rechecks.
  Only interactive content in a `Panel3D` (a button, a toggle, an `onTap`) takes the pointer from the scene; plain labels and decals let hover and taps through, and `.hoverable(false)` on a `Panel3D` lets everything through.
- Cadence: a scene with only ambient motion (sway, live glyphs, water, particles, `.move`, clips, tweens) runs at 60 Hz; pointer, keys, a moving or following camera, physics, NavGrid walks and `on tick` bring back the full rate for 1.5 s after the last input. `idleFps: busy ? 0 : 30` slows a quiet ticking scene until input.
- Time: live glyphs, water, particles, sway and cloud shadows stay continuous over sessions of days (no jump when the shader clock wraps), and `gust:` or `.wind` changes ease in over about 2 s instead of re-rolling every glyph at once.
- Memory: a scene hidden for 3 s gives back its drawables and shadow map (the next frame takes about 10 ms to restore them); model vertices, indices and texels live only on the GPU once uploaded; models leave memory 10 s after the last scene showing them closes and rebuild from their payload in a few ms.
- Queries (`import g3d`, pure, for actions): `g3d.position(id)` is the world position at this frame; `g3d.hit(id, tag, margin?)` is the id of the first node with `.tag(tag)` whose world box overlaps the box of `id` (shrunk by `margin` in x and z, so a raft under a standing node still counts); `g3d.pick(x, y)` is the node under a point of the scene; `g3d.time()` is the scene clock.
  Walking routes around a layout that changes at runtime: `NavGrid` with `g3d.path`, `g3d.reachable` and `g3d.nearestFree` (`loom docs game NavGrid`).

### Panel3D

- UI inside 3D: `Panel3D(width: 3) { any views }` places ordinary Loom views in the scene.
  The panel's box is laid out like a `ZStack` with a proposed width of 320 points (give it `.frame(width:)` for another), every 2D modifier styles that box, and `.position`, `.rotation`, `.scale`, `.move`, `.spin`, `.visible`, `.tag` and `.animation` place it like any node (its centre is the node's origin, facing +z).
  `width:` is the panel's width in world units (default: 100 points per unit). A panel's mode, width and depth are its `panel3d` property. Two modes:
  - `Panel3D(.layers)` (the default) keeps the views as real layers with a perspective transform from the camera, so text stays sharp and taps, hover, focus and VoiceOver work as everywhere else; Core Animation draws the panel over or under the whole Metal scene. `depth: .auto` (default) puts it under the scene when a node's box is between the camera and its centre;
    `.front` and `.back` force a side. Panels are ordered among themselves by distance. Pitfalls: a panel is never cut by a mesh (it is either over or under the scene), takes no shadows or fog, and is hidden while a corner is behind the camera; text magnified past 1:1 on screen softens.
  - `Panel3D(.texture)` draws the views into a texture on a quad of the scene: it is depth-tested, lit (`.material(.unlit)` turns that off), casts and receives shadows, and fogs like a mesh. The texture is redrawn when its views change, while they animate (up to 0.45 s) and once when an image or text in it loads.
    `bevel: r` bends a texture panel into a face of a rounded cube (edge radius r); six at `width / 2` from a centre close the cube, and the face nearest the camera draws shared edges. `shade: 0…1` fades in lighting.
    Texture memory is capped (8 / 32 / 64 MB for untrusted / user / app documents) by lowering its resolution. Taps reach the views through the same projection, unless a node's box hides the panel's centre.

### Physics in 3D

- Composition: a view can be a `Physics` body, sit in a `Panel3D` and run `.animation` at once. Its layer transform is its own `.scale`, `.rotation3D` and `.transform` (tweened by `.animation`), then the body's position and angle, then the panel's placement; taps and hover follow the result.
  A `Physics` container inside a `Panel3D` works as a surface in 3D, and a `Scene3D` inside a body moves with it.
- Physics (`Loom3DPhysics`, linked by Loom3D): `.body3d(type, shape:, density:, friction:, restitution:, bullet:, sensor:, events:, linearDamping:, angularDamping:, gravityScale:, fixedRotation:, velocity: [x, y, z], spin: [x, y, z], collide:)` on a `Mesh`, `Voxels` or `Group` makes it a rigid body.
  - `type` is `.dynamic` (default), `.static` or `.kinematic`. The shape fits the node: a box for boxes, planes (a 10 cm slab under the plane) and voxel models, a sphere for spheres, a 24-point hull for cylinders; `shape: .box | .sphere | .capsule | .hull` overrides it (`.hull` on a voxel model wraps its outer points).
    A `Group` body is a compound of one shape per mesh inside it, so a cross, a cart or a basket collides with its real parts.
  - Units are world units (metres), kilograms and seconds; the default is `Scene3D(gravity: [0, -9.81, 0])`.
  - A body starts where the document places the node, and from then on a dynamic body owns its position: `.position` changes are ignored (use `g3d.place`). Static bodies follow their node's position and rotation. A kinematic body follows its node's position, rotation, `.animation` tweens and `.move`/`.spin` by velocity, so it pushes what it touches;
    with `velocity:`/`spin:` (degrees per second) it moves on its own instead.
  - `sensor: true` reports overlaps and doesn't collide, `collide: false` takes the body out of collisions (joints still act), and `bullet: true` sweeps a small fast body against other dynamic bodies too (every body is already swept against static ones).

### Joints in 3D

- Joints: `.joint3d(to: "id", kind: .ball | .hinge | .fixed | .slider | .distance | .spring, at: [x, y, z], anchor: [x, y, z], axis: [x, y, z], lower:, upper:, motor:, force:, hertz:, damping:, min:, max:, length:, collide:)`, up to 16 per node.
  - `at` is the point on this body (in its own space, default its origin); `anchor` is the point on the `to:` body (in its space) or, without `to:`, a world point. Without `anchor` both bodies meet at `at`, so a distance joint keeps the current distance. `axis` is in this body's space (hinge default `[0, 1, 0]`, slider `[1, 0, 0]`).
  - Hinge `lower`/`upper` and `motor` are in degrees and degrees per second, slider ones in units and units per second, both for this body relative to the `to:` body: a positive `motor` slides it along `axis` or turns it counterclockwise about `axis`, and `upper` is its furthest offset that way. `force` caps the motor (default 1000).
  - `.spring` is a distance joint with `hertz:` (4) and `damping:` (0.5); `min:`/`max:` make a distance joint a range or a rope. A joint whose `to:` id doesn't exist yet waits for it and dies with either body.

### Characters and vehicles

- Characters: `.body3d(.character, step: 0.3, slope: 45, jump: 5, gravityScale: 1)` makes an upright kinematic capsule (fitted to the node's box) driven by a collide-and-slide controller instead of forces.
  `g3d.walk(id, vx, vz)` sets its horizontal velocity (units per second, kept until the next walk), `g3d.jump(id, speed?)` jumps when grounded, and `g3d.grounded(id)` reads whether it stands on ground no steeper than `slope:` degrees.
  It climbs ledges up to `step:` high, slides along walls and steep slopes, snaps down small drops, rides kinematic or dynamic bodies it stands on, and pushes dynamic bodies as a kinematic body does. Characters don't collide with each other (their category is a reserved bit, so `category:` does not apply); at most 16 per scene, three sweeps per step each.
- Vehicles: `.body3d(.vehicle, engine: 12, brake: 20, steer: 30, hertz: 4, damping: 0.5, travel: 0.3, grip: 1.2)` makes a dynamic chassis carried by raycast wheels.
  - Each wheel is a node with `.body3d(.wheel, vehicle: "chassisId", drive: true, steer:)` placed where the wheel sits at the top of its suspension travel (`steer` defaults to true for the wheels in front, towards −z, which is the chassis forward). The vehicle draws the wheel node (suspension, steering, rolling); it is not a body.
  - `engine` is the acceleration in m/s² at full throttle, `brake` the braking deceleration, `steer` the maximum angle in degrees (0…80), `hertz`/`damping` the suspension spring, `travel` its length and `grip` the tyre friction.
  - `g3d.drive(id, throttle, steer?, brake?)` (−1…1, −1…1, 0…1, kept until the next call) drives it, and `g3d.vehicle(id)` reads `["speed":, "wheels":, "contacts":, "steer":]`. At most 8 vehicles with 8 wheels each, one ray per wheel per step; wheels don't hit their own chassis.
  - Ragdolls are ordinary bodies with `.hinge` joints (with `lower:`/`upper:`) at knees, elbows, spine and neck and `.ball` joints at shoulders and hips. The gallery page **Vehicle & ragdolls** (`physics-vehicle-ragdoll-3d`) has a `Ragdoll(id:, x:, y:, z:, color:)` component of 11 boxes and 10 joints to copy.

### Custom physics, events and limits

- Custom physics: `.body3d(.custom, mass:, inertia:)` is a dynamic body with no behaviour; drive it from `on fixedTick` with `g3d.body`, `g3d.force`, `g3d.torque`, `g3d.applyImpulse`, `g3d.setSpin`, `g3d.orient`, `g3d.contacts` and `g3d.overlap`, and place the camera with `g3d.setCamera(eye, target, up?, fov?)`.
  The built-in modules `import x from "loom:vec3" | "loom:vec2" | "loom:flight" | "loom:wind" | "loom:chase" | "loom:steer"` need no files. The fixed tick has a CPU budget that freezes runaway logic (`Scene3D(tickBudget:)`, `g3d.tickBudget()`, `on budget3d(message)`). See "Write your own physics in Loom" in the [game core guide](../../../docs/game-core.md).
- Bodies move on the scene clock at a fixed 60 Hz (4 substeps, at most 4 steps per frame, interpolated), with no document work: the node's transform is written from the body, so `g3d.position`, `g3d.hit`, `on tap3d` and the follow camera see it. When every body sleeps the clock stops (unless something else in the scene moves).
- Physics handlers: `on collide3d(a, b, speed)` when two bodies start touching (ids of the nodes or of their nearest ancestors with one, `""` without; speed in units per second along the normal), `on sensor3d(sensorId, otherId)` when a body enters a sensor, `on settle3d()` when the world comes to rest. Up to 16 of each per frame.
- Physics actions and queries (`import g3d`): `g3d.push(id, dx, dy, dz)` adds velocity, `g3d.impulse(id, x, y, z)`, `g3d.setVelocity(id, vx, vy, vz)`, `g3d.spin(id, x, y, z)` (degrees per second), `g3d.place(id, x, y, z)`, `g3d.gravity(x, y, z)`, `g3d.motor(id, speed)`, `g3d.wake()`, `g3d.reset()` (every body back where the document places it);
  `g3d.velocity(id)` and `g3d.raycast(x1, y1, z1, x2, y2, z2)` (`["id":, "x":, "y":, "z":, "nx":, "ny":, "nz":]` or nil); `g3d.shapeCast(radius, x1, y1, z1, x2, y2, z2)` sweeps a sphere and returns the same record with the sphere centre at contact and `fraction`, or nil.
- Physics limits by trust (untrusted / user / app): 200 / 1000 / 16000 bodies and 100 / 1000 / 8000 joints; hulls of 32 / 64 points; sizes, densities (0.001…1000), friction (0…10), restitution (0…1; 1.5 for user and app documents) and speeds are clamped, and non-finite values are ignored.
  A world whose steps take longer than its budget (2 / 4 / 8 ms) 60 times in a row is paused, as is a scene over its frame budget.
- Cost: nodes with the same mesh and material are one instanced draw; nodes outside the camera are culled; the scene draws only while it is visible and something moves, tweens, follows or ticks, and once after each change otherwise. Limits by trust (untrusted / user / app): 500 / 5000 / 20000 nodes, 100k / 1M / 4M triangles and 24 / 96 / 256 MB of drawables.
  A scene over its frame budget (4 / 8 / 12 ms, 16 × in Debug builds) for 30 frames in a row is paused; a paused scene still places `Panel3D` views that appear or change, so they never sit flat at the scene's origin.

### Terrain

A landscape lies in local XZ, centred on the node. `size: [xCells, zCells]` counts cells. `cell:` is the distance between samples in local units. Each row runs from −X to +X, and rows run from −Z to +Z.

```loom
import g3d

on tap3d(id, x, y, z) {
    if id == "ground" { g3d.sculpt("ground", x, z, 3, 0.8) }
}

Scene3D(camera: .perspective(position: [12, 16, 20])) {
    Terrain(size: [128, 128], cell: 0.5,
            height: .noise(seed: 7, amplitude: 6, scale: 24, octaves: 4),
            style: .smooth,
            colors: [[0, "#3a7d44"], [4, "#8b8b8b"], [5.5, "#ffffff"]],
            steep: "#7a6a58")
        .body3d(.static).id("ground")
}
```

| Argument | Meaning |
|---|---|
| `height: .flat(h)` | Every sample starts at `h`. The default is `.flat(0)`. |
| `height: .grid(rows)` | A rectangular list of vertex heights. A 2×1 cell strip takes two rows of three samples. Without `size:` the size comes from the grid. Other sources default to 32×32 cells. |
| `height: .noise(seed:, amplitude:, scale:, octaves:)` | Deterministic fractal value noise. Heights span zero to the amplitude. `scale` is the first octave's lattice spacing in local units. Defaults: seed 0, amplitude 1, scale 16, four octaves. |
| `cell:`, `style:`, `step:` | Spacing defaults to 1. The default `.smooth` joins the samples with triangles and shades shared vertices with slope normals. In `.blocks`, each cell takes its −X, −Z corner height rounded to a multiple of `step:` (default 0.5). Equal adjacent tops can share a quad; only a drop to a lower neighbour needs a wall. |
| `colors:`, `steep:` | Height and hex colour pairs in local units. The renderer interpolates RGB between adjacent stops and extends the end colours. The default tint is white. An optional steep colour blends into slopes and block walls. |

A terrain has collision when it carries `.body3d()` or `.body3d(.static)`; both create a static heightfield from the samples. An explicit moving body type produces a warning and uses static collision. For blocks the collider interpolates the quantised samples across each cell, so a ball rolls up ramps at the visible steps.

In a handler, `g3d.height(x, z, id)` returns the world surface elevation and `g3d.normal(x, z, id)` its geometric unit normal. Without an id they query the first admitted terrain. Both return `nil` outside it. `g3d.sculpt(id, x, z, radius, amount)` raises or lowers samples under a circular brush with smooth falloff.
The scene keeps edits across position or material changes and clears them when the arguments inside `Terrain(...)` change.

- Large grids prepare their heights in the background before the first tick; surface queries return `nil` until then. A ready terrain's whole collider is active, even where chunks still load.
- Queries and collision see a sculpt immediately; the affected visual chunks redraw over the following frames.
- `tap3d` delivers the surface point. `g3d.pick(x, y)` returns the hit id, and `g3d.pick(x, y, true)` a record with `id`, `x`, `y` and `z`.

Limits: 128, 256 or 512 cells per axis (untrusted, user, app) plus one sample, and that side squared per scene. Spacing and step 0.01…100, elevations −1024…1024, amplitude 0…1024, noise scale 0.01…65536, a signed 32-bit seed, octaves 1…8, up to 16 colour stops.
The compiler checks literal inputs; runtime values use the same bounds and finite defaults. Visible chunk triangles count against the scene's triangle budget.
