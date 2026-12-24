import LoomSIMD

extension P3World {
    package func addHeightfield(_ body: Int32, samples: P3HeightSamples, cell: V3, definition: P3ShapeDef, initialRanges: [SIMD2<Float>]? = nil) -> [Int32] {
        guard isValid(body), sims[body].type == .static, samples.columns >= 2, samples.rows >= 2,
              p3Valid(cell), abs(cell.x) >= 1e-6, abs(cell.y) >= 1e-6, abs(cell.z) >= 1e-6,
              validShapeDefinition(definition) else { return [] }
        let rotation = definition.rotation
        let local = P3Transform(p: definition.position, q: simd_length(rotation.vector) > 1e-6 ? simd_normalize(rotation) : p3Identity)
        var ids: [Int32] = []
        let side = P3HeightSamples.patchSide
        let count = ((samples.columns - 2) / side + 1) * ((samples.rows - 2) / side + 1)
        guard canInsertShapes(count) else { return [] }
        ids.reserveCapacity(count)
        let ranges = initialRanges.flatMap { values in
            values.count == count && values.allSatisfy { p3Valid($0.x) && p3Valid($0.y) && $0.x <= $0.y } ? values : nil
        }
        for j in stride(from: 0, to: samples.rows - 1, by: side) {
            for i in stride(from: 0, to: samples.columns - 1, by: side) {
                var patch = P3HeightfieldPatch(samples: samples, x: i..<min(i + side, samples.columns - 1),
                                               z: j..<min(j + side, samples.rows - 1), cell: cell)
                patch.refit(ranges?[ids.count])
                let index: Int32
                if let slot = freeHeightfields.popLast() {
                    index = slot
                    heightfields[Int(index)] = patch
                } else {
                    index = Int32(heightfields.count)
                    heightfields.append(patch)
                }
                ids.append(insertShape(body, kind: .heightfield, poly: index, radius: 0, halfHeight: 0, local: local, definition))
            }
        }
        return ids
    }

    package func refitHeightfield(_ id: Int32) {
        guard isLiveShape(id), shapes[id].kind == .heightfield else { return }
        let shape = shapes[id]
        let index = Int(shape.poly)
        guard index >= 0, index < heightfields.count, heightfields[index] != nil else { return }
        heightfields[index]?.refit()
        let box = refreshBounds(id, sims[shape.body].transform)
        if box != shape.fat {
            staticTree.move(shape.proxy, box)
            shapes[id].fat = box
        }
        wakeHeightfieldOverlaps(in: box.union(shape.fat))
    }

    func wakeHeightfieldOverlaps(in box: P3AABB) {
        dynamicTree.visit(box.inflated(p3SpeculativeDistance)) { id in
            wake(shapes[id].body)
            markMoved(id)
        }
    }

    func visitProxies(_ id: Int32, bounds: @autoclosure () -> P3AABB, translation: V3 = .zero, _ visit: (P3Proxy) -> Void) {
        guard shapes[id].kind == .heightfield else { visit(shapeProxy(id)); return }
        guard let patch = heightfieldPatch(shapes[id].poly) else { return }
        patch.visit(bounds(), translation: translation) { a, b, c, _ in
            visit(P3Proxy(triangle: a, b, c))
        }
    }

