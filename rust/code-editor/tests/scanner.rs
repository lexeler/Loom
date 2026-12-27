use loom_code_editor::{InlineColor, color_tokens, image_calls};

fn token(name: &str) -> InlineColor {
    InlineColor::Token(name.into())
}

fn hex(value: &str) -> InlineColor {
    InlineColor::Hex(value.into())
}

fn colors(line: &str) -> Vec<InlineColor> {
    color_tokens(line, 3)
}

fn images(line: &str) -> Vec<String> {
    image_calls(line, 2)
}

#[test]
fn color_token_scanner_covers_modifiers_named_color_and_hex_literals() {
    assert_eq!(colors(r#"Text("Hi").color(.accent).background(.surface).fill(.red_1)"#), [token("accent"), token("surface"), token("red_1")]);
    assert_eq!(colors(r#"Rect().tint(  .blue ).border(1.5, .separator)"#), [token("blue"), token("separator")]);
    assert_eq!(colors(r#"Style(color: .primaryText, other: mycolor : .secondary_2)"#), [token("primaryText"), token("secondary_2")]);
    assert_eq!(
        colors(r##"let a = "#FF00aa"; let b = "#12345678"; let bad = "#12345" "#1234567" "#GGGGGG""##),
        [hex("#FF00aa"), hex("#12345678")]
    );
    assert_eq!(colors(r##"Rect().background("#112233").fill(color: .accent)"##), [hex("#112233"), token("accent")]);
    assert_eq!(colors(r##"Rect().background("#112233", .accent)"##), [token("accent")]);
    assert_eq!(colors(r#"Rect().background(.first, .second)"#), [token("first")]);
    assert_eq!(colors(r#"Rect().background(12, 34).color(.a).fill(.b).tint(.c).border(.d)"#), [token("a"), token("b"), token("c")]);
    assert_eq!(colors("Rect().background(\n.accent)"), []);
    assert_eq!(colors(r#"Text("plain").opacity(0.5).padding(.all)"#), []);
    assert_eq!(colors(r#"Rect().color(._bad).color(.a1_B2)"#), [token("a1_B2")]);
    assert_eq!(colors(r##"foo.color: .accent; ""#FF00AA"""##), [token("accent"), hex("#FF00AA")]);
}

#[test]
fn image_call_scanner_covers_image_and_row_icon_syntax() {
    assert_eq!(images(r#"Image("star.fill") RowIcon(name: "sf:gear") Image("third")"#), ["star.fill", "sf:gear"]);
    assert_eq!(images(r#"RowIcon (  "icon.chat" ) Image( name : "a/b.png" )"#), ["icon.chat", "a/b.png"]);
    assert_eq!(images(r#"Image("") Image("bad\nline") Image("esc\"quote") Image(varName)"#), Vec::<String>::new());
    assert_eq!(images("Image(\"bad\nline\")"), Vec::<String>::new());
    assert_eq!(images(r#"Image(RowIcon("nested"))"#), ["nested"]);
    assert_eq!(images(r#"CustomImage("ok") MyRowIcon("ok2")"#), ["ok", "ok2"]);
    assert_eq!(images("Image(\n  \"multi\")"), ["multi"]);
}

#[test]
fn a_unicode_space_before_an_argument_is_skipped() {
    assert_eq!(colors("Text(\"🐈\").color\u{2003}(\u{00A0}.accent)"), [token("accent")]);
    assert_eq!(images("Image\u{2003}(\u{00A0}\"star\")"), ["star"]);
}

#[test]
fn nothing_is_found_without_a_limit_or_text() {
    assert_eq!(color_tokens("", 3), []);
    assert_eq!(color_tokens(".color(.accent)", 0), []);
    assert_eq!(image_calls("Image(\"star\")", 0), Vec::<String>::new());
    assert_eq!(image_calls("Image(\"a\") Image(\"b\")", 1), ["a"]);
}
