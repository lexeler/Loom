/// `NSRange`: a location and a length in UTF-16 units.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct NsRange {
    pub location: usize,
    pub length: usize,
}

impl NsRange {
    pub const fn new(location: usize, length: usize) -> Self {
        Self { location, length }
    }

    pub const fn max(self) -> usize {
        self.location + self.length
    }
}
