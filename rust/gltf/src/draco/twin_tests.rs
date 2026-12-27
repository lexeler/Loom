use super::*;
use crate::testing::{Writer, payload, standard};
use crate::{encoded_payload, read_buffers};
use loom_wire_bytes::decode_base64;

const NAME: &str = "KHR_draco_mesh_compression";

#[derive(Clone)]
struct Sample {
    name: &'static str,
    faces: usize,
    points: usize,
    checksum: u32,
    bytes: Vec<u8>,
}

fn samples() -> Vec<Sample> {
    let samples: Vec<_> = include_str!("../../tests/fixtures/draco.txt")
        .lines()
        .map(|line| {
            let field = |key: &str| {
                let rest = line.split_once(key).unwrap().1;
                rest.split([',', '"']).next().unwrap()
            };
            Sample {
                name: field("name: \""),
                faces: field("faces: ").parse().unwrap(),
                points: field("points: ").parse().unwrap(),
                checksum: u32::from_str_radix(field("checksum: 0x"), 16).unwrap(),
                bytes: decode_base64(field("draco: \"").as_bytes()).unwrap(),
            }
        })
        .collect();
    assert_eq!(samples.len(), 14);
    samples
}

fn sample(name: &str) -> Sample {
    samples().into_iter().find(|s| s.name == name).unwrap()
}

fn mesh(s: &Sample) -> Mesh {
    Mesh::decode(&s.bytes, s.faces, s.points, 1 << 16).unwrap()
}

fn accessor(component: usize, count: usize, kind: &str) -> Accessor {
    let json = format!(
        r#"{{"asset":{{"version":"2.0"}},"accessors":[{{"componentType":{component},"count":{count},"type":"{kind}"}}]}}"#
    );
    read_buffers(json.as_bytes(), standard(), None)
        .unwrap()
        .accessors()[0]
}

fn checksum(mesh: &Mesh) -> u32 {
    let mut bytes: Vec<u8> = mesh.indices.iter().flat_map(|i| i.to_le_bytes()).collect();
    for attribute in &mesh.attributes {
        let n = attribute.item.n;
        for &entry in attribute.entries.iter() {
            for i in entry as usize * n..(entry as usize + 1) * n {
                bytes.extend(match &attribute.values {
                    Values::Float(v) => v[i].to_le_bytes(),
                    Values::Int(v) => v[i].to_le_bytes(),
                });
            }
        }
    }
    loom_wire_bytes::crc32(&bytes)
}

struct File {
    writer: Writer,
    attributes: Vec<String>,
    extension: Option<String>,
    targets: String,
}

