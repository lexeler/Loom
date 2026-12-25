use loom_win32_shell::spelling::{Desk, System};
use safer_ffi::prelude::*;
use std::{sync::LazyLock, time::Duration};
use windows::System::UserProfile::GlobalizationPreferences;
use windows_registry::CURRENT_USER;

const PATIENCE: Duration = Duration::from_secs(5);
const REST: Duration = Duration::from_secs(60);
const SETTINGS: &str = r"Software\Microsoft\TabletTip\1.7";

static DESK: LazyLock<Desk<System>> = LazyLock::new(|| Desk::new(PATIENCE, REST));

fn preferred() -> Vec<String> {
    GlobalizationPreferences::Languages().map(|names| names.into_iter().map(|name| name.to_string()).collect()).unwrap_or_default()
}

fn marks_words() -> bool {
    CURRENT_USER.open(SETTINGS).and_then(|settings| settings.get_u32("EnableSpellchecking")).map_or(true, |on| on != 0)
}

fn lines(text: &str) -> Vec<String> {
    text.lines().filter(|line| !line.is_empty()).map(str::to_owned).collect()
}

fn write(lines: &[String], text: &mut [u8]) -> usize {
    let mut end = 0;
    for line in lines.iter().filter(|line| !line.is_empty() && !line.contains(['\n', '\0'])) {
        let Some(space) = text.get_mut(end..end + line.len() + 1) else { break };
        space[..line.len()].copy_from_slice(line.as_bytes());
        space[line.len()] = b'\n';
        end += line.len() + 1;
    }
    end
}

#[ffi_export]
pub fn loom_spelling_languages(preferred_ones: bool, mut text: c_slice::Mut<'_, u8>) -> usize {
    let names = if preferred_ones {
        preferred()
    } else if marks_words() {
        DESK.languages()
    } else {
        Vec::new()
    };
    write(&names, &mut text)
}

#[ffi_export]
pub fn loom_spelling_check(languages: char_p::Ref<'_>, words: char_p::Ref<'_>, mut wrong: c_slice::Mut<'_, bool>) -> bool {
    let Some(found) = DESK.mistakes(lines(languages.to_str()), lines(words.to_str())) else { return false };
    if found.len() != wrong.len() {
        return false;
    }
    wrong.copy_from_slice(&found);
    true
}

#[ffi_export]
pub fn loom_spelling_guess(language: char_p::Ref<'_>, word: char_p::Ref<'_>, limit: usize, mut text: c_slice::Mut<'_, u8>) -> usize {
    write(&DESK.suggestions(language.to_string(), word.to_string(), limit), &mut text)
}

#[ffi_export]
pub fn loom_spelling_learn(language: char_p::Ref<'_>, word: char_p::Ref<'_>) -> bool {
    DESK.learn(language.to_string(), word.to_string())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn words(words: &[&str]) -> Vec<String> {
        words.iter().map(|word| word.to_string()).collect()
    }

    #[test]
    fn only_whole_lines_are_written() {
        let mut text = [0; 12];
        assert_eq!(write(&words(&["мир", "ab"]), &mut text), 10);
        assert_eq!(&text[..10], "мир\nab\n".as_bytes());
        assert_eq!(write(&words(&["abcde", "", "a\nb", "a\0", "fghijk", "l"]), &mut text), 6);
        assert_eq!(&text[..6], b"abcde\n");
        assert_eq!(write(&words(&["мирмир"]), &mut text), 0);
        assert_eq!(write(&words(&["a"]), &mut []), 0);
    }

    #[test]
    fn lines_are_read_as_they_were_written() {
        assert_eq!(lines("ru-RU\nuk-UA\n"), ["ru-RU", "uk-UA"]);
        assert_eq!(lines("it's"), ["it's"]);
        assert!(lines("").is_empty());
    }

    #[test]
    fn windows_knows_the_languages_of_the_user() {
        assert!(!preferred().is_empty());
    }
}
