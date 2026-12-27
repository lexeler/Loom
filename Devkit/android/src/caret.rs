pub(crate) fn after_edit(start: usize, end: usize, position: i32, length: usize) -> usize {
    if position > 0 {
        end.saturating_add((position - 1) as usize).min(length)
    } else {
        start.saturating_sub(position.unsigned_abs() as usize).min(length)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn position_is_relative_to_the_inserted_edges() {
        for (cursor, expected) in [(1, 4), (0, 2), (-1, 1), (2, 5)] {
            assert_eq!(after_edit(2, 4, cursor, 6), expected);
        }
    }

    #[test]
    fn extreme_offsets_are_clamped_without_overflow() {
        assert_eq!(after_edit(3, 5, i32::MIN, 6), 0);
        assert_eq!(after_edit(3, 5, i32::MAX, 6), 6);
        assert_eq!(after_edit(3, 5, 0, 6), 3);
    }
}
