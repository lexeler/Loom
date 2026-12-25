const LONGEST: usize = 15;
const ROOT: usize = 8;
const GOES_ON: u32 = 0x80;
const LENGTHS: [usize; 19] = [
    17, 18, 0, 1, 2, 3, 4, 5, 16, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15,
];

#[derive(Clone, Copy)]
pub(super) struct Bits<'a> {
    data: &'a [u8],
    value: u64,
    count: u32,
    missing: usize,
}

impl<'a> Bits<'a> {
    pub(super) fn new(data: &'a [u8]) -> Self {
        Self {
            data,
            value: 0,
            count: 0,
            missing: 0,
        }
    }

    pub(super) fn all_there(&self) -> Option<()> {
        (self.count as usize >= self.missing).then_some(())
    }

    #[inline(always)]
    pub(super) fn fill(&mut self) -> Option<()> {
        let Some(next) = self.data.first_chunk() else {
            self.fill_from_the_end();
            return self.all_there();
        };
        self.value |= u64::from_le_bytes(*next) << (self.count & 63);
        self.data = &self.data[((63 - self.count) / 8) as usize..];
        self.count |= 56;
        Some(())
    }

    #[cold]
    fn fill_from_the_end(&mut self) {
        while self.count < 56 {
            if let Some((next, rest)) = self.data.split_first() {
                self.value |= u64::from(*next) << self.count;
                self.data = rest;
            } else {
                self.missing += 8;
            }
            self.count += 8;
        }
    }

    #[inline(always)]
    fn skip(&mut self, count: u32) {
        self.value >>= count & 63;
        self.count -= count;
    }

    #[inline(always)]
    pub(super) fn number(&mut self, count: u32) -> u32 {
        self.fill_below(count);
        let number = self.value as u32 & ((1 << count) - 1);
        self.skip(count);
        number
    }

    #[inline(always)]
    pub(super) fn fill_below(&mut self, count: u32) {
        if self.count < count {
            self.fill();
        }
    }

    pub(super) fn flag(&mut self) -> bool {
        self.number(1) == 1
    }

    #[inline(always)]
    pub(super) fn amount(&mut self, prefix: u32) -> usize {
        if prefix < 4 {
            return prefix as usize + 1;
        }
        let more = (prefix - 2) >> 1;
        ((2 + (prefix & 1)) << more) as usize + self.number(more) as usize + 1
    }
}

pub(super) struct Code {
    root: [u32; 1 << ROOT],
    more: Vec<u32>,
    only: Option<u32>,
}

impl Code {
    pub(super) fn read(bits: &mut Bits, symbols: usize) -> Option<Self> {
        if bits.flag() {
            let is_pair = bits.flag();
            let width = if bits.flag() { 8 } else { 1 };
            let first = bits.number(width);
            let second = if is_pair { bits.number(8) } else { first };
            let is_known = (first.max(second) as usize) < symbols;
            return is_known.then(|| Self::pair(first.min(second), first.max(second), is_pair));
        }
        let mut lengths = [0; 19];
        for place in &LENGTHS[..4 + bits.number(4) as usize] {
            lengths[*place] = bits.number(3) as u8;
        }
        let code = Self::new(&lengths)?;
        let mut left = symbols;
        if bits.flag() {
            let width = 2 + 2 * bits.number(3);
            left = 2 + bits.number(width) as usize;
            if left > symbols {
                return None;
            }
        }
        let mut lengths = vec![0; symbols];
        let (mut at, mut last) = (0, 8);
        while at < symbols && left > 0 {
            left -= 1;
            bits.fill()?;
            let length = code.symbol(bits) as u8;
            let (count, length) = match length {
                0 => (1, 0),
                1..16 => {
                    last = length;
                    (1, length)
                }
                16 => (3 + bits.number(2), last),
                17 => (3 + bits.number(3), 0),
                _ => (11 + bits.number(7), 0),
            };
            lengths.get_mut(at..at + count as usize)?.fill(length);
            at += count as usize;
        }
        Self::new(&lengths)
    }

