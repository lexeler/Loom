import LoomSIMD

extension Scene3DModel {
    func picturesMove(from start: Double, to end: Double) -> Bool { nodes.contains { $0.shown && $0.gloss?.moves(from: start, to: end) == true } }
}

extension RasterFrame3D {
    mutating func addLinear(_ scene: Scene3DModel, _ view: SceneView3D, _ sprites: [String: SceneSprite3D]) {
        gloss = RasterGlossScene3D(SceneLights3D(scene.authoredNodes), eye: view.eye, sprites: sprites, time: scene.time)
        let planes = M3D.frustumPlanes(view.viewProj)
        for n in scene.nodes where n.hasBounds && n.visible && n.shown && n.lo.x <= n.hi.x && M3D.boxVisible(planes, n.lo, n.hi, margin: 0) {
            if n.kind == .model {
                addLinearModel(n, view)
            } else if n.kind == .mesh || n.kind == .voxels, let mesh = n.deformedMesh ?? n.mesh, mesh.geometry == .ordinary, let data = mesh.data {
                addLinear(data, n, view)
            }
        }
    }

    private mutating func open(_ look: Gloss3D, own: RasterTexture3D? = nil, relief: RasterTexture3D? = nil, reliefScale: Float = 1, finish: RasterTexture3D? = nil, triangles: Int, _ view: SceneView3D) -> RasterSurface3D? {
        func sampler(_ map: GlossMap3D, decodes: Bool) -> RasterSampler3D? {
            guard let spec = map.picture, let sprite = spec.asset.flatMap({ gloss?.sprites[$0] }) else { return nil }
            return RasterSampler3D(sprite, spec, decodes: decodes)
        }
        let texture = look.texture.isEmpty ? own.map(RasterSampler3D.init) : sampler(look.texture, decodes: true)
        let glow = sampler(look.emissive, decodes: false)
        guard look.texture.isEmpty || texture != nil, look.emissive.isEmpty || glow != nil, triangles <= view.triangles - drawnTriangles else { return nil }
        drawnTriangles += triangles
        var surface = RasterGloss3D(look, texture: texture, glow: glow, time: gloss?.time ?? 0)
        if look.lit { (surface.relief, surface.reliefScale, surface.finish) = (relief, reliefScale, finish) }
        gloss?.surfaces.append(surface)
        return RasterSurface3D(material: surface.isPlain ? RasterSurface3D.unlit : 2, roughness: 0, metalness: 0)
    }

    private mutating func addLinear(_ data: MeshData, _ n: Node3D, _ view: SceneView3D) {
        guard let surface = open(n.gloss ?? .plain(n), triangles: data.triangles, view) else { return }
        let base = vertices.count, tint = SceneLight3D.linear(n.color), place = RasterPlace3D(n.instance, view, half: half)
        for v in data.vertices {
            let color = SceneLight3D.color(SIMD4(truncatingIfNeeded: SIMD4(v.color, v.color >> 8, v.color >> 16, v.color >> 24)))
            vertices.append(place.vertex(v.position, MeshEntry.unpackedNormal(v.normal), color * tint, SIMD2(v.x + 0.5, 0.5 - v.z)))
        }
        add(data.indices[...], base: base, surface)
    }

    private mutating func addLinearModel(_ n: Node3D, _ view: SceneView3D) {
        guard let asset = n.modelAsset, n.partName.isEmpty || n.modelPart != nil else { return }
        let pieces = n.modelPart?.pieces ?? asset.submeshes.indices.map { Model3DPart.Piece(submesh: $0, indexStart: 0, indexCount: -1) }
        let place = RasterPlace3D(n.instance, view, half: half)
        for piece in pieces where asset.submeshes.indices.contains(piece.submesh) {
            let submesh = asset.submeshes[piece.submesh], end = piece.indexCount < 0 ? submesh.indices.count : piece.indexStart + piece.indexCount
            guard !n.hiddenSubmeshes.contains(ObjectIdentifier(submesh)), piece.indexStart >= 0, piece.indexStart < end, end <= submesh.indices.count else { continue }
            let material = asset.material(at: submesh.materialIndex)
            let own = asset.texture(at: material.textureIndex).flatMap(RasterTexture3D.of)
            let relief = material.normalScale == 0 ? nil : asset.texture(at: material.normalIndex).flatMap(RasterTexture3D.of)
            let finish = n.gloss != nil || n.hasMaterialOverride ? nil : asset.texture(at: material.finishIndex).flatMap(RasterTexture3D.of)
            guard var surface = open(.surface(n, material), own: own, relief: relief, reliefScale: material.normalScale, finish: finish,
                                     triangles: (end - piece.indexStart) / 3, view) else { continue }
            (surface.culls, surface.flipsBack) = (!material.isDoubleSided, material.isDoubleSided)
            let base = vertices.count, tint = SceneLight3D.linear(SceneColor3D.multiplied(material.packedColor, n.color))
            for v in n.animPlayer?.morphed(submesh: piece.submesh)?.vertices ?? submesh.vertices { vertices.append(place.vertex(F3(v.px, v.py, v.pz), F3(v.nx, v.ny, v.nz), tint, SIMD2(v.u, v.v))) }
            add(submesh.indices[piece.indexStart..<end], base: base, surface)
        }
    }
}

private struct RasterPlace3D {
    let instance: M4
    let whole: M4
    let turn: (F3, F3, F3)
    let half: SIMD2<Float>

    init(_ instance: M4, _ view: SceneView3D, half: SIMD2<Float>) {
        (self.instance, self.half) = (instance, half)
        (whole, turn) = (view.viewProj * instance, RasterFrame3D.normals(instance))
    }

    func vertex(_ place: F3, _ normal: F3, _ color: F4, _ uv: SIMD2<Float>) -> RasterVertex3D {
        let clip = whole * F4(place, 1), world = instance * F4(place, 1)
        return RasterVertex3D(clip: clip, world: F3(world.x, world.y, world.z), normal: turn.0 * normal.x + turn.1 * normal.y + turn.2 * normal.z, color: color, uv: uv, half: half)
    }
}
