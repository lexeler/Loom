use super::{math::*, scene::sanitize, *};
use std::collections::BTreeSet;
pub(super) struct Joint {
    pub node: usize,
    pub parent: Option<usize>,
    pub name: String,
    pub inverse: Matrix,
}
pub(super) struct Skeleton {
    pub joints: Vec<Joint>,
    pub by_node: Vec<Vec<usize>>,
    pub rigid: Vec<Option<usize>>,
    pub maps: Vec<Vec<u16>>,
}
fn pairs(p: V4, q: V4) -> [f32; 6] {
    [
        p[0] * q[1] - q[0] * p[1],
        p[0] * q[2] - q[0] * p[2],
        p[0] * q[3] - q[0] * p[3],
        p[1] * q[2] - q[1] * p[2],
        p[1] * q[3] - q[1] * p[3],
        p[2] * q[3] - q[2] * p[3],
    ]
}
fn inverse(m: &Matrix) -> Option<Matrix> {
    let [a, b, c, d] = *m;
    let [va, vb, vc] = [a, b, c].map(xyz);
    let det = dot(va, cross(vb, vc));
    let [x, y, z] = [va, vb, vc].map(|v| dot(v, v).sqrt());
    if !(det.abs() > 1e-7 * (x * y * z)) {
        return None;
    }
    let (l, u) = (pairs(a, b), pairs(c, d));
    let first = l[0] * u[5] - l[1] * u[4] + l[2] * u[3];
    let scale = 1.0 / (first + l[3] * u[2] - l[4] * u[1] + l[5] * u[0]);
    let inv = [
        [
            b[1] * u[5] - b[2] * u[4] + b[3] * u[3],
            a[2] * u[4] - a[1] * u[5] - a[3] * u[3],
            d[1] * l[5] - d[2] * l[4] + d[3] * l[3],
            c[2] * l[4] - c[1] * l[5] - c[3] * l[3],
        ],
        [
            b[2] * u[2] - b[0] * u[5] - b[3] * u[1],
            a[0] * u[5] - a[2] * u[2] + a[3] * u[1],
            d[2] * l[2] - d[0] * l[5] - d[3] * l[1],
            c[0] * l[5] - c[2] * l[2] + c[3] * l[1],
        ],
        [
            b[0] * u[4] - b[1] * u[2] + b[3] * u[0],
            a[1] * u[2] - a[0] * u[4] - a[3] * u[0],
            d[0] * l[4] - d[1] * l[2] + d[3] * l[0],
            c[1] * l[2] - c[0] * l[4] - c[3] * l[0],
        ],
        [
            b[1] * u[1] - b[0] * u[3] - b[2] * u[0],
            a[0] * u[3] - a[1] * u[1] + a[2] * u[0],
            d[1] * l[1] - d[0] * l[3] - d[2] * l[0],
            c[0] * l[3] - c[1] * l[1] + c[2] * l[0],
        ],
    ]
    .map(|column| column.map(|v| v * scale));
    finite(&inv).then_some(inv)
}
fn translation(m: &Matrix, sign: f32) -> Matrix {
    let mut result = IDENTITY;
    for i in 0..3 {
        result[3][i] = m[3][i] * sign
    }
    result
}
fn close(a: &Matrix, b: &Matrix) -> bool {
    let mut difference = 0f32;
    let mut magnitude = 0f32;
    for (x, y) in a.iter().flatten().zip(b.iter().flatten()) {
        difference = difference.max((x - y).abs());
        magnitude = magnitude.max(x.abs())
    }
    difference <= 1e-4 * (1. + magnitude)
}
impl Skeleton {
    pub fn new(
        scene: &Scene,
        meshes: &[&Object<'_>],
        animated: &[bool],
        limits: Limits,
    ) -> Result<Self> {
        let n = scene.nodes.len();
        let mut used = BTreeSet::new();
        let mut below = vec![false; n];
        let mut needed = vec![false; n];
        for &i in scene.order.iter().rev() {
            let node = &scene.nodes[i];
            if node.active && node.mesh.is_some() {
                used.extend(node.skin);
                below[i] = true
            }
            if below[i] {
                if let Some(p) = node.parent {
                    below[p] = true
                }
                if animated[i] {
                    needed[i] = true
                }
            }
        }
        for &s in &used {
            for &j in &scene.skins[s].joints {
                needed[j] = true
            }
        }
        for &i in scene.order.iter().rev() {
            if needed[i]
                && let Some(p) = scene.nodes[i].parent
            {
                needed[p] = true
            }
        }
        let mut joints = Vec::new();
        let mut rigid = vec![None; n];
        let mut by_node = vec![Vec::new(); n];
        let limit = || LimitExceeded(format!("more than {} joints", limits.joints));
        for &i in &scene.order {
            let node = &scene.nodes[i];
            let parent = node.parent.and_then(|p| rigid[p]);
            rigid[i] = parent;
            if !needed[i] {
                continue;
            }
            if joints.len() >= limits.joints {
                return Err(limit());
            }
            rigid[i] = Some(joints.len());
            by_node[i].push(joints.len());
            joints.push(Joint {
                node: i,
                parent,
                name: node.name.clone(),
                inverse: inverse(&node.global).unwrap_or_else(|| translation(&node.global, -1.)),
            })
        }
        let mut claimed = vec![false; joints.len()];
        for &i in &scene.order {
            let node = &scene.nodes[i];
            if !node.active {
                continue;
            }
            let Some(mi) = node.mesh else { continue };
            let primitives = meshes[mi].list("primitives", limits.meshes)?;
            let skinned = node.skin.is_some()
                && primitives.iter().all(|p| {
                    p.object("attributes")
                        .is_some_and(|a| a.contains_key("JOINTS_0") && a.contains_key("WEIGHTS_0"))
                });
            if !skinned && let Some(j) = rigid[i] {
                claimed[j] = true
            }
        }
        let mut maps = vec![Vec::new(); scene.skins.len()];
        for s in used {
            let skin = &scene.skins[s];
            let mut map = Vec::with_capacity(skin.joints.len());
            for (&node, &matrix) in skin.joints.iter().zip(&skin.inverse_bind) {
                if !finite(&matrix) {
                    return Err(Malformed(format!(
                        "skin {s} inverse bind matrix is not finite"
                    )));
                }
                let base = rigid[node].ok_or_else(limit)?;
                if !claimed[base] {
                    claimed[base] = true;
                    joints[base].inverse = matrix
                }
                let index = if let Some(&j) = by_node[node]
                    .iter()
                    .find(|&&j| close(&joints[j].inverse, &matrix))
                {
                    j
                } else {
                    if joints.len() >= limits.joints {
                        return Err(limit());
                    }
                    let name = sanitize(
                        Some(&joints[base].name),
                        &format!("joint{}", joints.len()),
                        (limits.name_bytes / 2).max(1),
                    ) + &format!("~{s}");
                    let id = joints.len();
                    by_node[node].push(id);
                    joints.push(Joint {
                        node,
                        parent: joints[base].parent,
                        name,
                        inverse: matrix,
                    });
                    id
                };
                map.push(u16::try_from(index).map_err(|_| limit())?)
            }
            maps[s] = map;
        }
        Ok(Self {
            joints,
            by_node,
            rigid,
            maps,
        })
    }
    pub fn bind(&self, i: usize, scene: &Scene) -> Matrix {
        let global = scene.nodes[i].global;
        let Some(j) = self.rigid[i] else {
            return global;
        };
        let root = self.joints[j].node;
        let m = &scene.nodes[root].global;
        if inverse(m).is_some() {
            return global;
        }
        let mut transform = IDENTITY;
        let mut current = i;
        while current != root {
            let node = &scene.nodes[current];
            transform = product(
                &tqs(node.translation, node.rotation, node.scale),
                &transform,
            );
            let Some(p) = node.parent else { break };
            current = p;
        }
        product(&translation(m, 1.), &transform)
    }
    pub fn weights(
        &self,
        i: usize,
        scene: &Scene,
        attrs: &Object<'_>,
        vc: usize,
        store: &mut Store<'_>,
        what: &str,
    ) -> Result<Weights> {
        let count = store.accessors().len();
        let pair = |j: &str, w: &str| -> Result<Option<(usize, usize)>> {
            let Some(ji) = attrs.optional(j, count, what)? else {
                return Ok(None);
            };
            Ok(attrs.optional(w, count, what)?.map(|wi| (ji, wi)))
        };
        let mut result = Weights::default();
        if let Some(map) = scene.nodes[i]
            .skin
            .map(|k| &self.maps[k])
            .filter(|m| !m.is_empty())
            && let Some(first) = pair("JOINTS_0", "WEIGHTS_0")?
        {
            result.skinned = true;
            let mut sets = Vec::with_capacity(2);
            for (ji, wi) in std::iter::once(first).chain(pair("JOINTS_1", "WEIGHTS_1")?) {
                if store.accessors()[ji].count() != vc || store.accessors()[wi].count() != vc {
                    return Err(Malformed(format!(
                        "{what} skin attribute count differs from POSITION"
                    )));
                }
                sets.push((
                    store.uints(ji, &["VEC4"], &format!("{what} JOINTS"))?,
                    store.floats(wi, &["VEC4"], &format!("{what} WEIGHTS"))?,
                ));
            }
            result.joints.resize(vc * 4, 0);
            result.values.resize(vc * 4, 0.);
            for base in (0..vc * 4).step_by(4) {
                let mut candidates = [(0u16, 0f32); 8];
                let mut n = 0;
                for (js, ws) in &sets {
                    for k in base..base + 4 {
                        if ws[k] <= 0. {
                            continue;
                        }
                        let j = *map.get(js[k] as usize).ok_or_else(|| {
                            Malformed(format!("{what} joint index is out of range"))
                        })?;
                        candidates[n] = (j, ws[k]);
                        n += 1;
                    }
                }
                let mut sum = 0.;
                for offset in 0..n.min(4) {
                    let mut best = offset;
                    for k in offset + 1..n {
                        if candidates[k].1 > candidates[best].1 {
                            best = k
                        }
                    }
                    candidates.swap(best, offset);
                    sum += candidates[offset].1
                }
                if sum <= 1e-6 {
                    result.joints[base] = map[0];
                    result.values[base] = 1.
                } else {
                    for (k, &(j, w)) in candidates[..n.min(4)].iter().enumerate() {
                        result.joints[base + k] = j;
                        result.values[base + k] = w / sum
                    }
                }
            }
        } else if let Some(id) = self.rigid[i] {
            let joint = u16::try_from(id).map_err(|_| LimitExceeded("too many joints".into()))?;
            result.joints.resize(vc * 4, 0);
            result.values.resize(vc * 4, 0.);
            for k in (0..vc * 4).step_by(4) {
                result.joints[k] = joint;
                result.values[k] = 1.
            }
        }
        Ok(result)
    }
}
#[derive(Default, Clone)]
pub(super) struct Weights {
    pub joints: Vec<u16>,
    pub values: Vec<f32>,
    pub skinned: bool,
}
#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_flat_node_without_translation_binds_to_identity() {
        let flat = matrix(&[
            1., 0., 0., 0., 0., 1., 0., 0., 0., 0., 0., 0., 0., 0., 0., 1.,
        ]);
        assert!(inverse(&flat).is_none());
        assert_eq!(translation(&flat, -1.), IDENTITY);
    }
}
