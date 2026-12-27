use super::animation::{Data, Mode, merge, track_times};
use super::json::{Object, Value, parse};
use super::math::*;
use super::testing::{Writer, list, payload, standard};
use super::{Error, encoded_payload, scene::sanitize};
use loom_model_payload::{Limits, decode};
use std::sync::Arc;

fn data(times: &[f32], mode: Mode) -> Data {
    Data {
        times: times.into(),
        values: Arc::from([]),
        mode,
        components: 1,
    }
}

fn union_times(samplers: &[&Data]) -> Vec<f32> {
    let merged: Arc<[f32]> = merge(samplers).into();
    track_times(&merged, samplers, 8).unwrap().to_vec()
}

#[test]
fn step_merge_preserves_neighbouring_keys_and_holds() {
    let bits = |v: Vec<f32>| v.into_iter().map(f32::to_bits).collect::<Vec<_>>();
    let step = 1. + 6. * f32::EPSILON;
    let next = 1. + 12. * f32::EPSILON;
    let late = f32::from_bits(1f32.to_bits() + 1);
    let line = data(&[0., 1., next, 3.], Mode::Linear);
    let held = data(&[0., step], Mode::Step);
    assert_eq!(
        bits(union_times(&[&line, &held])),
        bits(vec![0., step - 1e-4, step, next, 3.])
    );
    let close = data(&[0., 1., late], Mode::Step);
    assert_eq!(
        bits(union_times(&[&close])),
        bits(vec![0., 1. - 1e-4, late])
    );
    let start = data(&[0., 3.], Mode::Linear);
    let after = data(&[1., late], Mode::Step);
    assert_eq!(bits(union_times(&[&start, &after])), bits(vec![0., 1., 3.]));
}

fn turned(angle: f32, axis: V3) -> V4 {
    let length = dot(axis, axis).sqrt();
    let [x, y, z] = axis.map(|v| v / length * (angle * 0.5).sin());
    [x, y, z, (angle * 0.5).cos()]
}

#[test]
fn flattened_meshes_face_their_normals() {
    for step in 1..=32 {
        let outer = turned(step as f32, [1., 2., 3.]);
        let inner = turned(step as f32 * 2., [3., 1., 2.]);
        let flat = product(
            &tqs([0.; 3], outer, [1., 1., 0.]),
            &tqs([0.; 3], inner, [1.; 3]),
        );
        let mut positions = [0., 0., 0., 1., 0., 1., 0., 1., 1.];
        let mut normals = [-1., -1., 1., -1., -1., 1., -1., -1., 1.];
        let mut indices = [0, 1, 2];
        bake(&flat, &mut positions, &mut normals, &mut [], &mut indices);
        let p = indices.map(|i| -> V3 { std::array::from_fn(|k| positions[i as usize * 3 + k]) });
        let side = |a: V3| std::array::from_fn(|k| a[k] - p[0][k]);
        let face = cross(side(p[1]), side(p[2]));
        assert!(
            dot(face, [normals[0], normals[1], normals[2]]) > 0.,
            "{step}"
        );
    }
}

struct Joint {
    translation: V3,
    rotation: V4,
    inverse: Matrix,
}

fn joint(words: impl Iterator<Item = f32>) -> Joint {
    let f: Vec<f32> = words.collect();
    Joint {
        translation: [f[0], f[1], f[2]],
        rotation: [f[3], f[4], f[5], f[6]],
        inverse: matrix(&f[10..26]),
    }
}

fn animated(mut w: Writer, node: usize, path: &str, values: &[f32]) -> Writer {
    let input = w.floats(&[0., 1.], "SCALAR");
    let output = w.floats(values, "VEC3");
    w.animations = vec![format!(
        r#"{{"samplers":[{{"input":{input},"output":{output}}}],"channels":[{{"sampler":0,"target":{{"node":{node},"path":"{path}"}}}}]}}"#
    )];
    w
}

fn with_normals(normals: &[f32]) -> Writer {
    let mut w = Writer::triangle(true);
    let normal = w.floats(normals, "VEC3");
    w.meshes = vec![format!(
        r#"{{"primitives":[{{"attributes":{{"POSITION":0,"NORMAL":{normal}}}}}]}}"#
    )];
    w
}

