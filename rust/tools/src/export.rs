use crate::{
    Record, Value,
    arguments::Arguments,
    docs::quote,
    files, json,
    profile::Profile,
    protocol::{Fields, encode},
};
use loom_compiler::libraries::Libraries;
use std::{
    cmp::Ordering,
    collections::BTreeMap,
    fs,
    io::Write,
    path::{Path, PathBuf},
};

pub(crate) fn pretty(value: &Value) -> String {
    pretty_with(value, encode, |_, _| Ordering::Equal)
}

type Leaf = fn(&Value) -> String;
type Order = fn(&str, &str) -> Ordering;

pub(crate) fn pretty_with(value: &Value, leaf: Leaf, order: Order) -> String {
    fn write(out: &mut String, value: &Value, depth: usize, leaf: Leaf, order: Order) {
        let (start, end) = match value {
            Value::Record(_) => ('{', '}'),
            Value::List(_) => ('[', ']'),
            _ => {
                out.push_str(&leaf(value));
                return;
            }
        };
        out.push(start);
        out.push('\n');
        let mut entry = |i: usize, key: Option<&str>, v: &Value| {
            if i > 0 {
                out.push_str(",\n")
            }
            out.extend(std::iter::repeat_n(' ', depth + 2));
            if let Some(k) = key {
                out.push_str(&quote(k));
                out.push_str(" : ");
            }
            write(out, v, depth + 2, leaf, order);
        };
        if let Some(record) = value.as_record() {
            let mut fields = record.iter().collect::<Vec<_>>();
            fields.sort_by(|a, b| order(a.0, b.0));
            for (i, (k, v)) in fields.into_iter().enumerate() {
                entry(i, Some(k), v)
            }
        } else if let Some(list) = value.as_list() {
            for (i, v) in list.iter().enumerate() {
                entry(i, None, v)
            }
        }
        out.push('\n');
        out.extend(std::iter::repeat_n(' ', depth));
        out.push(end)
    }
    let mut out = String::new();
    write(&mut out, value, 0, leaf, order);
    out
}

fn select(value: &Value, keys: &[&str]) -> Record {
    Record::from_pairs(keys.iter().filter_map(|&k| match value.field(k) {
        Value::Null => None,
        v => Some((k.into(), v.clone())),
    }))
}

fn contract(value: &Value) -> Value {
    let mut c = select(
        value,
        &[
            "name",
            "family",
            "version",
            "summary",
            "parameters",
            "sample",
            "events",
            "ids",
            "roles",
            "sizes",
            "protected",
            "variants",
        ],
    );
    for key in ["roles", "ids", "variants"] {
        if c.get(key).is_none() {
            c.set(key, Value::list(vec![]))
        }
    }
    for key in ["events", "sizes"] {
        if c.get(key).is_none() {
            c.set(key, Value::Record(Record::empty()))
        }
    }
    if c.get("protected").is_none() {
        c.set("protected", Value::Bool(false))
    }
    Value::Record(c)
}

fn manifest(value: &Value) -> Value {
    let mut lib = select(value, &["name", "binding", "summary"]);
    let functions = value
        .field("functions")
        .as_list()
        .unwrap_or_default()
        .iter()
        .map(|f| {
            let mut normalized = select(
                f,
                &[
                    "name",
                    "parameters",
                    "optional",
                    "kind",
                    "access",
                    "summary",
                    "permission",
                    "returnType",
                    "sensitive",
                ],
            );
            if let Some(first) = f.field("examples").as_list().and_then(|l| l.first()) {
                normalized.set("examples", Value::list(vec![first.clone()]));
            }
            if let (Some(names), Some(details)) = (
                f.field("parameters").as_list(),
                f.field("parameterDetails").as_list(),
            ) && !names.is_empty()
                && names.len() == details.len()
                && names
                    .iter()
                    .zip(details)
                    .all(|(name, d)| name == d.field("name"))
            {
                normalized.set(
                    "parameterDetails",
                    Value::list(
                        details
                            .iter()
                            .map(|v| Value::Record(select(v, &["name", "type", "nullable"])))
                            .collect(),
                    ),
                );
            }
            Value::Record(normalized)
        })
        .collect();
    lib.set("functions", Value::list(functions));
    Value::Record(lib)
}

