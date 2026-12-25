# 3D models and skeletal animation

How `Model(...)` nodes get their data and play it: the `LoomModelPayload` format and its limits, the `LoomGLTF` glTF 2.0 importer, how a host supplies models, shared assets and GPU skinning in Loom3D, clip playback, cross-fades, layers, events and joint attachments.
Read it when you put a rigged or animated model in a `Scene3D`, import glTF, or wire model loading into a host. The `Model` syntax is in the [scene3d](../Sources/LoomCompiler/Docs/scene3d.md) topic (`loomc docs scene3d`).

Related pages: [Loom3D](loom3d.md) (scenes, panels, limits), [Security model](security.md) (trust levels), [Devkit](../Devkit/README.md) (plugin packages).

## Example

```swift
import g3d

state clip = "walk"
state lastEvent = ""

on animationEvent(name) { lastEvent = name }

Scene3D(camera: .perspective(fov: 45, position: [0, 2.2, 5], target: [0, 1, 0])) {
    Light(.ambient, intensity: 0.5)
    Light(.directional, intensity: 0.9, direction: [-0.4, -1, -0.5])
    Model("hero.usdz") {
        Mesh(.box).size([0.08, 0.7, 0.04]).position([0, 0.35, 0]).attach("rightHand")
        Panel3D(.texture, width: 1.4, depth: .front) {
            Text(clip).color("#ffffff").padding(h: 8, v: 3).background("#101726cc").cornerRadius(7)
        }.position([0, 0.5, 0]).attach("head")
    }
    .position([0, 0, 0])
    .play(clip, loop: true, blend: 0.2)
    .speed(1.0)
    .events(["walk": [[0.25, "step_l"], [0.75, "step_r"]]])
    .id("hero")
}.frame(height: 420)
```

`hero.usdz` here is the engine's demo character: a host or test makes it available with `DemoCharacter3D.register()`. `DemoGLTF3D` builds `robot.glb`, a glTF demo with `idle`, `walk`, `run`, `wave`, `dance` and `jump` clips.

## Pipeline

```
untrusted .glb / .gltf / .usdz / .obj
       │
       ▼  host's sandboxed import process (LoomGLTF for glTF; the host's own extractor for USD/OBJ)
LoomModelPayload bytes (v1 static, v2 skinned and animated, v3 with cut-outs, blending, glow, texture wrapping or vertex colours), validated before they leave the process
       │
       ▼  decoded and validated again under the view's trust limits
Model3DAsset (shared, cached in ModelLibrary) ──▶ AnimationPlayer3D (per node) ──▶ Metal GPU skinning
```

- For models, `Loom3D` depends only on the `LoomModelPayload` module, which decodes payloads through the bounds-checked byte readers of the dependency-free `LoomWireBytes` module. It never links SceneKit, ModelIO or `LoomGLTF`, so untrusted model files never reach a parser in the process that renders them.
- `Sources/Loom3D/Portable` holds the model asset, clip playback, character rigs and mesh builders. It imports no Apple framework and also builds on Linux and Windows. The Metal renderer keeps its buffers and textures in the `upload` of a submesh or a texture, which releases the CPU copy.
- Payloads contain only flat numeric geometry buffers, RGBA8 pixel arrays, joint matrices, TRS keyframe arrays and UTF-8 names. There is no executable content.
- `LoomGLTF` is pure Swift and runs wherever the host puts it; a host should run it, and any USD/OBJ extraction, in a sandboxed process with no network or file access and send back only the payload.

## Supplying models (host API)

| API | Use |
|---|---|
| `LoomView(…, models:)` (a `LoomModelAssetSource`: `modelAssetScope`, `modelPayloadData(named:)`) | Per-view source, set when the view is created; used for plugin packages. When set, it is the only source for that view; assets are cached under its scope (a package digest, for example). |
| `Loom3D.registerModel(name:payload:)`, `Loom3D.registerModelPayload(name:data:)` | Registers a model for app-trusted documents. |
| `Loom3D.modelLoader` | Asynchronous loader for app-trusted documents: called with a name, answers with payload bytes. At most 64 requests per scene; the scene redraws when the model arrives. LoomDesktop asks it too. |
| `Loom3D.unregisterModel(name:)`, `Loom3D.clearModelCache()` | Removes a registration or empties the shared cache. |

Model names are 1–200 bytes. Below app trust, a view without a `models` source resolves no models.

