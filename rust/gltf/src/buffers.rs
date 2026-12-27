use super::draco;
use super::{Fields, LimitExceeded, Malformed, Object, Options, Result, Unsupported};
use std::borrow::Cow;
use std::collections::{HashMap, HashSet};
use std::sync::Arc;

pub type Resolver<'a> = dyn Fn(&str) -> Option<Vec<u8>> + 'a;
pub type BoundedResolver<'a> = dyn Fn(&str, usize) -> Result<Option<Vec<u8>>> + 'a;

#[derive(Clone, Copy)]
pub(super) enum ResourceSource<'a> {
    Local(&'a Resolver<'a>),
    Bounded(&'a BoundedResolver<'a>),
}

impl ResourceSource<'_> {
    fn get(self, name: &str, max: usize) -> Result<Option<Vec<u8>>> {
        match self {
            Self::Local(load) => Ok(load(name)),
            Self::Bounded(load) => load(name, max),
        }
    }
}

fn relative(uri: &str) -> Option<String> {
    if uri.len() > 512 {
        return None;
    }
    let mut out = Vec::with_capacity(uri.len());
    let mut it = uri.bytes();
    while let Some(b) = it.next() {
        out.push(if b == b'%' {
            let a = (it.next()? as char).to_digit(16)?;
            let b = (it.next()? as char).to_digit(16)?;
            (a * 16 + b) as u8
        } else {
            b
        })
    }
    let path = String::from_utf8(out).ok()?;
    if path
        .bytes()
        .any(|b| b < 32 || matches!(b, 127 | b':' | b'\\'))
        || path.split('/').any(|c| matches!(c, "" | "." | ".."))
    {
        return None;
    }
    Some(path)
}

fn base64(body: &[u8]) -> Option<Vec<u8>> {
    if let Some(decoded) = loom_wire_bytes::decode_base64(body) {
        return Some(decoded);
    }
    let end = body.iter().rposition(|&b| b != b'=').map_or(0, |i| i + 1);
    let pad = body.len() - end;
    let required = (4 - end % 4) % 4;
    if required == 3 || required > pad {
        return None;
    }
    if end == 0 {
        return (pad >= 4).then(|| vec![0]);
    }
    let mut data = body[..end + required].to_vec();
    let symbols = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    if required == 0 && data[end - 2] == b'=' {
        let final_byte = symbols.iter().position(|&b| b == data[end - 1])? as u8;
        data[end - 1] = b'=';
        let i = symbols.iter().position(|&b| b == data[end - 3])?;
        data[end - 3] = symbols[i & 48];
        let mut decoded = loom_wire_bytes::decode_base64(&data)?;
        decoded.push(final_byte);
        return Some(decoded);
    }
    if required > 0 {
        let i = symbols.iter().position(|&b| b == data[end - 1])?;
        data[end - 1] = symbols[i & (!0usize << (required * 2))];
    }
    loom_wire_bytes::decode_base64(&data)
}

pub(super) fn load(uri: &str, max: usize, resolve: Option<ResourceSource<'_>>) -> Result<Vec<u8>> {
    if let Some(body) = uri.strip_prefix("data:") {
        let (header, body) = body
            .split_once(',')
            .ok_or_else(|| Malformed("data URI has no payload".into()))?;
        if !header.ends_with(";base64") {
            return Err(Unsupported("data URI is not base64".into()));
        }
        let padding = if body.ends_with("==") {
            2
        } else {
            usize::from(body.ends_with('='))
        };
        let limit = || LimitExceeded(format!("data URI is larger than {max} bytes"));
        if (body.len() / 4 * 3).saturating_sub(padding) > max {
            return Err(limit());
        }
        let data = base64(body.as_bytes())
            .ok_or_else(|| Malformed("data URI is not valid base64".into()))?;
        if data.len() > max {
            return Err(limit());
        }
        return Ok(data);
    }
    let name = || uri.chars().take(64).collect::<String>();
    let resolve = resolve.ok_or_else(|| {
        Unsupported(format!(
            "external resource {} is not available; embed it or use .glb",
            name()
        ))
    })?;
    let path = relative(uri)
        .ok_or_else(|| Malformed("external resource path is not a plain relative path".into()))?;
    let mut data = resolve.get(uri, max)?;
    if data.is_none() && path != uri && relative(&path).is_some() {
        data = resolve.get(&path, max)?;
    }
    let data = data.ok_or_else(|| Malformed(format!("external resource {} is missing", name())))?;
    if data.len() > max {
        return Err(LimitExceeded(format!(
            "external resource is larger than {max} bytes"
        )));
    }
    Ok(data)
}