fn read(path: &Path) -> Result<Value, String> {
    json::read(&files::bytes(path, 2 << 20, false)?, 65_536, 24, true).ok_or("Invalid JSON".into())
}

fn write(dir: &Path, name: &str, bytes: &[u8]) -> Result<(), String> {
    let target = dir.join(name);
    let parent = target.parent().ok_or("Invalid path")?;
    if parent.is_symlink() || target.is_symlink() {
        return Err(format!("{name} is outside the profile"));
    }
    fs::create_dir_all(parent).map_err(|e| e.to_string())?;
    if target
        .metadata()
        .is_ok_and(|m| m.is_file() && m.len() == bytes.len() as u64)
        && fs::read(&target).is_ok_and(|v| v == bytes)
    {
        return Ok(());
    }
    let temporary = parent.join(format!(".loom-profile-{}", std::process::id()));
    let mut file = fs::File::create_new(&temporary).map_err(|e| e.to_string())?;
    let result = file.write_all(bytes).and_then(|_| {
        drop(file);
        fs::rename(&temporary, &target)
    });
    if result.is_err() {
        let _ = fs::remove_file(&temporary);
    }
    result.map_err(|e| e.to_string())
}

fn save(
    folder: &Path,
    name: &str,
    profile: Option<Profile>,
    prelude: Option<&str>,
    icons: Option<&[u8]>,
    libs: BTreeMap<String, Value>,
) -> Result<(), String> {
    let mut file = Record::empty();
    let mut paths = vec![];
    if folder.join("libraries").is_symlink() {
        return Err("libraries is outside the profile".into());
    }
    fs::create_dir_all(folder.join("libraries")).map_err(|e| e.to_string())?;
    for (key, v) in libs {
        let path = format!("libraries/{key}.json");
        write(folder, &path, pretty(&v).as_bytes())?;
        paths.push(Value::string(&path));
    }
    file.set("name", Value::string(name));
    file.set("libraries", Value::list(paths));
    if let Some(bytes) = icons {
        write(folder, "icons.lvt", bytes)?;
        file.set("icons", Value::string("icons.lvt"));
    }
    if let Some(text) = prelude.or_else(|| profile.as_ref()?.prelude.as_deref()) {
        write(folder, "prelude.loom", text.as_bytes())?;
        file.set("prelude", Value::string("prelude.loom"));
    }
    if let Some(profile) = profile {
        if let Some(text) = profile.prelude_docs {
            write(folder, "prelude.md", text.as_bytes())?;
            file.set("preludeDocs", Value::string("prelude.md"))
        }
        if let Some(text) = profile.reference_prelude {
            write(folder, "reference.loom", text.as_bytes())?;
            file.set("referencePrelude", Value::string("reference.loom"))
        }
        if !profile.docs.is_empty() {
            let mut docs = Record::empty();
            for (key, text) in profile.docs {
                let path = format!("docs/{key}.md");
                write(folder, &path, text.as_bytes())?;
                docs.set(&key, Value::string(&path))
            }
            file.set("docs", Value::Record(docs));
        }
        if !profile.contracts.is_empty() {
            let catalog = Value::Record(Record::from_pairs(
                profile
                    .contracts
                    .iter()
                    .map(|(k, v)| (k.as_str().into(), contract(v))),
            ));
            write(folder, "contracts.json", pretty(&catalog).as_bytes())?;
            file.set("contracts", Value::string("contracts.json"))
        }
    }
    write(
        folder,
        "profile.json",
        pretty(&Value::Record(file)).as_bytes(),
    )
}

