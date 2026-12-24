use std::array::from_fn;

pub(super) const SIDE: usize = 32;

pub(super) type Row = [u8; SIDE];

pub(super) const DC: u8 = 0;
pub(super) const TRUE_MOTION: u8 = 1;
pub(super) const VERTICAL: u8 = 2;
pub(super) const HORIZONTAL: u8 = 3;
pub(super) const DOWN_LEFT: u8 = 4;
pub(super) const DOWN_RIGHT: u8 = 5;
pub(super) const VERTICAL_RIGHT: u8 = 6;
pub(super) const VERTICAL_LEFT: u8 = 7;
pub(super) const HORIZONTAL_DOWN: u8 = 8;
pub(super) const HORIZONTAL_UP: u8 = 9;

const SLOPES: [[usize; 16]; 8] = [
    [5, 6, 7, 8, 5, 6, 7, 8, 5, 6, 7, 8, 5, 6, 7, 8],
    [3, 3, 3, 3, 2, 2, 2, 2, 1, 1, 1, 1, 0, 0, 0, 0],
    [6, 7, 8, 9, 7, 8, 9, 10, 8, 9, 10, 11, 9, 10, 11, 12],
    [4, 5, 6, 7, 3, 4, 5, 6, 2, 3, 4, 5, 1, 2, 3, 4],
    [21, 22, 23, 24, 4, 5, 6, 7, 3, 21, 22, 23, 2, 4, 5, 6],
    [22, 23, 24, 25, 6, 7, 8, 9, 23, 24, 25, 10, 7, 8, 9, 11],
    [20, 4, 5, 6, 19, 3, 20, 4, 18, 2, 19, 3, 17, 1, 18, 2],
    [19, 2, 18, 1, 18, 1, 17, 0, 17, 0, 16, 16, 16, 16, 16, 16],
];

fn true_motion(row: &mut [u8], above: &[u8], change: i16) {
    for (pixel, above) in row.iter_mut().zip(above) {
        *pixel = (i16::from(*above) + change).clamp(0, 255) as u8;
    }
}

pub(super) fn predict<const N: usize>(
    rows: &mut [Row],
    at: usize,
    mode: u8,
    [has_above, has_left]: [bool; 2],
) {
    let Some((first, rows)) = rows.split_first_mut() else {
        return;
    };
    let above: [u8; N] = from_fn(|x| first[at + 1 + x]);
    let corner = i16::from(first[at]);
    let rows = &mut rows[..N];
    let level = if mode == DC {
        let across = above.iter().map(|above| u32::from(*above)).sum::<u32>();
        let down = rows.iter().map(|row| u32::from(row[at])).sum::<u32>();
        let count = N as u32;
        match (has_above, has_left) {
            (true, true) => (across + down + count) / (count * 2),
            (true, false) => (across + count / 2) / count,
            (false, true) => (down + count / 2) / count,
            (false, false) => 128,
        }
    } else {
        0
    };
    for row in rows {
        let left = row[at];
        let row = &mut row[at + 1..][..N];
        match mode {
            DC => row.fill(level as u8),
            TRUE_MOTION => true_motion(row, &above, i16::from(left) - corner),
            VERTICAL => row.copy_from_slice(&above),
            _ => row.fill(left),
        }
    }
}