    func heightfieldManifold(_ shape: P3ShapeData, _ hull: P3PolyData?, _ patch: P3HeightfieldPatch, _ xf: P3Transform, _ inverse: P3Transform, _ rows: P3GeometryRows, _ scratch: inout P3Scratch) -> P3LocalManifold {
        let diagonal = V3(1 / patch.cell.x, 0, 1 / patch.cell.z)
        var lo: V3, hi: V3, near: Float, far: Float
        if let hull {
            scratch.load(hull, rows)
            (lo, hi, near, far) = scratch.lanesA.bounds(inverse, along: diagonal)
        } else {
            let half = shape.kind == .capsule ? rotate(inverse.q, V3(0, shape.halfHeight, 0)) : .zero
            let a = inverse.p + half, b = inverse.p - half
            lo = vmin3(a, b)
            hi = vmax3(a, b)
            near = min(dot3(a, diagonal), dot3(b, diagonal))
            far = max(dot3(a, diagonal), dot3(b, diagonal))
        }
        let margin = (shape.radius + p3SpeculativeDistance) * len3(diagonal) + 1e-4 * (1 + max(abs(near), abs(far)))
        near -= margin
        far += margin
        let box = P3AABB(lower: lo, upper: hi).inflated(shape.radius).inflated(p3SpeculativeDistance)
        let faceStart = triangleFaceStart, eStart = triangleEdgeStart
        var terrain = P3TerrainManifold()
        patch.visit(box) { a, b, c, key in
            let boundary = dot3(b, diagonal)
            if key & 1 == 0 ? near > boundary : far < boundary { return }
            if shape.kind == .sphere {
                let center = inverse.p
                let nearest = simd_clamp(center, vmin3(a, vmin3(b, c)), vmax3(a, vmax3(b, c)))
                let reach = shape.radius + min(terrain.deepest, p3SpeculativeDistance)
                if lenSq3(nearest - center) > reach * reach { return }
            }
            let n = norm3(cross3(b - a, c - a))
            let front = SIMD4(n, dot3(n, a))
            let m: P3LocalManifold
            if shape.kind == .sphere {
                m = P3Collide.spherePoly(shape.radius, P3Proxy(triangle: a, b, c), xf, 2) { $0 == 0 ? front : -front }
            } else {
                scratch.transformTriangle(a, b, c, front, xf)
                let tri = P3PolyData(vStart: 0, vCount: 3, planeStart: 0, fCount: 2, faceStart: faceStart, eStart: eStart,
                                     eCount: 3, flat: true, centerAndRadius: SIMD4((a + b + c) / 3, 0))
                switch shape.kind {
                case .capsule:
                    let h = V3(0, shape.halfHeight, 0)
                    m = P3Collide.segmentPoly(h, -h, shape.radius, rows.view(tri), xf, &scratch, terrain: true)
                case .poly:
                    var cache = P3SatCache()
                    guard let hull else { return }
                    m = P3Collide.polys(hull, tri, rows, xf, &scratch, &cache, terrain: true)
                default: return
                }
            }
            terrain.add(m, key, round: shape.kind == .sphere, &scratch.terrainPoints)
        }
        if terrain.count > 0 { P3Collide.reduce(scratch.terrainPoints, terrain.count, terrain.best.normal, &terrain.best) }
        return terrain.best
    }
}

struct P3TerrainManifold {
    var best = P3LocalManifold()
    var deepest = Float.infinity
    var count = 0

    mutating func add(_ m: P3LocalManifold, _ key: UInt32, round: Bool, _ points: inout ContiguousArray<P3ClipVertex>) {
        for i in 0..<m.count {
            let p = m.point(i)
            let id = (key << 21) | ((p.id ^ (p.id >> 11)) & 0x1F_FFFF)
            let aligned = dot3(best.normal, m.normal) > 0.95
            if p.separation < deepest {
                deepest = p.separation
                best.normal = m.normal
                if !aligned { count = 0 }
                if round {
                    best.count = 0
                    best.add(p.p, p.separation, id)
                }
            } else if !aligned { continue }
            if !round {
                if count >= 32 { reduce(&points) }
                guard count < 32 else { continue }
                points[count] = P3ClipVertex(p: p.p, key: id, sep: p.separation)
                count += 1
            }
        }
    }

    private mutating func reduce(_ points: inout ContiguousArray<P3ClipVertex>) {
        var m = P3LocalManifold()
        P3Collide.reduce(points, count, best.normal, &m)
        count = m.count
        for i in 0..<count {
            let p = m.point(i)
            points[i] = P3ClipVertex(p: p.p, key: p.id, sep: p.separation)
        }
    }
}