struct View {
    buffer: usize,
    offset: usize,
    length: usize,
    stride: usize,
}
#[derive(Clone, Copy)]
struct Sparse {
    count: usize,
    indices: usize,
    start: usize,
    size: usize,
    values: usize,
    offset: usize,
}
#[derive(Clone, Copy)]
pub struct Accessor {
    view: Option<usize>,
    offset: usize,
    pub(super) component: usize,
    pub(super) normalized: bool,
    count: usize,
    element: &'static str,
    components: usize,
    size: usize,
    sparse: Option<Sparse>,
}
impl Accessor {
    pub fn count(&self) -> usize {
        self.count
    }
    pub fn components(&self) -> usize {
        self.components
    }
    pub fn element(&self) -> &'static str {
        self.element
    }
    pub fn unsigned(&self) -> bool {
        matches!(self.component, 5121 | 5123 | 5125)
    }
    pub fn has_data(&self) -> bool {
        self.view.is_some() || self.sparse.is_some()
    }
}

fn float_as<const COMPONENT: usize, const NORMALIZED: bool>(bits: u32) -> f32 {
    let (n, scale) = match COMPONENT {
        5120 => (bits as i8 as f32, 127.0),
        5121 => (bits as f32, 255.0),
        5122 => (bits as i16 as f32, 32767.0),
        5123 => (bits as f32, 65535.0),
        5125 => return bits as f32,
        _ => return f32::from_bits(bits),
    };
    if NORMALIZED { (n / scale).max(-1.0) } else { n }
}

struct Decoded {
    view: usize,
    id: Option<usize>,
    data: Vec<u8>,
}
const DRACO: &str = "KHR_draco_mesh_compression";
#[derive(Clone)]
enum FloatCache {
    Empty,
    Packed(usize),
    Shared(Arc<[f32]>),
}
pub struct Store<'a> {
    buffers: Vec<Cow<'a, [u8]>>,
    views: Vec<View>,
    accessors: Vec<Accessor>,
    budget: usize,
    decoded: HashMap<usize, Decoded>,
    compressed: usize,
    required_draco: bool,
    cache: Vec<FloatCache>,
}
const MESHOPT: [&str; 2] = ["KHR_meshopt_compression", "EXT_meshopt_compression"];
fn meshopt<'a, 'b>(v: &'b Object<'a>) -> Option<&'b Object<'a>> {
    let ex = v.object("extensions")?;
    MESHOPT.iter().find_map(|name| ex.object(name))
}
fn offset(obj: &Object<'_>, what: &str) -> Result<usize> {
    if !obj.contains_key("byteOffset") {
        return Ok(0);
    }
    obj.index("byteOffset")
        .ok_or_else(|| Malformed(format!("{what} byteOffset is invalid")))
}

type Sources<'a, 'b> = (HashSet<usize>, HashSet<usize>, Vec<Option<&'b Object<'a>>>);

fn sources<'a, 'b>(
    root: &Object<'_>,
    bin: Option<&[u8]>,
    list: &[&'b Object<'a>],
    entries: &[&'b Object<'a>],
) -> Sources<'a, 'b> {
    let required = root
        .get("extensionsRequired")
        .and_then(|v| v.array())
        .is_some_and(|a| {
            a.iter()
                .filter_map(|v| v.string())
                .any(|s| MESHOPT.contains(&s))
        });
    let mut needed = HashSet::new();
    let mut spare = HashSet::new();
    let mut compressed = Vec::with_capacity(entries.len());
    for entry in entries {
        let source = meshopt(entry);
        let plain = entry.index("buffer");
        let copy = plain.is_some_and(|i| {
            list.get(i)
                .is_some_and(|b| b.contains_key("uri") || i == 0 && bin.is_some())
        });
        let packed = source.and_then(|s| s.index("buffer"));
        let use_packed = source.is_some() && (required || !copy);
        compressed.push(source.filter(|_| use_packed));
        needed.extend(if use_packed { packed } else { plain });
        if source.is_some() {
            spare.extend(if use_packed { plain } else { packed })
        }
    }
    (needed, spare, compressed)
}