impl File {
    fn new(s: &Sample, compressed: bool) -> Self {
        let mesh = mesh(s);
        let mut writer = Writer::default();
        let mut attributes = Vec::new();
        let mut ids = Vec::new();
        let last = mesh.attributes.iter().map(|a| a.item.id).max();
        for attribute in &mesh.attributes {
            let (kind, components) = if attribute.item.n == 2 {
                ("VEC2", 2)
            } else {
                ("VEC3", 3)
            };
            let name = if Some(attribute.item.id) == last {
                "POSITION"
            } else if components == 2 {
                "TEXCOORD_0"
            } else {
                "NORMAL"
            };
            let data = mesh
                .data(Some(attribute.item.id), accessor(5126, s.points, kind))
                .unwrap();
            let values: Vec<f32> = data[..s.points * components * 4]
                .as_chunks::<4>()
                .0
                .iter()
                .map(|b| f32::from_le_bytes(*b))
                .collect();
            let index = writer.floats(&values, kind);
            attributes.push(format!(r#""{name}":{index}"#));
            ids.push(format!(r#""{name}":{}"#, attribute.item.id));
        }
        let indices: Vec<u16> = mesh.indices.iter().map(|&i| i as u16).collect();
        let indices = writer.shorts(&indices);
        let extension = compressed.then(|| {
            let view = writer.view(&s.bytes);
            format!(
                r#"{{"bufferView":{view},"attributes":{{{}}}}}"#,
                ids.join(",")
            )
        });
        attributes.push(format!("#{indices}"));
        Self {
            writer,
            attributes,
            extension,
            targets: String::new(),
        }
    }

    fn compressed(s: &Sample) -> Self {
        let mut file = Self::new(s, true);
        for a in &mut file.writer.accessors {
            a.view = None;
        }
        file
    }

    fn data(mut self, required: bool) -> Vec<u8> {
        let indices = self.attributes.pop().unwrap();
        let extension = self.extension.as_ref().map_or(String::new(), |e| {
            format!(r#","extensions":{{"{NAME}":{e}}}"#)
        });
        self.writer.meshes = vec![format!(
            r#"{{"primitives":[{{"attributes":{{{}}},"indices":{}{extension}{}}}]{}}}"#,
            self.attributes.join(","),
            &indices[1..],
            self.targets,
            if self.targets.is_empty() {
                ""
            } else {
                r#","weights":[1]"#
            }
        )];
        self.writer.nodes = vec![r#"{"mesh":0}"#.into()];
        self.writer.scene_nodes = vec![0];
        if required && self.extension.is_some() {
            self.writer.extra = vec![format!(r#""extensionsRequired":["{NAME}"]"#)];
        }
        self.writer.document(true).into_bytes()
    }
}

#[test]
fn large_numbers_keep_their_sign() {
    let numbers = [255, 255, 255, 255, 0, 0, 0, 128, 7, 0, 0, 0];
    let decode = |kind: u8, component: usize| {
        let mut bytes = b"DRACO".to_vec();
        bytes.extend([
            2, 2, 1, 0, 0, 0, 1, 3, 1, 0, 1, 2, 1, 1, 4, kind, 1, 0, 0, 0,
        ]);
        bytes.extend(numbers);
        Mesh::decode(&bytes, 1, 3, 16)
            .unwrap()
            .data(Some(0), accessor(component, 3, "SCALAR"))
    };
    let floats = |values: [f32; 3]| {
        values
            .iter()
            .flat_map(|v| v.to_le_bytes())
            .collect::<Vec<_>>()
    };
    assert_eq!(decode(6, 5125).unwrap(), numbers);
    assert!(decode(5, 5125).is_err());
    assert_eq!(
        decode(6, 5126).unwrap(),
        floats([4_294_967_295., 2_147_483_648., 7.])
    );
    assert_eq!(decode(5, 5126).unwrap(), floats([-1., -2_147_483_648., 7.]));
}

#[test]
fn whole_numbers_fill_the_accessor_type_or_are_refused() {
    let types = [
        (5120, 1, -128i64, 127i64),
        (5121, 1, 0, 255),
        (5122, 2, -32_768, 32_767),
        (5123, 2, 0, 65_535),
        (5125, 4, 0, 4_294_967_295),
    ];
    let (mut written, mut refused) = (0, 0);
    for s in samples() {
        let mesh = mesh(&s);
        for attribute in &mesh.attributes {
            let Values::Int(stored) = &attribute.values else {
                continue;
            };
            let n = attribute.item.n;
            let kind = ["SCALAR", "VEC2", "VEC3", "VEC4"][n - 1];
            let unsigned = attribute.item.format % 2 == 0;
            let values: Vec<i64> = attribute
                .entries
                .iter()
                .flat_map(|&e| &stored[e as usize * n..(e as usize + 1) * n])
                .map(|&v| {
                    if unsigned {
                        i64::from(v as u32)
                    } else {
                        i64::from(v)
                    }
                })
                .collect();
            for (component, size, low, high) in types {
                let result =
                    mesh.data(Some(attribute.item.id), accessor(component, s.points, kind));
                if values.iter().all(|v| (low..=high).contains(v)) {
                    let bytes: Vec<u8> = values
                        .iter()
                        .flat_map(|v| v.to_le_bytes().into_iter().take(size))
                        .collect();
                    assert_eq!(result.unwrap(), bytes, "{} {component}", s.name);
                    written += 1;
                } else {
                    assert!(result.is_err(), "{} {component}", s.name);
                    refused += 1;
                }
            }
        }
    }
    assert!(written > 0 && refused > 0);
}

#[test]
fn extreme_positions_wrap_like_the_reference() {
    let s = sample("extremes");
    assert_eq!(s.checksum, 0x04B9_4FFE);
    let mesh = mesh(&s);
    let values = mesh
        .attributes
        .iter()
        .find(|a| a.item.n == 2)
        .map(|a| match &a.values {
            Values::Float(v) => v,
            Values::Int(_) => panic!("no texture coordinates"),
        })
        .unwrap();
    assert_eq!(values.len(), 6);
    assert!(values.contains(&-0.38431376));
    assert_eq!(checksum(&mesh), s.checksum);
}

#[test]
fn a_compressed_model_gives_the_payload_of_the_plain_one() {
    for name in ["strip", "tube", "torus", "holes", "seams", "valence"] {
        let s = sample(name);
        let plain = payload(&File::new(&s, false).data(false)).unwrap();
        assert_eq!(
            payload(&File::compressed(&s).data(true)).unwrap(),
            plain,
            "{name}"
        );
        assert_eq!(
            payload(&File::compressed(&s).data(false)).unwrap(),
            plain,
            "{name}"
        );
    }
}

#[test]
fn an_attribute_outside_the_compressed_mesh_is_read_as_before() {
    let s = sample("strip");
    let shifted = |mut file: File, compressed: bool| {
        let values: Vec<f32> = (0..s.points * 3).map(|i| i as f32 * 0.01).collect();
        let shift = file.writer.floats(&values, "VEC3");
        file.targets = format!(r#","targets":[{{"POSITION":{shift}}}]"#);
        payload(&file.data(compressed)).unwrap()
    };
    assert_eq!(
        shifted(File::compressed(&s), true),
        shifted(File::new(&s, false), false)
    );
}

fn check_the_copy_is_read(replace: impl FnOnce(&mut File, &Sample) -> String) {
    let s = sample("strip");
    let plain = payload(&File::new(&s, false).data(false)).unwrap();
    let mut file = File::new(&s, true);
    file.extension = Some(replace(&mut file, &s));
    assert_eq!(payload(&file.data(false)).unwrap(), plain);
}

fn with_view(file: &File, view: usize) -> String {
    let old = file.extension.as_ref().unwrap();
    let rest = &old[old.find(",\"attributes\"").unwrap()..];
    format!(r#"{{"bufferView":{view}{rest}"#)
}

fn with_bytes(file: &mut File, bytes: &[u8]) -> String {
    let view = file.writer.view(bytes);
    with_view(file, view)
}

#[test]
fn an_optional_damaged_mesh_leaves_the_copy() {
    check_the_copy_is_read(|file, s| {
        let damaged: Vec<u8> = s.bytes.iter().map(|b| b ^ 0x55).collect();
        with_bytes(file, &damaged)
    });
    check_the_copy_is_read(|file, s| with_bytes(file, &s.bytes[..40]));
}

#[test]
fn an_optional_missing_mesh_leaves_the_copy() {
    check_the_copy_is_read(|file, _| {
        let old = file.extension.as_ref().unwrap();
        format!("{{{}", &old[old.find("\"attributes\"").unwrap()..])
    });
    check_the_copy_is_read(|file, _| with_view(file, 999));
    check_the_copy_is_read(|_, _| "{}".into());
}

#[test]
fn an_optional_unknown_mesh_leaves_the_copy() {
    for (index, value) in [(5, 3), (7, 0), (8, 9)] {
        check_the_copy_is_read(|file, s| {
            let mut bytes = s.bytes.clone();
            bytes[index] = value;
            with_bytes(file, &bytes)
        });
    }
    check_the_copy_is_read(|_, _| r#""unknown""#.into());
    check_the_copy_is_read(|file, _| {
        let old = file.extension.as_ref().unwrap();
        let start = old.find(",\"attributes\"").unwrap();
        format!(r#"{},"attributes":{{"POSITION":"first"}}}}"#, &old[..start])
    });
}

#[test]
fn accessors_that_disagree_with_the_mesh_are_refused() {
    let s = sample("strip");
    for (count, component) in [(s.points + 1, 5126), (s.points, 5123)] {
        let mut file = File::compressed(&s);
        file.writer.accessors[0].count = count;
        file.writer.accessors[0].component = component;
        assert!(
            encoded_payload(&file.data(true), standard(), None).is_err(),
            "{count} {component}"
        );
    }
    assert!(Mesh::decode(&s.bytes, s.faces + 1, s.points, 1 << 16).is_err());
    assert!(matches!(
        Mesh::decode(&s.bytes, s.faces, s.points, s.points),
        Err(LimitExceeded(_))
    ));
}

#[test]
fn other_bitstreams_and_point_clouds_are_unsupported() {
    let s = sample("strip");
    for (index, value) in [(5, 1), (6, 1), (7, 0)] {
        let mut bytes = s.bytes.clone();
        bytes[index] = value;
        assert!(matches!(
            Mesh::decode(&bytes, s.faces, s.points, 1 << 16),
            Err(Unsupported(_))
        ));
    }
}

#[test]
fn damaged_files_end_in_an_error_on_a_small_stack() {
    let check = || {
        for s in samples() {
            let decode = |bytes: &[u8]| Mesh::decode(bytes, s.faces, s.points, 1 << 16);
            let size = s.bytes.len();
            for length in (0..size - 8).step_by((size / 100).max(1)) {
                assert!(decode(&s.bytes[..length]).is_err(), "{} {length}", s.name);
            }
            let mut state = 1u32;
            for _ in 0..150 {
                let mut damaged = s.bytes.clone();
                for _ in 0..3 {
                    state = state.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
                    damaged[(state >> 8) as usize % size] = (state >> 24) as u8;
                }
                let Ok(mesh) = decode(&damaged) else { continue };
                assert_eq!(mesh.indices.len(), s.faces * 3, "{}", s.name);
                assert!(
                    mesh.indices.iter().all(|&i| (i as usize) < s.points),
                    "{}",
                    s.name
                );
            }
        }
    };
    std::thread::Builder::new()
        .stack_size(2 << 20)
        .spawn(check)
        .unwrap()
        .join()
        .unwrap();
}

#[test]
fn positions_stored_as_normals_cannot_predict_texture_coordinates() {
    let s = sample("extremes");
    let mut bytes = s.bytes.clone();
    bytes[38] = 3;
    bytes.drain(67..79);
    assert!(matches!(
        Mesh::decode(&bytes, s.faces, s.points, 1 << 16),
        Err(Malformed(_))
    ));
}

#[test]
fn a_hundred_thousand_nested_metadata_levels_are_refused() {
    let mut bytes = b"DRACO\x02\x02\x01\x01\0\x80\0".to_vec();
    for _ in 0..100_000 {
        bytes.extend([0, 1, 0]);
    }
    assert!(matches!(
        Mesh::decode(&bytes, 1, 3, 16),
        Err(LimitExceeded(_))
    ));
}
