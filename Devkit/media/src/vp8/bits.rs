#[derive(Clone, Copy)]
pub(super) struct Bits<'a> {
    data: &'a [u8],
    value: u64,
    range: u32,
    count: i32,
    missing: u32,
}

impl<'a> Bits<'a> {
    pub(super) fn new(data: &'a [u8]) -> Option<Self> {
        (data.first() != Some(&255)).then_some(Self {
            data,
            value: 0,
            range: 255,
            count: -8,
            missing: 0,
        })
    }

    pub(super) fn is_complete(&self) -> bool {
        self.count + 8 >= self.missing as i32 * 8
    }

    #[inline(never)]
    fn refill(data: &'a [u8], value: u64, count: i32, missing: u32) -> (&'a [u8], u64, i32, u32) {
        if let Some(next) = data.first_chunk() {
            let next = u64::from_be_bytes(*next) >> 8;
            return (&data[7..], value << 56 | next, count + 56, missing);
        }
        match data {
            [next, rest @ ..] => (rest, value << 8 | u64::from(*next), count + 8, missing),
            [] => (data, value << 8, count + 8, missing.saturating_add(1)),
        }
    }

    #[inline(always)]
    pub(super) fn bit(&mut self, odds: u8) -> bool {
        if self.count < 0 {
            (self.data, self.value, self.count, self.missing) =
                Self::refill(self.data, self.value, self.count, self.missing);
        }
        let split = 1 + (((self.range - 1) * u32::from(odds)) >> 8);
        let edge = u64::from(split) << (self.count & 63);
        if self.value >= edge {
            self.value -= edge;
            self.narrow(self.range - split);
            true
        } else {
            self.narrow(split);
            false
        }
    }

    #[inline(always)]
    fn narrow(&mut self, range: u32) {
        let shift = (range as u8 | 1).leading_zeros();
        self.range = range << shift;
        self.count -= shift as i32;
    }

    #[inline(always)]
    pub(super) fn mask(&mut self, odds: u8) -> i32 {
        if self.count < 0 {
            (self.data, self.value, self.count, self.missing) =
                Self::refill(self.data, self.value, self.count, self.missing);
        }
        let split = 1 + (((self.range - 1) * u32::from(odds)) >> 8);
        let edge = u64::from(split) << (self.count & 63);
        let mask = u64::from(self.value >= edge).wrapping_neg();
        self.value -= edge & mask;
        self.narrow(split.wrapping_add(self.range.wrapping_sub(split * 2) & mask as u32));
        mask as i32
    }

    pub(super) fn flag(&mut self) -> bool {
        self.bit(128)
    }

    pub(super) fn number(&mut self, bits: u32) -> i32 {
        (0..bits).fold(0, |number, _| number * 2 + i32::from(self.flag()))
    }

    pub(super) fn signed(&mut self, bits: u32) -> i32 {
        if !self.flag() {
            return 0;
        }
        let number = self.number(bits);
        if self.flag() { -number } else { number }
    }
}