pub(super) fn ask_ahead(
    root: &Object<'_>,
    bin: Option<&[u8]>,
    options: Options,
    resolve: ResourceSource<'_>,
) -> Result<()> {
    let list = root.list("buffers", options.buffers)?;
    let entries = root.list("bufferViews", options.views)?;
    let (needed, spare, _) = sources(root, bin, &list, &entries);
    let mut room = options.buffer_bytes;
    for (i, b) in list.iter().enumerate() {
        let Some(len) = b.index("byteLength").filter(|&n| n > 0) else {
            break;
        };
        if !needed.contains(&i)
            && (spare.contains(&i) || meshopt(b).and_then(|v| v.boolean("fallback")) == Some(true))
        {
            continue;
        }
        if len > room {
            break;
        }
        if let Some(uri) = b.get("uri") {
            let Some(uri) = uri.string() else { break };
            load(uri, room, Some(resolve))?;
        }
        room -= len;
    }
    Ok(())
}

impl<'a> Store<'a> {
    pub(super) fn new(
        root: &Object<'_>,
        bin: Option<&'a [u8]>,
        options: Options,
        resolve: Option<ResourceSource<'_>>,
    ) -> Result<Self> {
        let list = root.list("buffers", options.buffers)?;
        let entries = root.list("bufferViews", options.views)?;
        let (needed, spare, compressed) = sources(root, bin, &list, &entries);
        let mut buffers = Vec::with_capacity(list.len());
        let mut lengths = Vec::with_capacity(list.len());
        let mut room = options.buffer_bytes;
        let limit = || {
            LimitExceeded(format!(
                "buffers are larger than {} bytes",
                options.buffer_bytes
            ))
        };
        for (i, b) in list.iter().enumerate() {
            let len = b
                .index("byteLength")
                .filter(|&n| n > 0)
                .ok_or_else(|| Malformed(format!("buffer {i} has no byteLength")))?;
            lengths.push(len);
            if !needed.contains(&i)
                && (spare.contains(&i)
                    || meshopt(b).and_then(|v| v.boolean("fallback")) == Some(true))
            {
                buffers.push(Cow::Borrowed(&[][..]));
                continue;
            }
            if len > room {
                return Err(limit());
            }
            let short = || Malformed(format!("buffer {i} is shorter than its byteLength"));
            let data = if let Some(uri) = b.get("uri") {
                let uri = uri
                    .string()
                    .ok_or_else(|| Malformed(format!("buffer {i} uri is not a string")))?;
                let mut data = load(uri, room, resolve)?;
                if data.len() < len {
                    return Err(short());
                }
                data.truncate(len);
                if data.capacity() / 2 > len {
                    data.shrink_to_fit()
                }
                Cow::Owned(data)
            } else {
                let data = bin
                    .filter(|_| i == 0)
                    .ok_or_else(|| Malformed(format!("buffer {i} has no data")))?;
                Cow::Borrowed(data.get(..len).ok_or_else(short)?)
            };
            room -= len;
            buffers.push(data);
        }
        let mut views = Vec::with_capacity(entries.len());
        for (i, v) in entries.iter().enumerate() {
            let what = format!("bufferView {i}");
            let buffer = v.required("buffer", lengths.len(), &what)?;
            let offset = offset(v, &what)?;
            let length = v
                .index("byteLength")
                .filter(|&n| n > 0)
                .ok_or_else(|| Malformed(format!("{what} has no byteLength")))?;
            let stride = if v.contains_key("byteStride") {
                v.index("byteStride")
                    .filter(|n| (4..=252).contains(n) && n % 4 == 0)
                    .ok_or_else(|| Malformed(format!("{what} byteStride is invalid")))?
            } else {
                0
            };
            if offset > lengths[buffer] || length > lengths[buffer] - offset {
                return Err(Malformed(format!("{what} runs past its buffer")));
            }
            if let Some(source) = compressed[i] {
                room = room.checked_sub(length).ok_or_else(limit)?;
                let decoded = decompress(source, &buffers[..list.len()], length, &what)?;
                views.push(View {
                    buffer: buffers.len(),
                    offset: 0,
                    length,
                    stride,
                });
                buffers.push(Cow::Owned(decoded));
            } else {
                views.push(View {
                    buffer,
                    offset,
                    length,
                    stride,
                })
            }
        }
        let accessors: Vec<_> = root
            .list("accessors", options.accessors)?
            .iter()
            .enumerate()
            .map(|(i, a)| accessor(i, a, &views))
            .collect::<Result<_>>()?;
        let cache = vec![FloatCache::Empty; accessors.len()];
        Ok(Self {
            buffers,
            views,
            accessors,
            budget: options.components,
            decoded: HashMap::new(),
            compressed: (options.limits.payload_bytes / 4).max(1 << 16),
            required_draco: root
                .get("extensionsRequired")
                .and_then(|v| v.array())
                .is_some_and(|a| a.iter().any(|v| v.string() == Some(DRACO))),
            cache,
        })
    }
    pub(super) fn draco(
        &mut self,
        p: &Object<'_>,
        attrs: &Object<'_>,
        pos: usize,
        ix: Option<usize>,
        mode: usize,
        what: &str,
    ) -> Result<()> {
        let Some(raw) = p.object("extensions").and_then(|o| o.get(DRACO)) else {
            return Ok(());
        };
        if !self.required_draco && self.accessors[pos].has_data() {
            return Ok(());
        }
        let invalid = || Malformed(format!("{what} {DRACO} is invalid"));
        let block = raw.object().ok_or_else(invalid)?;
        let ids = block.object("attributes").ok_or_else(invalid)?;
        let indices = ix.ok_or_else(invalid)?;
        if mode != 4 {
            return Err(Unsupported(format!(
                "{what} {DRACO} triangle strips are not supported"
            )));
        }
        let view = block.required("bufferView", self.views.len(), &format!("{what} {DRACO}"))?;
        let mut wanted = vec![(None, indices)];
        for (name, value) in ids {
            let fail = || {
                Malformed(format!(
                    "{what} {DRACO} attribute {} is invalid",
                    name.chars().take(32).collect::<String>()
                ))
            };
            let id = value.index().ok_or_else(fail)?;
            let index = attrs
                .optional(name, self.accessors.len(), what)?
                .ok_or_else(fail)?;
            wanted.push((Some(id), index))
        }
        if wanted.iter().all(|&(id, k)| {
            self.decoded
                .get(&k)
                .is_some_and(|d| d.view == view && d.id == id)
        }) {
            return Ok(());
        }
        if wanted.iter().any(|&(_, k)| self.decoded.contains_key(&k)) {
            return Err(Malformed(format!(
                "{what} shares an accessor between Draco meshes"
            )));
        }
        let points = self.accessors[wanted.get(1).ok_or_else(draco::mismatch)?.1].count;
        let count = self.accessors[indices].count;
        if count % 3 != 0
            || wanted[1..]
                .iter()
                .any(|&(_, k)| self.accessors[k].count != points)
        {
            return Err(draco::mismatch());
        }
        self.spend(count.saturating_add(self.views[view].length / 4))?;
        let mesh = draco::Mesh::decode(
            self.view(view).ok_or_else(draco::mismatch)?,
            count / 3,
            points,
            self.budget.min(self.compressed),
        )?;
        let used = mesh.value_count()?;
        self.spend(used)?;
        self.compressed = self.compressed.saturating_sub(used);
        for (id, k) in wanted {
            let data = mesh.data(id, self.accessors[k])?;
            self.decoded.insert(k, Decoded { view, id, data });
        }
        Ok(())
    }
    pub fn view_count(&self) -> usize {
        self.views.len()
    }
    pub fn view(&self, index: usize) -> Option<&[u8]> {
        let v = self.views.get(index)?;
        self.buffers
            .get(v.buffer)?
            .get(v.offset..v.offset.checked_add(v.length)?)
    }
    pub fn accessors(&self) -> &[Accessor] {
        &self.accessors
    }
}