pub fn command(args: &[String]) -> Result<String, String> {
    let a = Arguments::parse(
        "export-profile",
        args,
        &["--profile", "--library", "--prelude"],
        &["--host-prelude"],
    )?;
    a.require("export-profile", 1..=1)?;
    let mut paths = Vec::<PathBuf>::new();
    let mut icons = None;
    let mut name = String::from("Loom");
    let profile = if let Some(&dir) = a.values.get("--profile") {
        let root = Path::new(dir);
        let profile = Profile::load(root).map_err(|e| format!("{dir}: {e}"))?;
        name = profile.name.clone();
        let file = read(&root.join("profile.json"))?;
        for v in file.field("libraries").as_list().unwrap_or_default() {
            paths.push(files::profile_path(
                root,
                v.as_str().ok_or("Invalid library path")?,
            )?)
        }
        if let Some(raw) = file.string("icons") {
            icons = Some(files::bytes(
                &files::profile_path(root, raw)?,
                loom_vectors::table::MAX_ICON_SET_BYTES,
                true,
            )?)
        }
        Some(profile)
    } else {
        None
    };
    let prelude = a
        .values
        .get("--prelude")
        .map(|path| {
            fs::read_to_string(path).map_err(|_| format!("{path}: cannot read the prelude"))
        })
        .transpose()?;
    let standard = Libraries::standard();
    let mut libs = BTreeMap::new();
    let base_len = paths.len();
    paths.extend(a.libraries.into_iter().map(PathBuf::from));
    for (i, path) in paths.iter().enumerate() {
        let raw = if i < base_len {
            read(path)?
        } else {
            crate::profile::manifest(path)
                .map_err(|e| format!("{}: {e}", path.display()))?
                .1
        };
        let key = raw.string("name").ok_or("name must be text")?;
        if key.is_empty() || key.contains(['.', '/', '\\', ':', '\0']) {
            return Err(format!("invalid library name {key}"));
        }
        if i >= base_len && libs.contains_key(key) {
            continue;
        }
        if !standard.has_library(key) {
            libs.insert(key.to_owned(), manifest(&raw));
        }
    }
    let dir = a.words[0];
    save(
        Path::new(dir),
        &name,
        profile,
        prelude.as_deref(),
        icons.as_deref(),
        libs,
    )
    .map_err(|e| format!("{dir}: {e}"))?;
    Ok(format!("{dir}: {name} profile"))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{check::Environment, runner::contracts};

    #[test]
    fn exported_profile_compiles_with_manifest_and_prelude() {
        let dir = std::env::temp_dir().join(format!("loom-export-{}", std::process::id()));
        fs::create_dir(&dir).unwrap();
        let out = dir.join("host");
        fs::write(dir.join("profile.json"),r#"{"name":"Shop","prelude":"shop.loom","preludeDocs":"shop.md","docs":{"shopguide":"guide.md"},"libraries":["shop.json"]}"#).unwrap();
        fs::write(
            dir.join("shop.loom"),
            "component PriceBadge(item) { Text(shop.price(item)) }\n",
        )
        .unwrap();
        fs::write(
            dir.join("shop.md"),
            "# Shop prelude\n\nUse PriceBadge(item) for prices.\n",
        )
        .unwrap();
        fs::write(
            dir.join("guide.md"),
            "# Shop guide\n\n## Checkout\n\nAlways show the currency.\n",
        )
        .unwrap();
        fs::write(dir.join("shop.json"),r#"{"name":"shop","summary":"Sample shop helpers.","functions":[{"name":"shop.price","parameters":["item","currency"],"optional":1,"kind":"pure","access":"public","summary":"Formats a price.","parameterDetails":[{"name":"item","type":"string","nullable":false},{"name":"currency","type":"string","nullable":true}],"returnType":"string","examples":["shop.price(\"tea\")"]},{"name":"shop.buy","parameters":["item"],"kind":"action","access":"user","permission":"shop.buy","optional":0,"summary":"Buys an item."},{"name":"shop.stock","parameters":[],"kind":"source","access":"app","optional":0,"summary":"Current stock."},{"name":"shop.search","parameters":["query"],"kind":"async","access":"public","optional":0,"summary":"Searches catalog."}]}"#).unwrap();
        let args = [
            out.display().to_string(),
            "--profile".into(),
            dir.display().to_string(),
        ];
        assert_eq!(
            command(&args).unwrap(),
            format!("{}: Shop profile", out.display())
        );
        let before = Profile::load(&dir).unwrap();
        let after = Profile::load(&out).unwrap();
        assert_eq!(before.name, after.name);
        assert_eq!(before.docs, after.docs);
        assert_eq!(before.prelude, after.prelude);
        assert_eq!(before.prelude_docs, after.prelude_docs);
        assert_eq!(before.libraries, after.libraries);
        let screen = dir.join("cart.loom");
        fs::write(&screen,"import shop\nVStack { PriceBadge(item: \"tea\")\nButton(\"Buy\") { shop.buy(\"tea\") } }\n").unwrap();
        let mut env = Environment::default();
        after.configure(&mut env).unwrap();
        assert!(env.check(&screen).unwrap().ok());
        let flags = [
            "--prelude".into(),
            out.join("prelude.loom").display().to_string(),
            "--library".into(),
            out.join("libraries/shop.json").display().to_string(),
        ];
        let config = Arguments::parse("check", &flags, &["--prelude", "--library"], &[])
            .unwrap()
            .environment()
            .unwrap();
        assert!(config.env.check(&screen).unwrap().ok());
        fs::remove_dir_all(dir).unwrap()
    }

    #[test]
    fn overridden_prelude_retains_contract_and_reference() {
        let root = std::env::temp_dir().join(format!("loom-reference-{}", std::process::id()));
        fs::create_dir(&root).unwrap();
        let out = root.join("host");
        let active = root.join("active.loom");
        let silent = root.join("silent.loom");
        fs::write(root.join("profile.json"),r#"{"name":"Sample","prelude":"silent.loom","referencePrelude":"silent.loom","contracts":"catalog.json","libraries":[]}"#).unwrap();
        fs::write(&active,r#"component Action(h = 32) { Text("Open").frame(height: h).id("press").accessibility(role: "button").onTap { emit("open") } }"#).unwrap();
        fs::write(&silent,r#"component Action(h = 32) { Text("Open").frame(height: h).id("press").accessibility(role: "button") }"#).unwrap();
        fs::write(root.join("catalog.json"),r#"{"Action":{"family":"test","version":1,"summary":"","parameters":["h = 32"],"sample":"","events":{"open":[0]},"ids":["press"],"roles":["button"]}}"#).unwrap();
        command(&[
            out.display().to_string(),
            "--profile".into(),
            root.display().to_string(),
            "--prelude".into(),
            active.display().to_string(),
        ])
        .unwrap();
        let loaded = Profile::load(&out).unwrap();
        assert_eq!(loaded.contracts.keys().collect::<Vec<_>>(), ["Action"]);
        assert_eq!(
            loaded.reference_prelude.unwrap(),
            fs::read_to_string(&silent).unwrap()
        );
        let mut args = vec!["--profile".into(), out.display().to_string()];
        let (report, passed) = contracts::command(&args).unwrap();
        assert!(passed);
        assert_eq!(json::parse(&report).unwrap().integer("events"), Some(1));
        args.extend(["--prelude".into(), silent.display().to_string()]);
        let (report, passed) = contracts::command(&args).unwrap();
        assert!(passed);
        assert_eq!(
            json::parse(&report)
                .unwrap()
                .field("conditional")
                .field("Action"),
            &Value::list(vec![Value::string("event missing open")])
        );
        args.extend(["--reference".into(), active.display().to_string()]);
        assert!(!contracts::command(&args).unwrap().1);
        fs::remove_dir_all(root).unwrap()
    }
}
