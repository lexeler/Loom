use super::meshopt::decode;
use super::testing::{base64, payload, standard};
use super::{Error, read_buffers};
use loom_wire_bytes::{crc32, decode_base64};

const POSITIONS: &[u8] = b"oAAAAT8AAAD///8BPwAAAH59fgAAAQwAAAD/AQwAAAB+AAAAAQMAAAB+AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=";
const TRIANGLES: &[u8] = b"4fAQAHaHVmd4qYZliWiYAWkAAA==";

struct Sample {
    name: &'static str,
    count: usize,
    stride: usize,
    mode: String,
    filter: String,
    checksum: u32,
    data: Vec<u8>,
}

impl Sample {
    fn decode(&self, data: &[u8]) -> Option<Vec<u8>> {
        decode(data, &self.mode, &self.filter, self.count, self.stride)
    }
}

fn samples() -> Vec<Sample> {
    let samples: Vec<_> = include_str!("../tests/fixtures/meshopt.txt")
        .lines()
        .map(|line| {
            let field = |key: &str| {
                let rest = line.split_once(key).unwrap().1;
                rest.split([',', '"']).next().unwrap()
            };
            Sample {
                name: field("name: \""),
                count: field("count: ").parse().unwrap(),
                stride: field("stride: ").parse().unwrap(),
                mode: field("mode: .").to_uppercase(),
                filter: field("filter: .").to_uppercase(),
                checksum: u32::from_str_radix(field("checksum: 0x"), 16).unwrap(),
                data: decode_base64(field("data: \"").as_bytes()).unwrap(),
            }
        })
        .collect();
    assert_eq!(samples.len(), 17);
    samples
}

#[test]
fn reads_the_same_bytes_as_meshoptimizer() {
    for s in samples() {
        let out = s.decode(&s.data).expect(s.name);
        assert_eq!(out.len(), s.count * s.stride, "{}", s.name);
        assert_eq!(crc32(&out), s.checksum, "{}", s.name);
    }
}

#[test]
fn cut_and_extended_streams_are_refused() {
    for s in samples() {
        for length in 0..s.data.len() {
            assert!(s.decode(&s.data[..length]).is_none(), "{} {length}", s.name);
        }
        let mut longer = s.data.clone();
        longer.push(0);
        assert!(s.decode(&longer).is_none(), "{}", s.name);
    }
}

#[test]
fn damaged_streams_do_not_crash() {
    let mut state = 0x9E37_79B9_7F4A_7C15u64;
    let mut next = |limit: usize| {
        state ^= state << 13;
        state ^= state >> 7;
        state ^= state << 17;
        (state % limit as u64) as usize
    };
    for s in samples() {
        for _ in 0..400 {
            let mut damaged = s.data.clone();
            for _ in 0..=next(4) {
                let place = next(s.data.len());
                damaged[place] = next(256) as u8;
            }
            if let Some(out) = s.decode(&damaged) {
                assert_eq!(out.len(), s.count * s.stride, "{}", s.name);
            }
        }
    }
}

#[test]
fn edges_and_vertices_not_written_are_refused() {
    let read = |code: u8| {
        let mut data = vec![0xE1, code, 0, 0x10];
        data.resize(18, 0);
        decode(&data, "TRIANGLES", "NONE", 3, 4)
    };
    assert_eq!(read(0xF0), Some(vec![0, 0, 0, 0, 1, 0, 0, 0, 2, 0, 0, 0]));
    assert!(read(0x00).is_none());
    assert!(read(0xF1).is_none());
}