Without `LoomView`, supply the same `LoomModelAssetSource` to `SceneDriver3D(trust:models:)` or set `Options.models` in LoomDesktop. The [desktop CLI](../Devkit/desktop/README.md) accepts `--models` with a JSON map of names to payload files. A source resolves names within its own scope. If it has no entry, that model stays absent even if an app registered the same name globally.

## Payload format (`LoomModelPayload`)

`ModelPreviewPayload` uses the little-endian magic `0x334D4754` (`TGM3`) for every version; the next 32-bit field is the version.

| Version | Contents |
|---|---|
| v1 | Meshes (positions, normals, optional UVs, triangle indices, material index), PBR/Phong/constant materials, RGBA8 textures. |
| v2 | All v1 data plus optional per-mesh skinning (`4 × UInt16` joint indices and `4 × Float` normalised weights per vertex), an optional `Skeleton` (joint names, parent indices, local bind transforms, inverse bind matrices) and an `AnimationClip` list (name, duration, per-joint T/R/S keyframe tracks, keyframe event markers). |
| v3 | All v2 data plus optional fields. Bit 4 in the flags of a material adds 32 bytes after its name: alpha mode (0 opaque, 1 mask, 2 blend), cutoff, wrap modes, emissive colour, emissive texture and its wrap modes. Wrap modes are one `UInt32`: U in bits 0 and 1, V in bits 2 and 3, each 0 repeat, 1 clamp or 2 mirror. Bit 32 in the flags of a mesh adds vertex colours, 4 bytes per vertex, before the indices. Bit 64 in the flags of a mesh adds morph targets after them: a count, a `Float` rest weight per target, then for each target its flags (`1` positions, `2` normals) and those deltas. A file with morph targets ends with a list of morph clips: name, duration and, for each moving mesh, key times and one weight per target and key. Bit 256 in the flags of a material adds a normal map after that (texture index and `Float` scale), bit 512 the index of a texture with occlusion in red, roughness in green and metalness in blue. |

`ModelPreviewPayload.encoded()` selects v3 when a model uses one of these fields, v1 when it has no skeleton, skin weights or animation clips, and v2 otherwise. A reader refuses a version or a flag that it doesn't know.

### Limits (`ModelPreviewLimits`)

| Limit | `.standard` (app) | `.plugin` (user) | `.untrusted` |
|---|---|---|---|
| Input file size | 64 MiB | 4 MiB | 2 MiB |
| Payload bytes | 128 MiB | 16 MiB | 8 MiB |
| Meshes | 4,096 | 256 | 64 |
| Materials | 1,024 | 128 | 32 |
| Textures | 32 | 8 | 4 |
| Vertices | 1,500,000 | 100,000 | 25,000 |
| Triangles | 2,000,000 | 150,000 | 35,000 |
| Texture dimension | 1,024 px | 512 px | 256 px |
| Texture bytes | 48 MiB | 8 MiB | 4 MiB |
| Joints | 256 | 128 | 64 |
| Animation clips | 64 | 64 | 16 |
| Keyframes per track | 16,384 | 4,096 | 2,048 |
| Total keyframes | 500,000 | 65,536 | 16,384 |
| Events per clip | 256 | 64 | 32 |
| Name bytes | 256 B | 128 B | 128 B |
| Clip duration | 3,600 s | 600 s | 300 s |

`ModelLibrary.limits(for:)` maps a view's trust to these limits.

### Validation

Every decode rejects:

- unknown magic or version, trailing bytes and truncated buffers;
- arithmetic overflow in byte counts or stride multiples;
- non-finite positions, normals, UVs, weights, matrices, durations or keyframe times;
- out-of-range vertex, material, texture or joint indices;
- negative skin weights, more than 4 influences per vertex, and skinning without a valid skeleton (valid weights are normalised to sum to 1);
- cyclic joint hierarchies and parent indices outside `-1 ..< jointCount`;
- non-monotonic keyframe times, duplicate clip names, and path separators in joint, clip or event names;
- zero or non-unit quaternions;
- morph deltas that don't match the vertices of their mesh, weights past ±1000, morph tracks of a mesh without targets, and two tracks of one mesh in a clip.

## glTF 2.0 (`LoomGLTF`)

`GLTFImporter.payload(from:options:)` turns a `.glb` or `.gltf` into a `ModelPreviewPayload`, so everything after import (validation, `Model3DAsset`, GPU skinning, instancing, culling, attachments, events) is the same as for other formats. It depends only on `LoomModelPayload` and `LoomWireBytes`. PNG, JPEG, WebP, KTX2 and DDS textures are decoded in Swift on every platform. Embedded colour profiles are ignored.