pub(super) fn predict_block(rows: &mut [Row; 5], at: usize, mode: u8) {
    let [above, rows @ ..] = rows;
    let lefts = rows.each_ref().map(|row| row[at]);
    let above: [u8; 9] = from_fn(|x| above[at + x]);
    let pixels: [[u8; 4]; 4] = match mode {
        DC => {
            let across = above[1..5].iter().map(|above| u32::from(*above));
            let down = lefts.iter().map(|left| u32::from(*left));
            let level = (across.chain(down).sum::<u32>() + 4) / 8;
            [[level as u8; 4]; 4]
        }
        TRUE_MOTION => lefts.map(|left| {
            let mut row = [0; 4];
            let change = i16::from(left) - i16::from(above[0]);
            true_motion(&mut row, &above[1..5], change);
            row
        }),
        _ => {
            let mut edge = [0; 18];
            edge[1..5].copy_from_slice(&[lefts[3], lefts[2], lefts[1], lefts[0]]);
            edge[5..14].copy_from_slice(&above);
            (edge[0], edge[14]) = (lefts[3], above[8]);
            let edge = edge.map(u16::from);
            let mut means = [0; 32];
            for (at, mean) in means[..16].iter_mut().enumerate() {
                *mean = ((edge[at] + 2 * edge[at + 1] + edge[at + 2] + 2) / 4) as u8;
            }
            for (at, mean) in means[16..].iter_mut().enumerate() {
                *mean = edge[at].midpoint(edge[at + 1] + 1) as u8;
            }
            let slopes = &SLOPES[usize::from(mode - VERTICAL) & 7];
            from_fn(|y| from_fn(|x| means[slopes[y * 4 + x] & 31]))
        }
    };
    for (row, pixels) in rows.iter_mut().zip(&pixels) {
        row[at + 1..][..4].copy_from_slice(pixels);
    }
}

type Half = [i16; 8];

fn transform([above, below]: [Half; 2], round: i16) -> [Half; 2] {
    let large = |value: i16| value + ((i32::from(value) * 20_091) >> 16) as i16;
    let small = |value: i16| value + ((i32::from(value) * -30_068) >> 16) as i16;
    let larger = [above.map(large), below.map(large)];
    let smaller = [above.map(small), below.map(small)];
    let (mut even, mut odd) = ([0; 8], [0; 8]);
    for at in 0..4 {
        even[at] = above[at] + below[at] + round;
        even[at + 4] = above[at] - below[at] + round;
        odd[at] = larger[0][at + 4] + smaller[1][at + 4];
        odd[at + 4] = smaller[0][at + 4] - larger[1][at + 4];
    }
    let mut out = [[0; 8]; 2];
    for at in 0..8 {
        out[0][at] = even[at] + odd[at];
    }
    for at in 0..4 {
        out[1][at] = even[at + 4] - odd[at + 4];
        out[1][at + 4] = even[at] - odd[at];
    }
    out
}

fn turn(mut halves: [Half; 2]) -> [Half; 2] {
    for _ in 0..2 {
        let [one, other] = halves;
        let pairs = halves.as_flattened_mut().as_chunks_mut::<2>().0;
        for ((pair, one), other) in pairs.iter_mut().zip(one).zip(other) {
            *pair = [one, other];
        }
    }
    halves
}

pub(super) fn add_block(rows: &mut [Row; 4], at: usize, block: &[i16; 16]) {
    let [above, below] = block.as_chunks::<8>().0 else {
        return;
    };
    let change = turn(transform(turn(transform([*above, *below], 0)), 4));
    let changes = change.as_flattened().as_chunks::<4>().0;
    for (row, change) in rows.iter_mut().zip(changes) {
        for (pixel, change) in row[at..][..4].iter_mut().zip(change) {
            *pixel = (i16::from(*pixel) + (change >> 3)).clamp(0, 255) as u8;
        }
    }
}

pub(super) fn add_level(rows: &mut [Row; 4], at: usize, level: i16) {
    let change = (level + 4) >> 3;
    for row in rows {
        for pixel in &mut row[at..][..4] {
            *pixel = (i16::from(*pixel) + change).clamp(0, 255) as u8;
        }
    }
}

pub(super) fn spread(block: &[i16; 16]) -> [i32; 16] {
    let mut sums = [0; 16];
    for at in 0..4 {
        let [a, b, c, d] = from_fn(|row| i32::from(block[row * 4 + at]));
        sums[at] = a + d + b + c;
        sums[4 + at] = a - d + b - c;
        sums[8 + at] = a + d - b - c;
        sums[12 + at] = a - d - b + c;
    }
    for row in sums.as_chunks_mut::<4>().0 {
        let [a, b, c, d] = *row;
        *row = [
            (a + d + b + c + 3) >> 3,
            (a - d + b - c + 3) >> 3,
            (a + d - b - c + 3) >> 3,
            (a - d - b + c + 3) >> 3,
        ];
    }
    sums
}