    fn pair(first: u32, second: u32, is_pair: bool) -> Self {
        let length = u32::from(is_pair);
        let entries = [first << 8 | length, second << 8 | length];
        Self {
            root: std::array::from_fn(|at| entries[at & 1]),
            more: Vec::new(),
            only: (!is_pair).then_some(first),
        }
    }

    fn new(lengths: &[u8]) -> Option<Self> {
        let mut counts = [0_usize; LONGEST + 1];
        for length in lengths {
            counts[usize::from(*length)] += 1;
        }
        if counts[0] + 1 == lengths.len() {
            let only = lengths.iter().position(|length| *length > 0)?;
            return Some(Self::pair(only as u32, only as u32, false));
        }
        counts[0] = 0;
        let used: usize = (1..=LONGEST)
            .map(|length| counts[length] << (LONGEST - length))
            .sum();
        if used != 1 << LONGEST {
            return None;
        }
        let mut places = [0; LONGEST + 1];
        for length in 1..LONGEST {
            places[length + 1] = places[length] + counts[length];
        }
        let mut sorted = [0_u16; 2328];
        for (symbol, length) in lengths
            .iter()
            .enumerate()
            .filter(|(_, length)| **length > 0)
        {
            let place = &mut places[usize::from(*length)];
            sorted[*place] = symbol as u16;
            *place += 1;
        }
        let mut code = Self {
            root: [0; 1 << ROOT],
            more: Vec::new(),
            only: None,
        };
        code.spread(&sorted, counts);
        Some(code)
    }

    fn spread(&mut self, sorted: &[u16], mut counts: [usize; LONGEST + 1]) {
        let mut sorted = sorted.iter();
        let (mut key, mut open, mut start) = (0, usize::MAX, 0);
        for length in 1..=LONGEST {
            for symbol in sorted.by_ref().take(counts[length]) {
                let entry = u32::from(*symbol) << 8 | length as u32;
                if length <= ROOT {
                    for slot in self.root[key..].iter_mut().step_by(1 << length) {
                        *slot = entry;
                    }
                } else {
                    let low = key % (1 << ROOT);
                    if low != open {
                        open = low;
                        start = self.more.len();
                        let width = width_of_rest(&counts, length);
                        self.more.resize(start + (1 << width), 0);
                        self.root[low] = (start as u32) << 8 | GOES_ON | width as u32;
                    }
                    let entry = entry - ROOT as u32;
                    for slot in self.more[start + (key >> ROOT)..]
                        .iter_mut()
                        .step_by(1 << (length - ROOT))
                    {
                        *slot = entry;
                    }
                }
                counts[length] -= 1;
                key = next(key, length);
            }
        }
    }

    pub(super) fn only(&self) -> Option<u32> {
        self.only
    }

    #[inline(always)]
    pub(super) fn symbol(&self, bits: &mut Bits) -> u32 {
        let mut entry = self.root[bits.value as usize % (1 << ROOT)];
        if entry & GOES_ON != 0 {
            bits.skip(ROOT as u32);
            let rest = bits.value as usize & ((1 << (entry & 7)) - 1);
            entry = self.more[(entry >> 8) as usize + rest];
        }
        bits.skip(entry & 15);
        entry >> 8
    }
}

fn width_of_rest(counts: &[usize; LONGEST + 1], mut length: usize) -> usize {
    let mut left = 1 << (length - ROOT);
    while length < LONGEST && left > counts[length] {
        left = (left - counts[length]) << 1;
        length += 1;
    }
    length - ROOT
}

fn next(key: usize, length: usize) -> usize {
    let mut step = 1 << (length - 1);
    while key & step != 0 {
        step >>= 1;
    }
    if step == 0 { key } else { key % step + step }
}
