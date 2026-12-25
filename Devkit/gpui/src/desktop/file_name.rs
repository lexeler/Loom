pub fn without_variables(name: &str, is_variable: impl Fn(&str) -> bool) -> String {
    let parts: Vec<&str> = name.split('%').collect();
    let expands = |index: usize| index > 0 && index + 1 < parts.len() && is_variable(parts[index]);
    let mark = |index: usize| if expands(index - 1) || expands(index) { '_' } else { '%' };
    let rest: String = parts.iter().enumerate().skip(1).map(|(index, part)| format!("{}{part}", mark(index))).collect();
    parts[0].to_owned() + &rest
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn percent_signs_stay_unless_they_name_a_variable() {
        for (name, suggested) in [
            ("100% paid.txt", "100% paid.txt"),
            ("50%-60%.txt", "50%-60%.txt"),
            ("%no such variable% of 100%.txt", "%no such variable% of 100%.txt"),
            ("%TEMP%.txt", "_TEMP_.txt"),
            ("100% of %ProgramFiles(x86)%.txt", "100% of _ProgramFiles(x86)_.txt"),
            ("%TEMP%%TEMP%", "_TEMP__TEMP_"),
            ("%%", "%%"),
            ("", ""),
        ] {
            assert_eq!(without_variables(name, |name| ["TEMP", "ProgramFiles(x86)"].contains(&name)), suggested);
        }
    }
}