fn decompress(
    source: &Object<'_>,
    buffers: &[Cow<'_, [u8]>],
    length: usize,
    what: &str,
) -> Result<Vec<u8>> {
    let label = format!("{what} compression");
    let i = source.required("buffer", buffers.len(), &label)?;
    let start = offset(source, &label)?;
    let data = source
        .index("byteLength")
        .and_then(|n| buffers[i].get(start..)?.get(..n))
        .ok_or_else(|| Malformed(format!("{what} compressed data runs past its buffer")))?;
    let stride = source.index("byteStride").unwrap_or(0);
    let count = source.index("count").unwrap_or(0);
    let mode = source.string("mode");
    let filter = if source.contains_key("filter") {
        source.string("filter")
    } else {
        Some("NONE")
    };
    let valid = match mode {
        Some("ATTRIBUTES") => (4..=256).contains(&stride) && stride % 4 == 0,
        Some("TRIANGLES" | "INDICES") => {
            matches!(stride, 2 | 4)
                && filter == Some("NONE")
                && (mode == Some("INDICES") || count % 3 == 0)
        }
        _ => false,
    } && match filter {
        Some("NONE" | "EXPONENTIAL") => true,
        Some("OCTAHEDRAL" | "COLOR") => matches!(stride, 4 | 8),
        Some("QUATERNION") => stride == 8,
        _ => false,
    };
    if !valid || count.checked_mul(stride) != Some(length) {
        return Err(Malformed(format!("{label} is invalid")));
    }
    super::meshopt::decode(
        data,
        mode.unwrap_or_default(),
        filter.unwrap_or_default(),
        count,
        stride,
    )
    .ok_or_else(|| Malformed(format!("{what} compressed data is damaged")))
}

fn accessor(i: usize, a: &Object<'_>, views: &[View]) -> Result<Accessor> {
    let what = format!("accessor {i}");
    let view = a.optional("bufferView", views.len(), &what)?;
    let start = offset(a, &what)?;
    let component = a.index("componentType").unwrap_or(0);
    let size = match component {
        5120 | 5121 => 1,
        5122 | 5123 => 2,
        5125 | 5126 => 4,
        _ => return Err(Malformed(format!("{what} componentType is invalid"))),
    };
    let count = a
        .index("count")
        .filter(|&n| n > 0)
        .ok_or_else(|| Malformed(format!("{what} count is invalid")))?;
    let (element, components) = [
        ("SCALAR", 1),
        ("VEC2", 2),
        ("VEC3", 3),
        ("VEC4", 4),
        ("MAT2", 4),
        ("MAT3", 9),
        ("MAT4", 16),
    ]
    .into_iter()
    .find(|(name, _)| Some(*name) == a.string("type"))
    .ok_or_else(|| Malformed(format!("{what} type is invalid")))?;
    let normalized = a.boolean("normalized").unwrap_or(false);
    let sparse = if let Some(s) = a.object("sparse") {
        let invalid = || Malformed(format!("{what} sparse is invalid"));
        let n = s
            .index("count")
            .filter(|&n| n > 0 && n <= count)
            .ok_or_else(invalid)?;
        let si = s.object("indices").ok_or_else(invalid)?;
        let sv = s.object("values").ok_or_else(invalid)?;
        let label = format!("{what} sparse indices");
        let indices = si.required("bufferView", views.len(), &label)?;
        let start = offset(si, &label)?;
        let size = match si.index("componentType") {
            Some(5121) => 1,
            Some(5123) => 2,
            Some(5125) => 4,
            _ => return Err(Malformed(format!("{what} sparse index type is invalid"))),
        };
        let label = format!("{what} sparse values");
        let values = sv.required("bufferView", views.len(), &label)?;
        Some(Sparse {
            count: n,
            indices,
            start,
            size,
            values,
            offset: offset(sv, &label)?,
        })
    } else {
        None
    };
    if let Some(i) = view {
        let v = &views[i];
        let bytes = size * components;
        let stride = if v.stride == 0 { bytes } else { v.stride };
        if stride < bytes {
            return Err(Malformed(format!("{what} is wider than its byteStride")));
        }
        if (count - 1)
            .checked_mul(stride)
            .and_then(|n| n.checked_add(bytes))
            .and_then(|n| n.checked_add(start))
            .is_none_or(|n| n > v.length)
        {
            return Err(Malformed(format!("{what} runs past its bufferView")));
        }
    } else if sparse.is_none() && start != 0 {
        return Err(Malformed(format!("{what} has an offset but no bufferView")));
    }
    Ok(Accessor {
        view,
        offset: start,
        component,
        normalized,
        count,
        element,
        components,
        size,
        sparse,
    })
}

fn word(bytes: &[u8]) -> u32 {
    match *bytes {
        [a] => u32::from(a),
        [a, b] => u32::from(u16::from_le_bytes([a, b])),
        [a, b, c, d] => u32::from_le_bytes([a, b, c, d]),
        _ => 0,
    }
}
impl Store<'_> {
    fn get(&self, i: usize, allowed: &[&str], what: &str) -> Result<Accessor> {
        let a = *self
            .accessors
            .get(i)
            .ok_or_else(|| Malformed(format!("{what} accessor is out of range")))?;
        if !allowed.contains(&a.element) {
            return Err(Malformed(format!("{what} accessor has type {}", a.element)));
        }
        Ok(a)
    }
    fn spend(&mut self, n: usize) -> Result<()> {
        self.budget = self
            .budget
            .checked_sub(n)
            .ok_or_else(|| LimitExceeded("accessor data exceeds the read budget".into()))?;
        Ok(())
    }
    fn packed(&self, view: usize, a: Accessor, what: &str) -> Result<Vec<f32>> {
        let too_large = || LimitExceeded(format!("{what} accessor is too large"));
        let n = a.count.checked_mul(a.components).ok_or_else(too_large)?;
        let bytes = self
            .view(view)
            .and_then(|b| b.get(a.offset..))
            .and_then(|b| b.get(..n.checked_mul(4)?))
            .ok_or_else(too_large)?;
        let mut out = Vec::new();
        out.try_reserve_exact(n).map_err(|_| too_large())?;
        out.extend(
            bytes
                .as_chunks::<4>()
                .0
                .iter()
                .map(|&b| f32::from_le_bytes(b)),
        );
        Ok(out)
    }
    pub fn editable(&mut self, i: usize, allowed: &[&str], what: &str) -> Result<Vec<f32>> {
        let a = self.get(i, allowed, what)?;
        match &self.cache[i] {
            FloatCache::Shared(v) => return Ok(v.to_vec()),
            FloatCache::Packed(view) => return self.packed(*view, a, what),
            FloatCache::Empty => {}
        }
        if let Some(view) = a.view
            && a.component == 5126
            && a.sparse.is_none()
            && self.views[view].stride <= a.components * 4
            && !self.decoded.contains_key(&i)
        {
            self.spend(
                a.count
                    .checked_mul(a.components)
                    .ok_or_else(|| LimitExceeded(format!("{what} accessor is too large")))?,
            )?;
            let out = self.packed(view, a, what)?;
            if out.iter().map(|v| v.abs().to_bits()).max().unwrap_or(0) >= f32::INFINITY.to_bits() {
                return Err(Malformed(format!("{what} has non-finite values")));
            }
            self.cache[i] = FloatCache::Packed(view);
            return Ok(out);
        }
        Ok(self.floats(i, allowed, what)?.to_vec())
    }
    pub fn floats(&mut self, i: usize, allowed: &[&str], what: &str) -> Result<Arc<[f32]>> {
        let a = self.get(i, allowed, what)?;
        if let FloatCache::Shared(v) = &self.cache[i] {
            return Ok(v.clone());
        }
        if matches!(a.element, "MAT2" | "MAT3") && a.component != 5126 {
            return Err(Unsupported(format!(
                "{what} packed matrices are not supported"
            )));
        }
        let out = if let FloatCache::Packed(view) = self.cache[i] {
            self.packed(view, a, what)?
        } else {
            match (a.component, a.normalized) {
                (5120, true) => self.read(i, a, what, float_as::<5120, true>)?,
                (5120, false) => self.read(i, a, what, float_as::<5120, false>)?,
                (5121, true) => self.read(i, a, what, float_as::<5121, true>)?,
                (5121, false) => self.read(i, a, what, float_as::<5121, false>)?,
                (5122, true) => self.read(i, a, what, float_as::<5122, true>)?,
                (5122, false) => self.read(i, a, what, float_as::<5122, false>)?,
                (5123, true) => self.read(i, a, what, float_as::<5123, true>)?,
                (5123, false) => self.read(i, a, what, float_as::<5123, false>)?,
                (5125, _) => self.read(i, a, what, float_as::<5125, false>)?,
                _ => self.read(i, a, what, float_as::<5126, false>)?,
            }
        };
        if out.iter().any(|v| !v.is_finite()) {
            return Err(Malformed(format!("{what} has non-finite values")));
        }
        let data: Arc<[f32]> = out.into();
        self.cache[i] = FloatCache::Shared(data.clone());
        Ok(data)
    }
    pub fn uints(&mut self, i: usize, allowed: &[&str], what: &str) -> Result<Vec<u32>> {
        let a = self.get(i, allowed, what)?;
        if !a.unsigned() {
            return Err(Malformed(format!(
                "{what} accessor is not an unsigned integer accessor"
            )));
        }
        self.read(i, a, what, |n| n)
    }
    fn read<T: Default + Copy>(
        &mut self,
        i: usize,
        a: Accessor,
        what: &str,
        convert: impl Fn(u32) -> T,
    ) -> Result<Vec<T>> {
        let too_large = || LimitExceeded(format!("{what} accessor is too large"));
        let n = a.count.checked_mul(a.components).ok_or_else(too_large)?;
        self.spend(n)?;
        if let Some(d) = self.decoded.get(&i) {
            return Ok(d
                .data
                .chunks_exact(a.size)
                .map(|b| convert(word(b)))
                .collect());
        }
        let width = a.components * a.size;
        if let Some(s) = a.sparse {
            let values = self.views[s.values].length;
            if s.offset > values || s.count > (values - s.offset) / width {
                return Err(Malformed(format!(
                    "{what} sparse values run past their bufferView"
                )));
            }
            let indices = self.views[s.indices].length;
            if s.start > indices || s.count > (indices - s.start) / s.size {
                return Err(Malformed("sparse indices run past their bufferView".into()));
            }
            self.spend(s.count)?;
        }
        let sparse = if let Some(s) = a.sparse {
            let values = self
                .view(s.values)
                .and_then(|b| b.get(s.offset..))
                .ok_or_else(too_large)?;
            let data = self
                .view(s.indices)
                .and_then(|b| b.get(s.start..))
                .ok_or_else(too_large)?;
            let mut prev = None;
            for row in data.chunks_exact(s.size).take(s.count) {
                let target = word(row) as usize;
                if target >= a.count || prev.is_some_and(|p| p >= target) {
                    return Err(Malformed(
                        "sparse indices are not increasing or out of range".into(),
                    ));
                }
                prev = Some(target);
            }
            Some((values, data.chunks_exact(s.size).take(s.count)))
        } else {
            None
        };
        let mut out = Vec::new();
        out.try_reserve_exact(n).map_err(|_| too_large())?;
        if let Some(i) = a.view {
            let stride = self.views[i].stride.max(width);
            let data = self
                .view(i)
                .and_then(|b| b.get(a.offset..))
                .ok_or_else(too_large)?;
            if stride == width {
                match a.size {
                    1 => out.extend(data.iter().take(n).map(|&b| convert(u32::from(b)))),
                    2 => out.extend(
                        data.as_chunks::<2>()
                            .0
                            .iter()
                            .take(n)
                            .map(|&b| convert(u32::from(u16::from_le_bytes(b)))),
                    ),
                    4 => out.extend(
                        data.as_chunks::<4>()
                            .0
                            .iter()
                            .take(n)
                            .map(|&b| convert(u32::from_le_bytes(b))),
                    ),
                    size => out.extend(data.chunks_exact(size).take(n).map(|b| convert(word(b)))),
                }
            } else {
                for row in data.chunks(stride).take(a.count) {
                    out.extend(
                        row.chunks_exact(a.size)
                            .take(a.components)
                            .map(|b| convert(word(b))),
                    );
                }
            }
            if out.len() != n {
                return Err(too_large());
            }
        } else {
            out.resize(n, T::default())
        }
        if let Some((values, indices)) = sparse {
            for (row, index) in values.chunks_exact(width).zip(indices) {
                let start = word(index) as usize * a.components;
                for (dest, source) in out[start..].iter_mut().zip(row.chunks_exact(a.size)) {
                    *dest = convert(word(source))
                }
            }
        }
        Ok(out)
    }
}