#[test]
fn layouts_outside_the_format_are_refused() {
    let valid = |count: usize, stride: usize, mode: &str, filter: &str| {
        let length = count * stride;
        let json = format!(
            r#"{{"asset":{{"version":"2.0"}},"extensionsRequired":["EXT_meshopt_compression"],"buffers":[{{"byteLength":8192,"uri":"data:application/octet-stream;base64,{}"}},{{"byteLength":8192}}],"bufferViews":[{{"buffer":1,"byteLength":{length},"extensions":{{"EXT_meshopt_compression":{{"buffer":0,"byteLength":8,"count":{count},"byteStride":{stride},"mode":"{mode}","filter":"{filter}"}}}}}}]}}"#,
            base64(&[0; 8192])
        );
        match read_buffers(json.as_bytes(), standard(), None) {
            Ok(_) => true,
            Err(Error::Malformed(text)) if text == "bufferView 0 compressed data is damaged" => {
                true
            }
            Err(Error::Malformed(text))
                if text == "bufferView 0 compression is invalid"
                    || text == "bufferView 0 has no byteLength" =>
            {
                false
            }
            Err(error) => panic!("{error:?}"),
        }
    };
    assert!(valid(1, 256, "ATTRIBUTES", "NONE"));
    assert!(valid(3, 2, "TRIANGLES", "NONE"));
    assert!(valid(1, 12, "ATTRIBUTES", "EXPONENTIAL"));
    for (count, stride, mode, filter) in [
        (0, 4, "ATTRIBUTES", "NONE"),
        (1, 260, "ATTRIBUTES", "NONE"),
        (1, 6, "ATTRIBUTES", "NONE"),
        (4, 2, "TRIANGLES", "NONE"),
        (3, 1, "INDICES", "NONE"),
        (3, 4, "INDICES", "EXPONENTIAL"),
        (1, 12, "ATTRIBUTES", "OCTAHEDRAL"),
        (1, 4, "ATTRIBUTES", "QUATERNION"),
        (1, 16, "ATTRIBUTES", "COLOR"),
    ] {
        assert!(
            !valid(count, stride, mode, filter),
            "{count} {stride} {mode} {filter}"
        );
    }
}

fn copy_uri() -> String {
    let floats = [0f32, 0., 0., 1., 0., 0., 0., 1., 0., 1., 1., 0.5];
    let mut data: Vec<u8> = floats.iter().flat_map(|v| v.to_le_bytes()).collect();
    data.extend([0u16, 1, 2, 2, 1, 3].iter().flat_map(|v| v.to_le_bytes()));
    format!("data:application/octet-stream;base64,{}", base64(&data))
}

fn quad(buffers: &str, views: &str, extensions: &str) -> Vec<u8> {
    format!(
        r#"{{"asset":{{"version":"2.0"}},{extensions}"buffers":[{buffers}],"bufferViews":[{views}],"accessors":[{{"bufferView":0,"componentType":5126,"count":4,"type":"VEC3","min":[0,0,0],"max":[1,1,0.5]}},{{"bufferView":1,"componentType":5123,"count":6,"type":"SCALAR"}}],"meshes":[{{"primitives":[{{"attributes":{{"POSITION":0}},"indices":1}}]}}],"nodes":[{{"mesh":0}}],"scenes":[{{"nodes":[0]}}],"scene":0}}"#
    )
    .into_bytes()
}

#[test]
fn compressed_models_give_the_payload_of_plain_ones() {
    let plain = quad(
        &format!(r#"{{"byteLength":60,"uri":"{}"}}"#, copy_uri()),
        r#"{"buffer":0,"byteLength":48},{"buffer":0,"byteOffset":48,"byteLength":12}"#,
        "",
    );
    let plain = payload(&plain).unwrap();
    let positions = decode_base64(POSITIONS).unwrap();
    let triangles = decode_base64(TRIANGLES).unwrap();
    let packed = [&positions[..], &triangles].concat();
    for name in ["KHR_meshopt_compression", "EXT_meshopt_compression"] {
        let view = |from: usize, len: usize, count: usize, stride: usize, mode: &str, at: usize| {
            format!(
                r#"{{"buffer":1,"byteOffset":{at},"byteLength":{},"extensions":{{"{name}":{{"buffer":0,"byteOffset":{from},"byteLength":{len},"count":{count},"byteStride":{stride},"mode":"{mode}"}}}}}}"#,
                count * stride
            )
        };
        let views = format!(
            "{},{}",
            view(0, positions.len(), 4, 12, "ATTRIBUTES", 0),
            view(positions.len(), triangles.len(), 6, 2, "TRIANGLES", 48)
        );
        let first = format!(
            r#"{{"byteLength":{},"uri":"data:application/octet-stream;base64,{}"}}"#,
            packed.len(),
            base64(&packed)
        );
        let extensions = format!(r#""extensionsUsed":["{name}"],"extensionsRequired":["{name}"],"#);
        for second in [
            r#"{"byteLength":60}"#.to_owned(),
            format!(
                r#"{{"byteLength":60,"uri":"copy.bin","extensions":{{"{name}":{{"fallback":true}}}}}}"#
            ),
        ] {
            let json = quad(&format!("{first},{second}"), &views, &extensions);
            assert_eq!(payload(&json).unwrap(), plain, "{name} {second}");
        }
    }
}
