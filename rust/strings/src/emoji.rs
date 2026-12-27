use std::sync::LazyLock;

const EMOJI: u8 = 1;
const EMOJI_PRESENTATION: u8 = 2;

pub fn emoji_properties(letter: char) -> u8 {
    static RANGES: LazyLock<Vec<(u32, u32, u8)>> = LazyLock::new(|| {
        include_str!("../unicode/emoji-properties.tsv")
            .lines()
            .map(|row| {
                let mut fields = row.split_whitespace();
                let start = fields.next().unwrap().parse().unwrap();
                let end = fields.next().unwrap().parse().unwrap();
                let flags = fields.next().unwrap().parse().unwrap();
                (start, end, flags)
            })
            .collect()
    });
    let scalar = u32::from(letter);
    let at = RANGES.partition_point(|&(_, end, _)| end < scalar);
    RANGES.get(at).filter(|&&(start, _, _)| start <= scalar).map_or(0, |&(_, _, flags)| flags)
}

pub fn is_emoji(character: &str) -> bool {
    let enough = if character.chars().nth(1).is_some() { EMOJI | EMOJI_PRESENTATION } else { EMOJI_PRESENTATION };
    character.chars().any(|letter| !letter.is_ascii() && emoji_properties(letter) & enough != 0)
}