#[test]
fn small_node_scales_keep_rigid_binding_and_normals() {
    for scale in [0.1f64, 0.001, 0.0001] {
        let mut w = with_normals(&[1., 1., 0.].repeat(4));
        w.nodes = vec![
            r#"{"children":[1],"scale":[0.1,0.1,0.1]}"#.into(),
            format!(r#"{{"mesh":0,"scale":[{scale},{},{scale}]}}"#, scale / 2.),
        ];
        let w = animated(w, 1, "translation", &[0., 0., 0., 1., 0., 0.]);
        let bytes = payload(&w.glb()).unwrap();
        let model = decode(&bytes, Limits::STANDARD).unwrap();
        let mesh = &model.meshes()[0];
        let j = joint(
            model.joints()[usize::from(mesh.joint_indices[4][0])]
                .transform
                .floats(),
        );
        let p: Vec<f32> = mesh.positions.floats().collect();
        let local = transform(&j.inverse, [p[3], p[4], p[5], 1.]);
        assert!((local[0] - 1.).abs() <= 1e-4, "{scale} {}", local[0]);
        let n: Vec<f32> = mesh.normals.floats().collect();
        assert!((n[0] - 0.4472136).abs() <= 1e-5, "{scale}");
        assert!((n[1] - 0.8944272).abs() <= 1e-5, "{scale}");
    }
}

#[test]
fn meshes_of_zero_bind_scale_follow_their_joint() {
    for (scale, grown) in [([0., 0., 0.], [2., 2., 2.]), ([1., 0., 1.], [1., 0., 1.])] {
        let mut w = with_normals(&[0., 0., 1.].repeat(4));
        w.nodes = vec![
            format!(
                r#"{{"children":[1],"translation":[1,2,0],"scale":{}}}"#,
                list(&scale)
            ),
            r#"{"mesh":0,"translation":[3,0,0]}"#.into(),
        ];
        let values = [scale, grown].concat();
        let w = animated(w, 0, "scale", &values);
        let bytes = payload(&w.glb()).unwrap();
        let model = decode(&bytes, Limits::STANDARD).unwrap();
        let mesh = &model.meshes()[0];
        let j = joint(
            model.joints()[usize::from(mesh.joint_indices[4][0])]
                .transform
                .floats(),
        );
        let p: Vec<f32> = mesh.positions.floats().collect();
        let local = transform(&j.inverse, [p[3], p[4], p[5], 1.]);
        assert_eq!(p[1], 2., "{scale:?}");
        let world = transform(&tqs(j.translation, j.rotation, grown), local);
        assert!((world[0] - (1. + 4. * grown[0])).abs() <= 1e-5, "{scale:?}");
        assert!((world[1] - 2.).abs() <= 1e-5, "{scale:?}");
        assert_eq!(
            mesh.normals.floats().take(3).collect::<Vec<_>>(),
            [0., 0., 1.]
        );
    }
}

fn matrix_node(m: Matrix) -> Vec<f32> {
    let mut w = Writer::triangle(true);
    let values: Vec<f64> = m.iter().flatten().map(|&v| f64::from(v)).collect();
    w.nodes = vec![format!(r#"{{"mesh":0,"matrix":{}}}"#, list(&values))];
    let bytes = payload(&w.glb()).unwrap();
    let model = decode(&bytes, Limits::STANDARD).unwrap();
    model.meshes()[0].positions.floats().collect()
}

#[test]
fn flattened_matrix_nodes_keep_their_rotation() {
    let q = turned(1.1, [1., 2., 3.]);
    for scale in [[0., 2., 3.], [2., 0., 3.], [2., 3., 0.]] {
        let m = tqs([1., 2., 3.], q, scale);
        let positions = matrix_node(m);
        assert_eq!(positions.len(), 12, "{scale:?}");
        let source = [0., 0., 0., 1., 0., 0., 0., 1., 0., 1., 1., 0.];
        for (got, from) in positions.chunks_exact(3).zip(source.chunks_exact(3)) {
            let want = transform(&m, [from[0], from[1], from[2], 1.]);
            for i in 0..3 {
                assert!((got[i] - want[i]).abs() <= 1e-5, "{scale:?}");
            }
        }
    }
}

#[test]
fn names_are_sanitized() {
    let mut w = Writer::triangle(true);
    w.nodes = vec![r#"{"mesh":0,"name":"a/b\\c\u0001"}"#.into()];
    assert!(payload(&w.glb()).is_ok());
    assert_eq!(sanitize(Some("a/b\\c\u{1}"), "x", 64), "a_b_c_");
    assert_eq!(sanitize(Some(""), "x", 64), "x");
    assert_eq!(sanitize(Some("ééé"), "x", 5), "éé");
}

#[test]
fn data_uri_padding_respects_the_exact_byte_limit() {
    let load = |body: &str, max| {
        super::buffers::load(
            &format!("data:application/octet-stream;base64,{body}"),
            max,
            None,
        )
    };
    assert_eq!(load("QQ==", 1).unwrap(), [0x41]);
    assert_eq!(load("QUI=", 2).unwrap(), [0x41, 0x42]);
    assert!(load("QUI=", 1).is_err());
}

#[test]
fn emission_is_read() {
    let full = srgb(1.);
    let read = |material: &str| {
        let mut w = Writer::triangle(false);
        let uv = w.floats(&[0., 0., 1., 0., 0., 1., 1., 1.], "VEC2");
        w.meshes = vec![format!(
            r#"{{"primitives":[{{"attributes":{{"POSITION":0,"TEXCOORD_0":{uv},"TEXCOORD_1":{uv}}},"mode":5,"material":0}}]}}"#
        )];
        w.materials = vec![material.to_owned()];
        let png = w.view(include_bytes!(
            "../../../Tests/Fixtures/gltf/png/gray-with-alpha.png"
        ));
        w.images = vec![format!(r#"{{"bufferView":{png},"mimeType":"image/png"}}"#)];
        w.textures = vec![
            r#"{"source":0}"#.into(),
            r#"{"source":0,"sampler":1}"#.into(),
        ];
        w.extra = vec![r#""samplers":[{},{"wrapS":33071}]"#.into()];
        let bytes = payload(&w.glb()).unwrap();
        let model = decode(&bytes, Limits::STANDARD).unwrap();
        let m = &model.materials()[0];
        (m.surface, m.texture)
    };
    let surface = |json: &str| read(json).0;
    for none in [
        r#"{"emissiveFactor":[0,0,0]}"#,
        r#"{"emissiveFactor":[1,1,1],"extensions":{"KHR_materials_unlit":{}}}"#,
    ] {
        let s = surface(none);
        assert_eq!(
            (s.emission, s.emission_texture, s.emission_wrap),
            ([0.; 3], -1, 0)
        );
    }
    for red in [
        r#"{"emissiveFactor":[1,0,0]}"#,
        r#"{"emissiveFactor":[0.25,0,0],"extensions":{"KHR_materials_emissive_strength":{"emissiveStrength":4}}}"#,
    ] {
        assert_eq!(surface(red).emission, [full, 0., 0.]);
    }
    let (s, texture) = read(r#"{"emissiveFactor":[1,1,1],"emissiveTexture":{"index":1}}"#);
    assert_eq!(
        (s.emission, s.emission_texture, s.emission_wrap, texture),
        ([full; 3], 0, 1, -1)
    );
}

fn text(value: &Value<'_>) -> String {
    match value {
        Value::Null => "null".into(),
        Value::Bool(b) => b.to_string(),
        Value::Number(n) => format!("{:x}", n.to_bits()),
        Value::Text(t) => format!("\"{}\"", t.escape_unicode()),
        Value::Array(a) => list(&a.iter().map(text).collect::<Vec<_>>()),
        Value::Object(o) => fields(o),
    }
}

fn fields(object: &Object<'_>) -> String {
    let mut all: Vec<_> = object
        .into_iter()
        .map(|(k, v)| format!("{k}:{}", text(v)))
        .collect();
    all.sort();
    format!("{{{}}}", all.join(","))
}

fn read(json: &str) -> String {
    fields(&parse(json.as_bytes(), 48).unwrap())
}

#[test]
fn values_are_those_of_the_document_with_long_decimals_correctly_rounded() {
    let numbers = [
        "0",
        "-0",
        "-0.0",
        "0e0",
        "7",
        "-12",
        "5126",
        "0.1",
        "-1.5E-3",
        "1e22",
        "1E+23",
        "1e-22",
        "9007199254740993",
        "4.9e-324",
        "0.7071067690849304",
        "123456789012345678",
        "-12345678901234567890123",
        "0.12345678901234567891",
        "1.0000000000000000000e2",
        "1.2345678901234e-10",
        "0.12345678901234567891",
    ];
    let bits: [u64; 21] = [
        0,
        0,
        0x8000000000000000,
        0,
        0x401c000000000000,
        0xc028000000000000,
        0x40b4060000000000,
        0x3fb999999999999a,
        0xbf589374bc6a7efa,
        0x4480f0cf064dd592,
        0x44b52d02c7e14af6,
        0x3b5e392010175ee6,
        0x4340000000000000,
        1,
        0x3fe6a09e60000000,
        0x437b69b4ba630f35,
        0xc484ea15b273b38a,
        0x3fbf9add3746f65f,
        0x4059000000000000,
        0x3de0f7bfe5e252af,
        0x3fbf9add3746f65f,
    ];
    let json = format!("{{\"n\":[{}]}}", numbers.join(" , "));
    let object = parse(json.as_bytes(), 48).unwrap();
    let got: Vec<u64> = object
        .get("n")
        .and_then(Value::array)
        .unwrap()
        .iter()
        .map(|v| v.number().unwrap().to_bits())
        .collect();
    assert_eq!(got, bits);
    let strings = [
        ("", ""),
        ("bufferView", "bufferView"),
        (r#"node \"1\""#, "node \"1\""),
        (r"a\\b\/c\b\f\n\r\t", "a\\b/c\u{8}\u{c}\n\r\t"),
        (r"\u0041\u00e9\ud83d\ude00", "Aé😀"),
        ("кость", "кость"),
        ("e\u{301}", "e\u{301}"),
        ("骨", "骨"),
        ("0.12345678901234567890", "0.12345678901234567890"),
    ];
    let members: Vec<_> = strings
        .iter()
        .enumerate()
        .map(|(i, (raw, _))| format!("\"{i}{raw}\" : \"{raw}\""))
        .collect();
    let json = format!("{{{}}}", members.join(","));
    let object = parse(json.as_bytes(), 48).unwrap();
    assert_eq!(object.keys().count(), strings.len());
    for (i, (_, value)) in strings.iter().enumerate() {
        let got = object.get(&format!("{i}{value}")).and_then(Value::string);
        assert_eq!(got, Some(*value), "{i}");
    }
    assert_eq!(read("{}"), "{}");
    assert_eq!(read(" { } "), "{}");
    assert_eq!(
        read("{\"a\":[],\"b\":{},\"c\":[true,false,null]}\r\n\t "),
        "{a:[],b:{},c:[true,false,null]}"
    );
    assert_eq!(
        read(r#"{"a":{"b":[{"c":[[1],[2,[3]]]},{"c":-4}]},"d":"e"}"#),
        r#"{a:{b:[{c:[[3ff0000000000000],[4000000000000000,[4008000000000000]]]},{c:c010000000000000}]},d:"\u{65}"}"#
    );
}

#[test]
fn unusual_documents_get_the_answers_of_swift() {
    let unparsed = Err(Error::Malformed("JSON does not parse".into()));
    let answer = |json: &[u8], depth| parse(json, depth).map(|o| fields(&o));
    for json in [
        "",
        "1",
        "{",
        "{\"a\" 1}",
        "{\"a\":1}x",
        "{\"a\":01}",
        "{\"a\":1.}",
        "{\"a\":.5}",
        "{\"a\":+1}",
        "{\"a\":-}",
        "{\"a\":1e}",
        "{\"a\":1e999}",
        "{\"a\":nul}",
        "{\"a\":\"\\ud800\"}",
        "{\"a\":\"\\udc00\"}",
        "{\"a\":\"\\x\"}",
        "{\"a\":\"\\u12g4\"}",
        "{\"a\":\"\n\"}",
        "{\"a\":\"b",
    ] {
        assert_eq!(answer(json.as_bytes(), 48), unparsed, "{json:?}");
    }
    assert_eq!(
        answer(b"[]", 48),
        Err(Error::Malformed("JSON root is not an object".into()))
    );
    assert_eq!(
        answer(&[0x7b, 0x22, 0xff, 0x22, 0x3a, 0x31, 0x7d], 48),
        unparsed
    );
    for json in ["{\"a\":-4498006.0887684858e326}", "{\"a\":-1e999}"] {
        let expected = if cfg!(target_vendor = "apple") {
            Ok("{a:null}".into())
        } else {
            Err(Error::Malformed("JSON does not parse".into()))
        };
        assert_eq!(answer(json.as_bytes(), 48), expected, "{json:?}");
    }
    let escaped = !cfg!(target_vendor = "apple");
    let (plain, marked) = (r#""\u{62}""#, r#""\u{feff}\u{62}""#);
    for (json, key, value) in [
        ("{\"a\":\"\u{feff}b\"}", "a", plain),
        ("{\"\u{feff}a\":\"b\"}", "a", plain),
        ("{\"a\":\"\u{feff}\u{feff}b\"}", "a", marked),
        ("{\"\u{feff}\u{feff}a\":\"b\"}", "\u{feff}a", plain),
        (
            "{\"a\":\"\\ufeffb\"}",
            "a",
            if escaped { marked } else { plain },
        ),
        (
            "{\"\\ufeffa\":\"b\"}",
            if escaped { "\u{feff}a" } else { "a" },
            plain,
        ),
    ] {
        assert_eq!(
            answer(json.as_bytes(), 48),
            Ok(format!("{{{key}:{value}}}")),
            "{json:?}"
        );
    }
    assert_eq!(
        answer("{\"a\":\"b\u{feff}\"}".as_bytes(), 48),
        Ok(r#"{a:"\u{62}\u{feff}"}"#.into())
    );
    let many = (0..9).map(|i| format!(",\"z{i}\":0")).collect::<String>();
    for rest in ["", many.as_str()] {
        let overwritten = format!("{{\"a\":1e999,\"a\":1{rest}}}");
        assert_eq!(
            answer(overwritten.as_bytes(), 48).is_ok(),
            !cfg!(target_vendor = "apple"),
            "{overwritten}"
        );
        let kept = format!("{{\"a\":1,\"a\":1e999{rest}}}");
        assert_eq!(answer(kept.as_bytes(), 48), unparsed, "{kept}");
    }
    for (json, value) in [
        ("{\"a\":1,}", "3ff0000000000000"),
        ("{\"a\":[1,]}", "[3ff0000000000000]"),
        ("{\"a\":1,\"a\":2}", "4000000000000000"),
    ] {
        let value = if cfg!(target_vendor = "apple") && json.ends_with("2}") {
            "3ff0000000000000"
        } else {
            value
        };
        assert_eq!(
            answer(json.as_bytes(), 48),
            Ok(format!("{{a:{value}}}")),
            "{json:?}"
        );
    }
    assert!(answer(b"{\"a\":[[1]]}", 3).is_ok());
    assert_eq!(
        answer(b"{\"a\":[[1]]}", 2),
        Err(Error::LimitExceeded("JSON nesting is deeper than 2".into()))
    );
    let plain = Writer::triangle(true).document(true);
    let repeated = format!("{{\"extras\":1,\"extras\":1,{}", &plain[1..]);
    assert_eq!(
        payload(repeated.as_bytes()).unwrap(),
        payload(plain.as_bytes()).unwrap()
    );
    assert_eq!(
        encoded_payload(&plain.as_bytes()[..plain.len() - 1], standard(), None),
        Err(Error::Malformed("JSON does not parse".into()))
    );
}

#[test]
fn keys_are_compared_by_their_bytes() {
    let names = [
        "é",
        "e\u{301}",
        "кость",
        "骨",
        "a",
        "b",
        "aa",
        "B",
        "é1",
        "e\u{301}1",
        "\u{212a}",
        "K",
    ];
    for count in [2, 8, 9, names.len()] {
        let members: Vec<_> = names[..count]
            .iter()
            .enumerate()
            .map(|(i, name)| format!("\"{name}\":{i}"))
            .collect();
        let json = format!("{{{}}}", members.join(","));
        let object = parse(json.as_bytes(), 48).unwrap();
        for (i, name) in names.iter().enumerate() {
            let got = object.get(name).and_then(Value::index);
            assert_eq!(got, (i < count).then_some(i), "{count} {name}");
        }
        let repeated = format!("{{{},\"{}\":99}}", members.join(","), names[1]);
        let object = parse(repeated.as_bytes(), 48).unwrap();
        assert_eq!(object.keys().count(), count);
        let kept = if cfg!(target_vendor = "apple") { 1 } else { 99 };
        assert_eq!(object.get(names[1]).and_then(Value::index), Some(kept));
    }
}

#[test]
fn nesting_stops_at_128_levels_even_when_more_are_allowed() {
    let nested = |levels: usize| {
        format!(
            "{{\"asset\":1,\"extras\":{}{}}}",
            "[".repeat(levels - 1),
            "]".repeat(levels - 1)
        )
    };
    let answer = |json: String, depth| parse(json.as_bytes(), depth).map(|o| o.keys().count());
    let unparsed = Err(Error::Malformed("JSON does not parse".into()));
    assert_eq!(answer(nested(128), 1000), Ok(2));
    assert_eq!(answer(nested(129), 1000), unparsed);
    assert_eq!(answer(nested(601), 1000), unparsed);
    assert_eq!(
        answer(nested(61), 48),
        Err(Error::LimitExceeded(
            "JSON nesting is deeper than 48".into()
        ))
    );
}
