#![forbid(unsafe_code)]

use loom_gltf::{Error, Options, encoded_payload, read_buffers};
use loom_model_payload::{Limits, Model, decode};

const PNG: &[u8] = include_bytes!("../../../Tests/Fixtures/gltf/png/gray-with-alpha.png");

#[derive(Default)]
struct File {
    bin: Vec<u8>,
    views: Vec<String>,
    accessors: Vec<String>,
}

impl File {
    fn view(&mut self, bytes: &[u8]) -> usize {
        self.bin.resize(self.bin.len().next_multiple_of(4), 0);
        self.views.push(format!(
            r#"{{"buffer":0,"byteOffset":{},"byteLength":{}}}"#,
            self.bin.len(),
            bytes.len()
        ));
        self.bin.extend_from_slice(bytes);
        self.views.len() - 1
    }

    fn floats(&mut self, values: &[f32], kind: &str, size: usize) -> usize {
        let bytes: Vec<u8> = values.iter().flat_map(|v| v.to_le_bytes()).collect();
        let view = self.view(&bytes);
        self.accessors.push(format!(
            r#"{{"bufferView":{view},"componentType":5126,"count":{},"type":"{kind}"}}"#,
            values.len() / size
        ));
        self.accessors.len() - 1
    }

    fn triangle(&mut self) -> String {
        let at = self.floats(&[0., 0., 0., 1., 0., 0., 0., 1., 0.], "VEC3", 3);
        format!(r#""POSITION":{at}"#)
    }

    fn glb(&self, members: &str) -> Vec<u8> {
        let mut json = format!(
            r#"{{"asset":{{"version":"2.0"}},"buffers":[{{"byteLength":{}}}],"bufferViews":[{}],"accessors":[{}],{members}}}"#,
            self.bin.len(),
            self.views.join(","),
            self.accessors.join(",")
        )
        .into_bytes();
        json.resize(json.len().next_multiple_of(4), b' ');
        let mut bin = self.bin.clone();
        bin.resize(bin.len().next_multiple_of(4), 0);
        let mut out = b"glTF".to_vec();
        for word in [2, (28 + json.len() + bin.len()) as u32, json.len() as u32] {
            out.extend(word.to_le_bytes());
        }
        out.extend(b"JSON");
        out.extend(json);
        out.extend((bin.len() as u32).to_le_bytes());
        out.extend(b"BIN\0");
        out.extend(bin);
        out
    }
}

fn scene(meshes: &str, extra: &str) -> String {
    format!(
        r#""meshes":[{meshes}],"nodes":[{{"mesh":0}}],"scenes":[{{"nodes":[0]}}],"scene":0{extra}"#
    )
}

fn mesh(attributes: &str, more: &str) -> String {
    format!(r#"{{"primitives":[{{"attributes":{{{attributes}}}{more}}}]}}"#)
}

fn plain() -> Vec<u8> {
    let mut f = File::default();
    let a = f.triangle();
    f.glb(&scene(&mesh(&a, ""), ""))
}

fn opts() -> Options {
    Limits::STANDARD.into()
}

fn set(change: impl FnOnce(&mut Options)) -> Options {
    let mut options = opts();
    change(&mut options);
    options
}

fn run(data: &[u8], options: Options) -> Result<Vec<u8>, Error> {
    encoded_payload(data, options, None)
}

fn model(bytes: &[u8]) -> Model<'_> {
    decode(bytes, Limits::STANDARD).unwrap()
}

fn over(text: &str) -> Result<(), Error> {
    Err(Error::LimitExceeded(text.into()))
}

fn invalid(text: &str) -> Result<(), Error> {
    Err(Error::Malformed(text.into()))
}

#[track_caller]
fn bounds(
    data: &[u8],
    limit: usize,
    change: impl Fn(&mut Options, usize),
    refused: Result<(), Error>,
) {
    run(data, set(|o| change(o, limit))).unwrap();
    assert_eq!(run(data, set(|o| change(o, limit - 1))).map(drop), refused);
}

#[test]
fn file_bytes() {
    let data = plain();
    let size = data.len();
    bounds(
        &data,
        size,
        |o, n| o.limits.file_bytes = n,
        over(&format!("file is larger than {} bytes", size - 1)),
    );
}

#[test]
fn meshes() {
    let mut f = File::default();
    let a = f.triangle();
    let one = format!(r#"{{"attributes":{{{a}}}}}"#);
    let data = f.glb(&scene(&format!(r#"{{"primitives":[{one},{one}]}}"#), ""));
    bounds(
        &data,
        2,
        |o, n| o.limits.meshes = n,
        over("more than 1 primitives"),
    );
}

#[test]
fn materials() {
    let mut f = File::default();
    let a = f.triangle();
    let data = f.glb(&scene(
        &mesh(&a, r#","material":0"#),
        r#","materials":[{},{}]"#,
    ));
    bounds(
        &data,
        2,
        |o, n| o.limits.materials = n,
        over("more than 1 materials"),
    );
}

fn textured(size: usize) -> Vec<u8> {
    let mut f = File::default();
    let a = f.triangle();
    let uv = f.floats(&[0., 0., 1., 0., 0., 1.], "VEC2", 2);
    let png = f.view(PNG);
    let primitive =
        |material| format!(r#"{{"attributes":{{{a},"TEXCOORD_0":{uv}}},"material":{material}}}"#);
    let primitives: Vec<_> = (0..size).map(primitive).collect();
    let materials: Vec<_> = (0..size)
        .map(|i| format!(r#"{{"pbrMetallicRoughness":{{"baseColorTexture":{{"index":{i}}}}}}}"#))
        .collect();
    let images = vec![format!(r#"{{"bufferView":{png},"mimeType":"image/png"}}"#); size];
    let textures: Vec<_> = (0..size).map(|i| format!(r#"{{"source":{i}}}"#)).collect();
    f.glb(&scene(
        &format!(r#"{{"primitives":[{}]}}"#, primitives.join(",")),
        &format!(
            r#","materials":[{}],"images":[{}],"textures":[{}]"#,
            materials.join(","),
            images.join(","),
            textures.join(",")
        ),
    ))
}

fn pictures(data: &[u8], options: Options) -> Vec<(usize, usize)> {
    let bytes = run(data, options).unwrap();
    model(&bytes)
        .textures()
        .iter()
        .map(|t| (t.width, t.height))
        .collect()
}

#[test]
fn textures() {
    let data = textured(2);
    assert_eq!(pictures(&data, set(|o| o.limits.textures = 2)).len(), 2);
    assert_eq!(pictures(&data, set(|o| o.limits.textures = 1)).len(), 1);
}

#[test]
fn vertices() {
    bounds(
        &plain(),
        3,
        |o, n| o.limits.vertices = n,
        over("more than 2 vertices"),
    );
}

#[test]
fn triangles() {
    bounds(
        &plain(),
        1,
        |o, n| o.limits.triangles = n,
        over("more than 0 triangles"),
    );
}

#[test]
fn texture_dimension() {
    let data = textured(1);
    assert_eq!(
        pictures(&data, set(|o| o.limits.texture_dimension = 5)),
        [(5, 5)]
    );
    assert_eq!(
        pictures(&data, set(|o| o.limits.texture_dimension = 4)),
        [(4, 4)]
    );
}

#[test]
fn texture_bytes() {
    let data = textured(1);
    assert_eq!(
        pictures(&data, set(|o| o.limits.texture_bytes = 100)),
        [(5, 5)]
    );
    assert_eq!(pictures(&data, set(|o| o.limits.texture_bytes = 99)), []);
}

#[test]
fn payload_bytes() {
    let data = plain();
    let size = run(&data, opts()).unwrap().len();
    run(&data, set(|o| o.limits.payload_bytes = size)).unwrap();
    assert_eq!(
        run(&data, set(|o| o.limits.payload_bytes = size - 1)).map(drop),
        over("model exceeds the payload limits")
    );
}

fn skinned() -> Vec<u8> {
    let mut f = File::default();
    let a = f.triangle();
    let joints = f.view(&[0, 1, 0, 0].repeat(3));
    f.accessors.push(format!(
        r#"{{"bufferView":{joints},"componentType":5121,"count":3,"type":"VEC4"}}"#
    ));
    let j = f.accessors.len() - 1;
    let w = f.floats(&[0.5, 0.5, 0., 0.].repeat(3), "VEC4", 4);
    f.glb(&format!(
        r#""meshes":[{}],"skins":[{{"joints":[1,2]}}],"nodes":[{{"mesh":0,"skin":0}},{{"name":"abcd"}},{{"name":"b"}}],"scenes":[{{"nodes":[0,1,2]}}],"scene":0"#,
        mesh(&format!(r#"{a},"JOINTS_0":{j},"WEIGHTS_0":{w}"#), "")
    ))
}

#[test]
fn joints() {
    bounds(
        &skinned(),
        2,
        |o, n| o.limits.joints = n,
        over("more than 1 joints"),
    );
}

fn animated(clips: usize, channels: usize, times: &[f32]) -> Vec<u8> {
    let mut f = File::default();
    let a = f.triangle();
    let input = f.floats(times, "SCALAR", 1);
    let values: Vec<f32> = (0..times.len() * 3).map(|i| i as f32).collect();
    let output = f.floats(&values, "VEC3", 3);
    let channel: Vec<_> = ["translation", "scale"][..channels]
        .iter()
        .map(|path| format!(r#"{{"sampler":0,"target":{{"node":0,"path":"{path}"}}}}"#))
        .collect();
    let clip = format!(
        r#"{{"samplers":[{{"input":{input},"output":{output}}}],"channels":[{}]}}"#,
        channel.join(",")
    );
    let all = vec![clip; clips].join(",");
    f.glb(&scene(&mesh(&a, ""), &format!(r#","animations":[{all}]"#)))
}

fn keys(data: &[u8], options: Options) -> usize {
    let bytes = run(data, options).unwrap();
    model(&bytes).clips()[0].tracks[0].times.floats().count()
}

#[test]
fn clips() {
    bounds(
        &animated(2, 1, &[0., 1.]),
        2,
        |o, n| o.limits.clips = n,
        over("more than 1 animations"),
    );
}

#[test]
fn keys_per_track() {
    let data = animated(1, 1, &[0., 1., 2.]);
    assert_eq!(keys(&data, set(|o| o.limits.keys_per_track = 3)), 3);
    assert_eq!(keys(&data, set(|o| o.limits.keys_per_track = 2)), 2);
    let eight: Vec<f32> = (0..8).map(|i| i as f32).collect();
    let nine: Vec<f32> = (0..9).map(|i| i as f32).collect();
    run(
        &animated(1, 1, &eight),
        set(|o| o.limits.keys_per_track = 2),
    )
    .unwrap();
    assert_eq!(
        run(&animated(1, 1, &nine), set(|o| o.limits.keys_per_track = 2)).map(drop),
        over("animation 0 sampler 0 has too many keyframes")
    );
}

#[test]
fn total_keys() {
    bounds(
        &animated(1, 1, &[0., 1.]),
        2,
        |o, n| o.limits.total_keys = n,
        over("more than 1 keyframes"),
    );
}

#[test]
fn name_bytes() {
    let mut f = File::default();
    let a = f.triangle();
    let data = f.glb(&format!(
        r#""meshes":[{}],"nodes":[{{"mesh":0,"name":"abcd"}}],"scenes":[{{"nodes":[0]}}],"scene":0"#,
        mesh(&a, "")
    ));
    for (limit, name) in [(4, "abcd"), (3, "abc")] {
        let bytes = run(&data, set(|o| o.limits.name_bytes = limit)).unwrap();
        assert_eq!(model(&bytes).meshes()[0].name, name);
    }
}

#[test]
fn duration() {
    let limit = |o: &mut Options| o.limits.duration = 10.;
    run(&animated(1, 1, &[0., 10.]), set(limit)).unwrap();
    assert_eq!(
        run(&animated(1, 1, &[0., 11.]), set(limit)).map(drop),
        over("animation 0 is longer than 10.0 s")
    );
}

#[test]
fn json_bytes() {
    let data = plain();
    let size = u32::from_le_bytes(data[12..16].try_into().unwrap()) as usize;
    bounds(
        &data,
        size,
        |o, n| o.json_bytes = n,
        over(&format!("JSON chunk is larger than {} bytes", size - 1)),
    );
}

#[test]
fn depth() {
    bounds(
        &plain(),
        6,
        |o, n| o.depth = n,
        over("JSON nesting is deeper than 5"),
    );
}

fn two_nodes() -> Vec<u8> {
    let mut f = File::default();
    let a = f.triangle();
    f.glb(&format!(
        r#""meshes":[{}],"nodes":[{{"children":[1]}},{{"mesh":0}}],"scenes":[{{"nodes":[0]}}],"scene":0"#,
        mesh(&a, "")
    ))
}

#[test]
fn nodes() {
    bounds(
        &two_nodes(),
        2,
        |o, n| o.nodes = n,
        over("more than 1 nodes"),
    );
}

#[test]
fn accessors() {
    let mut f = File::default();
    let a = f.triangle();
    f.triangle();
    let data = f.glb(&scene(&mesh(&a, ""), ""));
    bounds(
        &data,
        2,
        |o, n| o.accessors = n,
        over("more than 1 accessors"),
    );
}

#[test]
fn views() {
    let mut f = File::default();
    let a = f.triangle();
    f.view(&[0; 4]);
    let data = f.glb(&scene(&mesh(&a, ""), ""));
    bounds(
        &data,
        2,
        |o, n| o.views = n,
        over("more than 1 bufferViews"),
    );
}

#[test]
fn buffers() {
    let data = br#"{"asset":{"version":"2.0"},"buffers":[{"byteLength":1,"uri":"data:;base64,AA=="},{"byteLength":1,"uri":"data:;base64,AA=="}]}"#;
    let read = |buffers| read_buffers(data, set(|o| o.buffers = buffers), None).map(drop);
    assert_eq!(read(2), Ok(()));
    assert_eq!(read(1), over("more than 1 buffers"));
}

#[test]
fn images() {
    bounds(
        &textured(2),
        2,
        |o, n| o.images = n,
        over("more than 1 textures"),
    );
}

#[test]
fn animations() {
    let data = animated(5, 1, &[0., 1.]);
    let list = |n| {
        run(
            &data,
            set(|o| {
                o.animations = n;
                o.limits.clips = 64
            }),
        )
        .map(drop)
    };
    assert_eq!(list(2), Ok(()));
    assert_eq!(list(1), over("more than 4 animations"));
}

#[test]
fn channels() {
    bounds(
        &animated(1, 2, &[0., 1.]),
        2,
        |o, n| o.channels = n,
        over("more than 1 animation channels"),
    );
    assert_eq!(
        run(&animated(2, 2, &[0., 1.]), set(|o| o.channels = 3)).map(drop),
        over("more than 3 animation channels")
    );
}

#[test]
fn node_depth() {
    bounds(
        &two_nodes(),
        1,
        |o, n| o.node_depth = n,
        over("node hierarchy is deeper than 0"),
    );
}

fn morphed() -> Vec<u8> {
    let mut f = File::default();
    let a = f.triangle();
    let t = f.triangle();
    let data = mesh(&a, &format!(r#","targets":[{{{t}}},{{{t}}}]"#));
    f.glb(&scene(&data, ""))
}

#[test]
fn morph_targets() {
    bounds(
        &morphed(),
        2,
        |o, n| o.morph_targets = n,
        invalid("mesh 0 primitive 0 morph targets are invalid"),
    );
}

#[test]
fn morph_bytes() {
    let mut f = File::default();
    let a = f.triangle();
    let t = f.triangle();
    let input = f.floats(&[0., 1.], "SCALAR", 1);
    let output = f.floats(&[0., 0., 1., 1.], "SCALAR", 1);
    let data = f.glb(&scene(
        &mesh(&a, &format!(r#","targets":[{{{t}}},{{{t}}}]"#)),
        &format!(
            r#","animations":[{{"samplers":[{{"input":{input},"output":{output}}}],"channels":[{{"sampler":0,"target":{{"node":0,"path":"weights"}}}}]}}]"#
        ),
    ));
    bounds(
        &data,
        96,
        |o, n| o.morph_bytes = n,
        over("morph data is larger than the limit"),
    );
}

#[test]
fn buffer_bytes() {
    bounds(
        &plain(),
        36,
        |o, n| o.buffer_bytes = n,
        over("buffers are larger than 35 bytes"),
    );
}

#[test]
fn image_bytes() {
    let data = textured(1);
    assert_eq!(
        pictures(&data, set(|o| o.image_bytes = PNG.len())),
        [(5, 5)]
    );
    assert_eq!(pictures(&data, set(|o| o.image_bytes = PNG.len() - 1)), []);
}

#[test]
fn source_pixels() {
    let data = textured(1);
    assert_eq!(pictures(&data, set(|o| o.source_pixels = 25)), [(5, 5)]);
    assert_eq!(pictures(&data, set(|o| o.source_pixels = 24)), []);
}

#[test]
fn components() {
    let data = plain();
    bounds(
        &data,
        9,
        |o, n| o.components = n,
        over("accessor data exceeds the read budget"),
    );
}