extension P3Scratch {
    @inline(__always) mutating func transformTriangle(_ a: V3, _ b: V3, _ c: V3, _ front: SIMD4<Float>, _ xf: P3Transform) {
        verts[0] = xf.apply(a)
        verts[1] = xf.apply(b)
        verts[2] = xf.apply(c)
        planes[0] = P3Collide.transformPlane(front, xf)
        planes[1] = P3Collide.transformPlane(-front, xf)
        triangle = P3TriangleLanes(verts[0], verts[1], verts[2])
    }
}

extension P3Collide {
    static func triangleContainsContact(_ near: V3, _ opposite: V3, _ a: V3, _ b: V3, _ c: V3, _ plane: SIMD4<Float>, _ separation: Float) -> Bool {
        let n = V3(plane.x, plane.y, plane.z)
        var far = opposite
        let low = dot3(n, near), high = dot3(n, far)
        let depth = max(0, -separation)
        let clearance = depth + 0.0001 + max(abs(dot3(n, a) - plane.w), max(abs(dot3(n, b) - plane.w), abs(dot3(n, c) - plane.w)))
        if low < plane.w, high > low {
            far = near + (far - near) * min(1, max(0, (plane.w + clearance - low) / (high - low)))
        } else {
            far = near
        }
        let face = cross3(b - a, c - a)
        func inside(_ p: V3, _ q: V3) -> Bool {
            let inward = cross3(face, q - p)
            return min(dot3(inward, near - p), dot3(inward, far - p)) > clearance * len3(inward)
        }
        return inside(a, b) && inside(b, c) && inside(c, a)
    }

    @inline(never) static func triangleEdges(_ p: V3, _ q: V3, _ r: V3, _ center: V3, _ geometry: P3PolyData, _ faceSep: Float, _ triangle: P3TriangleLanes, _ hull: P3HullSweep) -> (sep: Float, axis: V3, i: Int, j: Int) {
        let delta = center - geometry.centroid
        var best = -Float.infinity, normal = V3.zero, edge = -1, side = -1
        let threshold = min(p3SpeculativeDistance, max(faceSep, 1.05 * faceSep) + 0.1 * p3LinearSlop)
        let radius = geometry.interiorRadius - 1e-4 * (1 + len3(center) + len3(p) + len3(q) + len3(r) + geometry.interiorRadius)
        for step in 0..<hull.edgeCount {
            let along = hull.edges[step]
            let across = along.along.cross(triangle.sides), l = across.dot(across).squareRoot()
            let valid = l .>= triangle.lengths * along.slack + 1e-9
            let divisor = l.replacing(with: 1, where: .!valid)
            let axis = P3V3W(x: across.x / divisor, y: across.y / divisor, z: across.z / divisor)
            let p0 = axis.dot(triangle.p), p1 = axis.dot(triangle.q), p2 = axis.dot(triangle.r)
            let loB = laneMin(p0, laneMin(p1, p2)), hiB = laneMax(p0, laneMax(p1, p2))
            let origin = axis.dot(hull.center)
            let bound = laneMax(loB - origin, origin - hiB) - radius
            if !any(bound .> max(best, threshold)) { continue }
            var lo = axis.dot(hull.points[0]), hi = lo
            for k in 1..<hull.pointCount {
                let v = axis.dot(hull.points[k])
                lo = laneMin(lo, v)
                hi = laneMax(hi, v)
            }
            let positive = loB - hi, negative = lo - hiB
            let separation = laneMax(positive, negative).replacing(with: -.infinity, where: .!valid)
            if any(separation .> best) {
                for j in 0..<3 where separation[j] > best {
                    best = separation[j]
                    edge = along.index
                    side = j
                    normal = axis[j]
                    if negative[j] > positive[j] || (negative[j] == positive[j] && dot3(normal, delta) < 0) { normal = -normal }
                    if best > p3SpeculativeDistance { return (best, normal, edge, side) }
                }
            }
        }
        return (best, normal, edge, side)
    }
}