| glTF | Payload and engine |
|---|---|
| Meshes: `TRIANGLES`, `TRIANGLE_STRIP`, `TRIANGLE_FAN` (points and lines are skipped), indexed or not, `POSITION`, `NORMAL`, `TEXCOORD_n`, sparse accessors, `KHR_mesh_quantization` | One payload mesh per primitive instance. Static meshes are baked to world space (normals by the inverse transpose, winding flipped under mirroring); missing normals are generated. |
| `EXT_meshopt_compression`, `KHR_meshopt_compression` (required or optional) | A compressed buffer view is decompressed when the file is read: attributes, triangles and index sequences, with the octahedral, quaternion, exponential and color filters. If the extension is optional and the file has an uncompressed copy, the copy is read instead. |
| `KHR_draco_mesh_compression` (required or optional) | The indices and the listed attributes of a primitive are decompressed when it is read. If the extension is optional and the file has uncompressed data, that data is read instead. |
| Materials: `pbrMetallicRoughness` base colour factor (linear, converted to sRGB), metallic and roughness factors, `doubleSided`, `KHR_materials_unlit` | PBR or constant material. A `metallicRoughnessTexture` multiplies them in every pixel, or is averaged into them when it can't be used as a map. |
| `normalTexture` with `scale`, `occlusionTexture` with `strength`, `metallicRoughnessTexture` | Maps for lit materials. Occlusion, roughness and metalness share one RGBA8 texture. A map is used when it has the same UV set, transform and wrap modes as the base colour, every mesh of the material has these UVs, and the limits have room; base colour and emissive textures come first. A normal map without blue, such as BC5, gets it from red and green. `TANGENT` isn't read: the tangent comes from the positions and UVs of the triangle. A node's own `.material(…)` replaces roughness, metalness and occlusion, and keeps the normal map. Scenes with `linear: true` use the same maps, and `.gloss` counts as a material there. |
| `alphaMode` and `alphaCutoff` | `MASK` drops the pixels below the cutoff, also in shadows. `BLEND` mixes with what is behind, see [Cut-outs and blending](#cut-outs-and-blending). |
| `emissiveFactor`, `emissiveTexture`, `KHR_materials_emissive_strength` | Added after the light and before the fog, at most white. Emissive textures are loaded after all base colour textures, so they never push one out of the limits. One that can't be read or uses other UVs than the base colour is dropped with its factor. |
| `COLOR_0` | Multiplied with the base colour, eight bits per channel. Colours that can't be read are ignored. Their alpha counts when the material’s `alphaMode` is `MASK` or `BLEND`. |
| Sampler `wrapS` and `wrapT` of the base colour and emissive textures | Repeat, clamp or mirror. Filters are ignored: textures are filtered linearly. |
| `KHR_node_visibility` | A node with `visible: false` and everything below it is left out, also when an animation would show it later. If a model has nothing else, the flag is ignored. |
| `baseColorTexture` (PNG, JPEG, still WebP via `EXT_texture_webp`, KTX2 via `KHR_texture_basisu` or DDS via `MSFT_texture_dds`) from a buffer view or data URI | RGBA8 texture, downscaled to `maxTextureDimension`; dropped (the material keeps its colour) past `maxTextures` / `maxTextureBytes`. Its alpha counts only when the material's `alphaMode` is `MASK` or `BLEND`. |
| Base colour UVs: `baseColorTexture.texCoord` and `KHR_texture_transform` (required or optional) | Each primitive keeps one UV set. The extension’s `texCoord` overrides the texture’s set (default `0`). Scale, rotation in radians about the origin and offset are applied in that order, **before** converting V to `1 − V`. UVs are not clamped. |
| Node hierarchy: TRS or `matrix`, default scene or all roots | Skeleton joints: every skin joint and every animated node with a mesh below it, plus their ancestors, so joint names are node names (`.attach("head")`). Meshes on non-skinned nodes under an animated node are bound rigidly to it (a spinning propeller). |
| Skins: `joints`, `inverseBindMatrices`, `JOINTS_0/1`, `WEIGHTS_0/1` | All skins share one skeleton; a node bound by two skins with different inverse bind matrices is duplicated (`name~skin`). The 4 largest influences are kept and normalised. |
| Animations: `translation`, `rotation`, `scale`; `LINEAR`, `STEP`, `CUBICSPLINE` | One clip per animation, one track per joint on the union of its channels' key times. `STEP` adds a hold key before each step; `CUBICSPLINE` is evaluated as a Hermite spline; rotations are normalised. Tracks longer than `maxKeyframesPerTrack` are resampled uniformly. |
| `EXT_mesh_gpu_instancing` (required or optional) | Each instance of a triangle primitive becomes a payload mesh. Its local translation, quaternion rotation and scale are applied before the node’s world transform. Children are not duplicated; animated nodes retain rigid binding. |
| Morph targets: `POSITION`, `NORMAL`, default weights of the mesh or node | A mesh that no animation moves is baked at its default weights. A mesh with a `weights` channel is baked the same way and keeps its targets, moved into the space of the baked mesh. `TANGENT` deltas aren't read. |
| Animations: `weights`; `LINEAR`, `STEP`, `CUBICSPLINE` | One morph clip per animation, under the name of its joint clip, with one track per mesh. The targets and tracks of a file take at most half of `maxPayloadBytes`; a file past that is rejected. |

Not supported: cameras, lights. An unknown extension is ignored, also when the file requires it. A `.gltf` that refers to external `.bin` or image files loads only when the caller passes `GLTFImportOptions.resolveURI`; ship `.glb`, or embed buffers as `data:` URIs.

`KHR_draco_mesh_compression` is read by a Swift decoder for bitstream 2.2 triangle meshes: sequential and Edgebreaker connectivity (standard and valence), attribute seams, and quantized, integer, float and normal attributes. The indices and the listed attributes come from the compressed view, in the order of the reference decoder, so other attributes and morph targets still match. Accessor counts and types must agree with the compressed mesh. If the extension is optional and the file also has uncompressed data, that data is used. Point clouds, triangle strips and older bitstreams are rejected as unsupported.

KTX2 textures hold UASTC blocks, plain or with Zstandard, or ETC1S blocks with BasisLZ. DDS textures can hold unsigned BC1–BC5 or BC7 blocks. Both the DX10 header and the older DXT1, DXT3, DXT5, ATI1/BC4U and ATI2/BC5U codes are supported. Premultiplied DDS input, cube maps, volumes, arrays and HDR are unsupported.

For both containers the importer reads the smallest stored level that covers `maxTextureDimension`, or the largest level if none covers it. Textures are stored in memory as RGBA. If the texture also has a PNG or JPEG `source`, the importer uses that image.

Only the selected UV accessor is decoded for base colour, using the same read budget and sparse, strided and normalised decoding as other attributes. An explicit selection or transform requires a matching `VEC2` per position. Without either, the importer keeps `TEXCOORD_0` when present. Transforms belong to materials, not images; two materials can share an atlas and use different regions. The metallic/roughness average still uses the entire image.

Instance attributes must have the same count. `TRANSLATION` and `SCALE` use float `VEC3`; `ROTATION` uses float or normalised signed byte/short `VEC4`. Missing components default to identity. Custom `_` attributes supply a count but their values are ignored. Nodes combining instancing with a skin are rejected as unsupported. This expands geometry at import, not an instruction to the renderer to issue a GPU instanced draw: **each copy counts against the mesh, vertex and triangle limits**. Use separate `Model` nodes for large crowds that should share a single asset.

### Defensive parsing

`GLTFImportOptions(limits:)` derives every bound from the trust's `ModelPreviewLimits`, and the payload is validated again after import:

- File size (`maxFileSize`), JSON size (at most 16 MiB) and JSON nesting (48, checked by a byte scan before parsing); GLB magic, version 2, total length equal to the file, chunk lengths inside the file, the JSON chunk first.
- Counts of nodes, accessors, buffer views, buffers (64), images, animations, channels and morph targets; node depth (256); total buffer bytes with the decompressed ones (twice the file size), checked before a view is decompressed; a read budget on accessor components so an accessor without a buffer view cannot expand into gigabytes. The Draco meshes of a file unpack to at most as many numbers as the payload limit holds (`maxPayloadBytes / 4`).
- Every index is range-checked; each node has at most one parent and the hierarchy may not cycle; accessor ranges must fit their views with overflow-checked arithmetic; `byteStride` is 4…252 and a multiple of 4; sparse indices strictly increase; vertex and joint indices are in range; key times are non-negative and non-decreasing; every float is finite.
- External URIs go only through the caller's resolver, first as written and then without percent-encoding, only as plain relative paths (no scheme, absolute path or `.`/`..` segment, also after percent-decoding). The importer checks the PNG, JPEG, WebP, KTX2 or DDS signature. Each side is limited to 16384 px. The level to be decoded must fit the source pixel budget (64 Mpx by default) before downscaling. An image that cannot be decoded (animated WebP, CMYK JPEG) is dropped and the material keeps its colour.
- Names are sanitised (`/`, `\` and control characters replaced, length capped, duplicate clip names suffixed).
- Errors are `GLTFError.notGLTF`, `.malformed`, `.limitExceeded` and `.unsupported`.

## Runtime

### Cut-outs and blending

- The fully opaque parts of a `BLEND` material are drawn with the solid surfaces, so they hide what is behind them and cast shadows. Many exporters mark opaque models as `BLEND`.
- The other parts come after the solid ones, back to front: the meshes by the distance of the camera to their middle, then the triangles of each mesh. They test the depth, don't write it and cast no shadow. A double-sided mesh draws its back faces before its front faces. Meshes that reach into each other, and triangles of one mesh that cross or are very large, like a floor under a glass, can mix in the wrong order. Particles are drawn over them.
- LoomDesktop sorts the triangles inside a mesh too, and blends the nearest surfaces up to 16 times the area of the picture. What is farther away is drawn solid. The Metal renderer sorts only the meshes.
- In `.ascii` and `linear` scenes models are drawn without all of this: solid, without glow and with repeating textures.

### Shared assets and GPU skinning

- **Asset sharing.** Decoded `Model3DAsset`s (vertex and index buffers, skeleton topology, sampled animation bounds, and lazily created Metal buffers and textures) are cached by (source scope, name, trust) in `ModelLibrary`, up to 64 assets and 128 MiB. Fifty `Model("hero.usdz")` nodes share one asset and one set of GPU buffers.
- **Per-node state.** Each `Model` node owns an `AnimationPlayer3D` with reusable pose buffers (local and blended TRS, global pose, skin matrices); evaluating a pose makes no heap allocations.
- **Vertex format.** `ModelVertex3D` is 64 bytes (position, normal, UV, 4 weights, 4 joint indices). Instances stay 80 bytes; two spare fields carry the bone offset and count.
- **Skinning.** Triple-buffered bone buffers hold `float4x4` skin matrices for visible skinned instances only. The model vertex and shadow shaders do 4-bone linear blend skinning of position and normal; the fragment shader samples the RGBA8 albedo (a 1×1 white texture when there is none), handles double-sided normals, PBR or Lambert lighting, shadows and fog.
- **Morph targets.** Weights are blended on the processor and added to the vertices before skinning, so shadows, picking boxes and every renderer see the same shape. Only the vertices a target moves are stored and recalculated. The result is kept per `Model` node until its weights change; a moving mesh is uploaded once per changed frame.
- **Instancing and culling.** Visible models that share a (submesh, texture, double-sided) batch are one instanced draw per pass; a model whose morph weights differ from the rest shape is drawn on its own. Off-screen models are frustum-culled with precomputed animated clip bounds, which include the whole range of the morph weights, before pose evaluation and bone upload.
- Scenes without models never create the model pipelines or buffers, and documents without 3D never create a scene plugin.

### Playback

- **Sampling.** Binary search over the key times, linear interpolation for translation and scale, shortest-path slerp for rotation.
- **Morph weights.** They play, blend, loop and seek with the clip of the same name, also in a model without a skeleton. A clip that has no track for a mesh returns it to the rest weights. In a `.mix` layer with `joint:`, a mesh follows the layer when the joint it is bound to most belongs to that joint's subtree.
- **Cross-fades.** `.play("run", loop: true, blend: 0.2)` snapshots the current pose (even mid-blend) and blends to the new clip over `blend` seconds.
- **Controls.** Looping or clamped playback, positive, negative or zero `.speed(...)`, `.time(...)` seeking and `.stop()`; the same from actions with `g3d.play`, `g3d.stop`, `g3d.setSpeed` and `g3d.setTime`.
- **Layers.** `.mix(clip, weight:, joint:, sync:, loop:)` blends up to four clips over the playing clip, after its cross-fade. A layer without `joint:` follows the base clip's phase (a locomotion blend); with `joint:` it moves only that joint's subtree on its own clock (an upper-body wave). Joints the layer clip doesn't animate keep the base pose. Changing only a weight updates the layer in place; masks are rebuilt only when the clip, joint, sync or loop changes. Unsynced layers keep a model animating while their weight is above zero.
- **Events.** Events stored in the clip and `.events(["walk": [[0.25, "step"]]])` markers fire across forward and reverse playback and loop wrap-around, as `on animationEvent(name)` (or `(name, id)`, `(name, id, clip)`).
- **Attachments.** `.attach("rightHand")` on a child `Mesh`, `Group`, `Light`, `Model` or `Panel3D`, or `.attach(to: "hero", joint: "rightHand")` on a sibling, follows the joint's world transform every frame.
- **Queries.** `g3d.jointPosition(id, joint)` (world `[x, y, z]` or `nil`), `g3d.clips(id)` and `g3d.joints(id)`.

All `Model` modifiers compile into the node's `node3d` record, so models need no extra property keys.

## Models in plugin packages

Plugins ship model files (`.glb`, `.gltf`, `.usdz`, `.obj`) under `assets/`, and the host's plugin platform imports them through its sandboxed importer at install time and serves the payloads through `LoomView.models`. The engine side is fixed: imported payloads use the `.plugin` limits above, are validated again in the app, and are cached under the package's scope. Packaging rules belong to the host. The reference host requires a model permission with a publisher reason, a verified SHA-256 for every model file, at most 4 MiB per file, 6 MiB of model files and 16 models per package with at most 32 clips each (32 models with up to 64 clips each for a plugin that declares engine 1.8.0), and 32 MiB of imported payloads per package, and rejects executable or bytecode content by extension and by magic bytes. Foreground plugin views may use `Scene3D` with shaders, physics and particles disabled.

## Demos, fuzzing and tests

- Demo gallery ([tools/demo.md](tools/demo.md)): **Animated 3D models** (`g3d-models`: a solo, 12 or 50 character crowd, clip buttons, speed and cross-fade sliders, attachments) and **glTF characters** (`g3d-gltf`: `robot.glb` with a 17-joint skin, a textured face, a rigid animated antenna, a baked morph target and LINEAR, CUBICSPLINE and STEP clips; a run mix slider, a wave layer on the chest, a lantern on `leftHand`, an instanced crowd and an inspector using `g3d.clips`, `g3d.joints` and `g3d.jointPosition`).
- `loomc fuzz --targets modelPayload` mutates valid v1, v2 and v3 payloads and random blobs (bit and byte flips, extreme integer and NaN/Inf patches, header fuzzing, truncation, trailing bytes, splices) under all three limit sets, re-encodes valid outputs, builds a `Model3DAsset` and evaluates an `AnimationPlayer3D` with CPU skinning.
- `loomc fuzz --targets gltf` mutates the demo robot and a textured two-node quad (`.glb` and embedded `.gltf`) with byte-level edits and structural JSON edits re-packed into valid GLB containers, imports them under `.untrusted` and `.plugin` limits, and requires every accepted model to re-encode, decode, build an asset and evaluate clips with a `.mix` layer.
- `swift test --filter 'GLTFImportTests|GLTFInstancingTests|GLTFTextureTransformTests|GLTFMorphAnimationTests'` (importer), `swift test --filter 'Morph3DTests|MorphMetalTests'` (morph targets in both renderers), `swift test --filter 'Model3DTests|AnimationLayers3DTests'` (assets, playback, layers, attachments).

## Rules and pitfalls

- `Model(name)` resolves only through the view's `models` source or, in app-trusted documents, the registered models and `Loom3D.modelLoader`. Below app trust without a source, the model draws nothing.
- A model past its trust limits (file size, vertices, joints, clips…) is rejected as a whole; oversized textures are downscaled and textures past the count or byte limit are dropped while the material keeps its colour.
- Clip and joint names are case-sensitive and come from the file; list them with `g3d.clips(id)` and `g3d.joints(id)` before hard-coding `.play`, `.mix` or `.attach` arguments.
- Ship glTF as `.glb` (or with `data:` URIs): external buffer and image files are not resolved unless the importer's caller provides `resolveURI`.
- Morph weights move only through the clips of the file; a mesh that no clip moves is baked at its default weights. Cameras and lights in the file are ignored.
- At most 4 `.mix` layers per model; an unsynced layer with a weight above zero keeps the scene drawing every frame.
- Visible models count towards the scene's triangle budget ([Loom3D limits](loom3d.md#limits)); a model that doesn't fit the remaining budget, or the per-frame caps on model instances and bone matrices, is skipped for that frame.
