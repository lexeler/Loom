use crate::{Value, cost::Cost, docs::quote, files, json};
use std::{collections::BTreeMap, path::Path};

#[derive(Default)]
pub struct Budget {
    pub limits: BTreeMap<String, f64>,
    pub costs: BTreeMap<String, f64>,
}

fn number(value: &Value) -> Option<f64> {
    match value {
        Value::Int(i) => Some(*i as f64),
        Value::Double(d) if d.is_finite() => Some(*d),
        _ => None,
    }
}

impl Budget {
    pub fn load(file: &Path, presentation: &str) -> Result<Self, String> {
        let compact = matches!(presentation, "modal" | "popover" | "sheet");
        let mut result = Self {
            limits: [
                ("memoryMB", if compact { 12. } else { 32. }),
                ("cpuMs", if compact { 80. } else { 200. }),
                ("firstFrameMs", if compact { 50. } else { 100. }),
                ("prepareMs", if compact { 25. } else { 50. }),
                ("frameMs", 33.34),
                ("hitches", 1.),
            ]
            .into_iter()
            .map(|(k, v)| (k.to_owned(), v))
            .collect(),
            costs: BTreeMap::new(),
        };
        if !file.exists() {
            return Ok(result);
        }
        let malformed = || {
            format!(
                "Expected a numeric budget object in {}",
                file.file_name().unwrap_or_default().to_string_lossy()
            )
        };
        let bytes = files::bytes(file, 4096, false).map_err(|_| malformed())?;
        let Some(Value::Record(raw)) = json::read(&bytes, 512, 8, true) else {
            return Err(malformed());
        };
        for (_, value) in raw.iter() {
            if number(value).is_none()
                && !value
                    .as_record()
                    .is_some_and(|r| r.iter().all(|(_, v)| number(v).is_some()))
            {
                return Err(malformed());
            }
        }
        for (name, value) in raw.iter() {
            let name = name.as_ref();
            if name == "cost" {
                let costs = value
                    .as_record()
                    .ok_or("Unknown or invalid screen budget: cost")?;
                for (key, v) in costs.iter() {
                    let key = key.as_ref();
                    let n = number(v).unwrap();
                    if !matches!(
                        key,
                        "views" | "layers" | "blurs" | "workPerRow" | "workPerFrame"
                    ) || n < 0.
                    {
                        return Err(format!("Unknown or invalid screen cost budget: {key}"));
                    }
                    result.costs.insert(key.to_owned(), n);
                }
            } else {
                let n = number(value)
                    .filter(|&n| {
                        n >= 0.
                            && (name != "hitches" || n.fract() == 0.)
                            && result.limits.contains_key(name)
                    })
                    .ok_or_else(|| format!("Unknown or invalid screen budget: {name}"))?;
                result.limits.insert(name.to_owned(), n);
            }
        }
        Ok(result)
    }

    pub fn regressions(&self, cost: &Cost) -> Vec<String> {
        [
            ("views", cost.views),
            ("layers", cost.layers),
            ("blurs", cost.blurs),
            ("workPerRow", cost.row),
            ("workPerFrame", cost.frame),
        ]
        .into_iter()
        .filter_map(|(key, n)| {
            let limit = *self.costs.get(key)?;
            (n as f64 > limit).then(|| format!("{key} {n} > {limit}"))
        })
        .collect()
    }

    pub fn cost_json(&self) -> String {
        format!(
            "{{{}}}",
            self.costs
                .iter()
                .map(|(k, n)| format!("{}:{n}", quote(k)))
                .collect::<Vec<_>>()
                .join(",")
        )
    }
}
