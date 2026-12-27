use loom_strings::is_emoji;

#[test]
fn a_picture_is_an_emoji_and_a_sign_is_not() {
    for text in ["😀", "👍🏽", "🇷🇺", "❤️", "👨‍👩‍👧", "©️"] {
        assert!(is_emoji(text), "{text}");
    }
    for text in ["", "a", "7", "#", ",", " ", "\u{301}", "©", "❤", "1\u{fe0f}\u{20e3}", "字"] {
        assert!(!is_emoji(text), "{text}");
    }
}
