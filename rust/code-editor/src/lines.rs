use crate::range::NsRange;

/// The UTF-16 offset where each line starts. A line ends after `\n` only.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct LineOffsetIndex {
    starts: Vec<usize>,
    total_length: usize,
    may_contain_non_ascii: bool,
}

impl Default for LineOffsetIndex {
    fn default() -> Self {
        Self { starts: vec![0], total_length: 0, may_contain_non_ascii: false }
    }
}

impl LineOffsetIndex {
    pub fn starts(&self) -> &[usize] {
        &self.starts
    }

    pub fn total_length(&self) -> usize {
        self.total_length
    }

    pub fn may_contain_non_ascii(&self) -> bool {
        self.may_contain_non_ascii
    }

    pub fn line_count(&self) -> usize {
        self.starts.len()
    }

    pub fn rebuild(&mut self, text: &[u16]) {
        self.total_length = text.len();
        self.starts.clear();
        self.starts.push(0);
        self.may_contain_non_ascii = false;
        for (index, &unit) in text.iter().enumerate() {
            if unit == 10 {
                self.starts.push(index + 1);
            } else if unit > 127 {
                self.may_contain_non_ascii = true;
            }
        }
    }

    pub fn replace(&mut self, range: NsRange, replacement: &[u16]) {
        let first = self.line(range.location);
        let last = first.max(self.line(range.max()));
        let mut added = Vec::new();
        for (index, &unit) in replacement.iter().enumerate() {
            if unit == 10 {
                added.push(range.location + index + 1);
            } else if unit > 127 {
                self.may_contain_non_ascii = true;
            }
        }
        let new_end = range.location + replacement.len();
        let count = added.len();
        self.starts.splice(first..last, added);
        self.total_length = self.total_length + replacement.len() - range.length;
        let old_end = range.max();
        if new_end >= old_end {
            let delta = new_end - old_end;
            if delta != 0 {
                for start in &mut self.starts[first + count..] {
                    *start += delta;
                }
            }
        } else {
            let delta = old_end - new_end;
            for start in &mut self.starts[first + count..] {
                *start -= delta;
            }
        }
    }

    /// Applies an edit that stays inside one line. Returns false when the edit changes the lines or the length.
    pub fn apply_edit(&mut self, range: NsRange, replacement: &[u16], new_length: usize) -> bool {
        if replacement.contains(&10) || (self.total_length + replacement.len()).checked_sub(range.length) != Some(new_length) {
            return false;
        }
        let line_index = self.line(range.location) - 1;
        let next_start = self.starts.get(line_index + 1).copied().unwrap_or(self.total_length + 1);
        if range.max() >= next_start {
            return false;
        }
        self.total_length = new_length;
        if !self.may_contain_non_ascii {
            self.may_contain_non_ascii = replacement.iter().any(|&unit| unit > 127);
        }
        if replacement.len() >= range.length {
            let delta = replacement.len() - range.length;
            if delta != 0 {
                for start in &mut self.starts[line_index + 1..] {
                    *start += delta;
                }
            }
        } else {
            let delta = range.length - replacement.len();
            for start in &mut self.starts[line_index + 1..] {
                *start -= delta;
            }
        }
        true
    }

    /// The 1-based line holding `offset`; an offset past the end belongs to the last line.
    pub fn line(&self, offset: usize) -> usize {
        let clamped = offset.min(self.total_length);
        self.starts.partition_point(|&start| start <= clamped).max(1)
    }

    pub fn line_and_column(&self, offset: usize) -> (usize, usize) {
        let line = self.line(offset);
        let start = self.starts[line.min(self.starts.len()) - 1];
        (line, (offset + 1).saturating_sub(start).max(1))
    }

    pub fn offset(&self, line: usize) -> usize {
        self.starts[line.saturating_sub(1).min(self.starts.len() - 1)]
    }
}
