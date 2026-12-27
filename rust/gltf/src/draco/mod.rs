use super::*;
use std::sync::Arc;
mod connectivity;
mod entropy;
mod prediction;
mod surface;
use connectivity::*;
use entropy::*;
use prediction::*;
use surface::*;

fn damaged() -> Error {
    Malformed("Draco data is damaged".into())
}
pub(super) fn mismatch() -> Error {
    Malformed("Draco data doesn't match its accessors".into())
}
fn too_large() -> Error {
    LimitExceeded("Draco attributes exceed the read budget".into())
}

struct Descriptor {
    id: usize,
    kind: usize,
    format: usize,
    n: usize,
    coder: usize,
}
enum Values {
    Int(Arc<[i32]>),
    Float(Vec<f32>),
}
struct Attribute {
    item: Descriptor,
    values: Values,
    entries: Arc<[u32]>,
}
pub(super) struct Mesh {
    indices: Vec<u32>,
    attributes: Vec<Attribute>,
    positions: Option<Positions>,
    remaining: usize,
}
type Mapping = (Arc<Surface>, Arc<[u32]>);
impl Mesh {
    pub fn decode(data: &[u8], faces: usize, points: usize, max: usize) -> Result<Self> {
        let mut r = Reader::new(data);
        if r.take(5)? != b"DRACO" {
            return Err(damaged());
        }
        let major = r.byte()?;
        let minor = r.byte()?;
        if (major, minor) != (2, 2) {
            return Err(Unsupported(format!(
                "Draco bitstream {major}.{minor} is not supported"
            )));
        }
        if r.byte()? != 1 {
            return Err(Unsupported("Draco point clouds are not supported".into()));
        }
        let method = r.byte()?;
        if r.number(2)? & 0x8000 != 0 {
            r.metadata()?
        }
        if faces == 0 || points == 0 {
            return Err(mismatch());
        }
        let mut m = Self {
            indices: Vec::new(),
            attributes: Vec::new(),
            positions: None,
            remaining: max,
        };
        match method {
            0 => {
                if r.count()? != faces || r.count()? != points {
                    return Err(mismatch());
                }
                let count = faces.checked_mul(3).ok_or_else(damaged)?;
                match r.byte()? {
                    0 => {
                        let mut last = 0i64;
                        for symbol in r.symbols(count, 1)? {
                            let delta = i64::from(symbol >> 1);
                            last += if symbol & 1 == 0 { delta } else { -delta };
                            if last < 0 || last as usize >= points {
                                return Err(damaged());
                            }
                            m.indices.push(last as u32)
                        }
                    }
                    1 => {
                        for _ in 0..count {
                            let i = match points {
                                0..=255 => r.number(1)?,
                                256..=65535 => r.number(2)?,
                                65536..=2097151 => r.count()? as u32,
                                _ => r.number(4)?,
                            };
                            if i as usize >= points {
                                return Err(damaged());
                            }
                            m.indices.push(i)
                        }
                    }
                    _ => return Err(damaged()),
                }
                let count = r.byte()?;
                let groups = descriptions(&mut r, count)?;
                if points > max && count > 0 {
                    return Err(too_large());
                }
                let entries: Arc<[u32]> = (0..points as u32).collect();
                for group in groups {
                    m.read(group, &mut r, None, entries.clone())?
                }
            }
            1 => {
                let conn = Connectivity::read(&mut r, faces, points, max)?;
                let count = r.byte()?;
                let mut layouts = Vec::with_capacity(count);
                for _ in 0..count {
                    layouts.push((r.byte()? as i8, r.byte()?, r.byte()?))
                }
                let groups = descriptions(&mut r, count)?;
                m.indices = conn.points?;
                let mut known: [Option<Mapping>; 2] = [None, None];
                for ((table, kind, order), group) in layouts.into_iter().zip(groups) {
                    if (table >= 0 && table as usize >= conn.tables.len()) || kind > 1 || order > 1
                    {
                        return Err(damaged());
                    }
                    let split = if table < 0 || kind == 0 {
                        None
                    } else {
                        conn.tables[table as usize].as_ref()
                    };
                    let (surface, entries) = if split.is_none()
                        && let Some(mapping) = &known[order]
                    {
                        mapping.clone()
                    } else {
                        let t = split.unwrap_or(&conn.corners);
                        let surface =
                            Arc::new(Surface::new(t.clone(), order == 1, split.is_some()));
                        let mut entries = vec![0; points];
                        for (i, &p) in m.indices.iter().enumerate() {
                            entries[p as usize] = surface.entry(i as u32) as u32
                        }
                        let mapping = (surface, Arc::<[u32]>::from(entries));
                        if split.is_none() {
                            known[order] = Some(mapping.clone())
                        }
                        mapping
                    };
                    m.read(group, &mut r, Some(surface), entries)?
                }
            }
            _ => return Err(damaged()),
        }
        Ok(m)
    }
    fn read(
        &mut self,
        group: Vec<Descriptor>,
        r: &mut Reader<'_>,
        surface: Option<Arc<Surface>>,
        entries: Arc<[u32]>,
    ) -> Result<()> {
        let first = self.attributes.len();
        let size = surface.as_ref().map_or(entries.len(), |s| s.corners.len());
        for item in group {
            if item.coder > 3 || item.coder == 3 && item.n != 3 {
                return Err(damaged());
            }
            let n = if item.coder == 3 { 2 } else { item.n };
            let count = size.checked_mul(n).ok_or_else(too_large)?;
            self.remaining = self.remaining.checked_sub(count).ok_or_else(too_large)?;
            let values = if item.coder == 0 {
                if item.format == 9 {
                    Values::Float((0..count).map(|_| r.float()).collect::<Result<_>>()?)
                } else {
                    let width = [1, 1, 2, 2, 4, 4][item.format - 1];
                    let mut v = Vec::with_capacity(count);
                    for _ in 0..count {
                        let bits = r.number(width)?;
                        v.push(match item.format {
                            1 => bits as i8 as i32,
                            3 => bits as i16 as i32,
                            _ => bits as i32,
                        })
                    }
                    Values::Int(v.into())
                }
            } else {
                let values: Arc<[i32]> =
                    integers(r, count, n, surface.as_deref(), self.positions.as_ref())?.into();
                if item.kind == 0
                    && n == 3
                    && self.positions.is_none()
                    && let Some(s) = &surface
                {
                    self.positions = Some(Positions {
                        surface: s.clone(),
                        values: values.clone(),
                    })
                }
                Values::Int(values)
            };
            self.attributes.push(Attribute {
                item,
                values,
                entries: entries.clone(),
            })
        }
        for a in &mut self.attributes[first..] {
            let Values::Int(v) = &a.values else { continue };
            if a.item.coder == 2 {
                let n = a.item.n;
                let mut low = [0.; 16];
                for x in &mut low[..n] {
                    *x = r.float()?
                }
                let range = r.float()?;
                let bits = r.byte()?;
                if !(1..=30).contains(&bits) {
                    return Err(damaged());
                }
                let step = range / ((1u32 << bits) - 1) as f32;
                a.values = Values::Float(
                    v.iter()
                        .enumerate()
                        .map(|(i, &x)| x as f32 * step + low[i % n])
                        .collect(),
                )
            } else if a.item.coder == 3 {
                let oct = Oct::new(r.byte()?)?;
                a.values = Values::Float(
                    v.as_chunks::<2>()
                        .0
                        .iter()
                        .flat_map(|&p| oct.normal(p))
                        .collect(),
                )
            }
        }
        Ok(())
    }
    pub fn value_count(&self) -> Result<usize> {
        self.attributes.iter().try_fold(0usize, |acc, a| {
            a.entries
                .len()
                .checked_mul(a.item.n)
                .and_then(|n| acc.checked_add(n))
                .ok_or_else(too_large)
        })
    }
    pub fn data(&self, id: Option<usize>, a: Accessor) -> Result<Vec<u8>> {
        let mut out = Vec::new();
        let Some(id) = id else {
            if a.element() != "SCALAR" || a.count() != self.indices.len() || a.component == 5126 {
                return Err(mismatch());
            }
            for &x in &self.indices {
                put(&mut out, a.component, x.into())?
            }
            return Ok(out);
        };
        let attr = self
            .attributes
            .iter()
            .find(|item| item.item.id == id)
            .ok_or_else(mismatch)?;
        let n = attr.item.n;
        if n != a.components() || attr.entries.len() != a.count() {
            return Err(mismatch());
        }
        let unsigned = attr.item.format % 2 == 0;
        for &entry in attr.entries.iter() {
            let start = (entry as usize).checked_mul(n).ok_or_else(mismatch)?;
            match &attr.values {
                Values::Float(v) => {
                    if a.component != 5126 {
                        return Err(mismatch());
                    }
                    for x in v.get(start..start + n).ok_or_else(mismatch)? {
                        out.extend(x.to_le_bytes())
                    }
                }
                Values::Int(v) => {
                    for &x in v.get(start..start + n).ok_or_else(mismatch)? {
                        put(
                            &mut out,
                            a.component,
                            if unsigned {
                                i64::from(x as u32)
                            } else {
                                x.into()
                            },
                        )?
                    }
                }
            }
        }
        Ok(out)
    }
}
fn put(out: &mut Vec<u8>, component: usize, v: i64) -> Result<()> {
    match component {
        5120 => out.push(i8::try_from(v).map_err(|_| mismatch())? as u8),
        5121 => out.push(u8::try_from(v).map_err(|_| mismatch())?),
        5122 => out.extend(i16::try_from(v).map_err(|_| mismatch())?.to_le_bytes()),
        5123 => out.extend(u16::try_from(v).map_err(|_| mismatch())?.to_le_bytes()),
        5125 => out.extend(u32::try_from(v).map_err(|_| mismatch())?.to_le_bytes()),
        5126 => out.extend((v as f32).to_le_bytes()),
        _ => return Err(mismatch()),
    }
    Ok(())
}
fn descriptions(r: &mut Reader<'_>, count: usize) -> Result<Vec<Vec<Descriptor>>> {
    let mut groups = Vec::with_capacity(count);
    for _ in 0..count {
        let len = r.count()?;
        if !(1..=64).contains(&len) {
            return Err(damaged());
        }
        let mut group = Vec::with_capacity(len);
        for _ in 0..len {
            let kind = r.byte()?;
            let format = r.byte()?;
            let n = r.byte()?;
            r.byte()?;
            if !(1..=16).contains(&n) {
                return Err(damaged());
            }
            if !matches!(format, 1..=6 | 9) {
                return Err(Unsupported(format!(
                    "Draco attribute data type {format} is not supported"
                )));
            }
            group.push(Descriptor {
                kind,
                format,
                n,
                id: r.count()?,
                coder: 0,
            });
        }
        for item in &mut group {
            item.coder = r.byte()?
        }
        groups.push(group)
    }
    Ok(groups)
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn reference_meshes() {
        let cases = include_str!("../../tests/fixtures/draco.txt");
        let mut count = 0;
        for sample in cases.lines().filter(|s| s.contains("Sample(name: \"")) {
            let field = |key: &str| {
                sample
                    .split_once(key)
                    .unwrap()
                    .1
                    .split([',', '"'])
                    .next()
                    .unwrap()
            };
            let name = field("name: \"");
            let data = loom_wire_bytes::decode_base64(field("draco: \"").as_bytes()).unwrap();
            let faces = field("faces: ").parse().unwrap();
            let points = field("points: ").parse().unwrap();
            let checksum = u32::from_str_radix(field("checksum: 0x"), 16).unwrap();
            let mesh = Mesh::decode(&data, faces, points, 1 << 16)
                .unwrap_or_else(|e| panic!("{name}: {e:?}"));
            let mut bytes: Vec<u8> = mesh
                .indices
                .into_iter()
                .flat_map(u32::to_le_bytes)
                .collect();
            for attr in mesh.attributes {
                for &j in attr.entries.iter() {
                    let from = j as usize * attr.item.n;
                    for i in from..from + attr.item.n {
                        bytes.extend(match &attr.values {
                            Values::Float(v) => v[i].to_le_bytes(),
                            Values::Int(v) => v[i].to_le_bytes(),
                        });
                    }
                }
            }
            assert_eq!(loom_wire_bytes::crc32(&bytes), checksum, "{name}");
            count += 1;
        }
        assert_eq!(count, 14);
    }
    #[test]
    fn metadata_nesting_limit() {
        let mut bytes = b"DRACO\x02\x02\x01\0\0\x80\0".to_vec();
        for _ in 0..32 {
            bytes.extend([0, 1, 0])
        }
        assert!(matches!(
            Mesh::decode(&bytes, 1, 3, 100),
            Err(LimitExceeded(_))
        ));
    }
}
#[cfg(test)]
mod twin_tests;
