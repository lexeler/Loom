
use super::{Rng, strings};
use loom_compiler::host::Host;
use loom_compiler::vm::{STEP_LIMIT, eval_allowing};
use loom_compiler::{BinaryOp, Builtin, Expr, Instr, Record, UnaryOp, Value};
use std::rc::Rc;

struct Environment;

impl Host for Environment {
    fn string(&mut self, key: &str, _: &[Value]) -> Option<Rc<str>> {
        match key {
            "k" => Some("%@ %1$@ {0} %d %2$d".into()),
            "p" => Some("# item".into()),
            _ => None,
        }
    }
}

const SWIFT_BUILTINS: usize = 113;

pub fn random_value(rng: &mut Rng, depth: i32) -> Value {
    match rng.below(if depth > 0 { 10 } else { 8 }) {
        0 => Value::Null,
        1 => Value::Bool(rng.chance(50)),
        2 => Value::Int(rng.pick(&[0, 1, -1, 7, 255, 100_000, i64::MAX, i64::MIN, i32::MAX as i64])),
        3 => Value::Double(rng.pick(&[
            0.5,
            -0.0,
            1e300,
            -1e300,
            f64::NAN,
            f64::INFINITY,
            f64::NEG_INFINITY,
            1e-300,
            9.3e18,
            1e19,
            3.7,
        ])),
        4 | 5 => {
            let strings = strings();
            Value::string(&strings[rng.below(strings.len())])
        }
        6 => Value::Int(rng.below(40) as i64),
        7 => {
            let unit = rng.pick(&["x", "é", "\u{1F600}"]);
            Value::string(&unit.repeat(rng.below(64)))
        }
        8 => {
            let count = rng.below(6);
            Value::list((0..count).map(|_| random_value(rng, depth - 1)).collect())
        }
        _ => {
            let count = rng.below(4);
            let mut pairs: Vec<(Rc<str>, Value)> = Vec::new();
            for _ in 0..count {
                let key: Rc<str> = rng.pick(&["id", "title", "count", "f", "x"]).into();
                let value = random_value(rng, depth - 1);
                pairs.retain(|(existing, _)| *existing != key);
                pairs.push((key, value));
            }
            Value::Record(Record::from_pairs(pairs))
        }
    }
}

pub fn random_expr(rng: &mut Rng) -> Expr {
    let n = 1 + rng.below(48);
    let mut code = Vec::new();
    for pc in 0..n {
        match rng.below(14) {
            0 | 1 => code.push(Instr::Push(random_value(rng, 2))),
            2 => code.push(Instr::Slot(rng.below(6) as i32)),
            3 => code.push(Instr::Local(rng.below(5) as i32)),
            4 => code.push(Instr::Field(
                rng.pick(&["count", "first", "last", "isEmpty", "upper", "lower", "title", "id", "zz"]).into(),
            )),
            5 => code.push(Instr::Index),
            6 => code.push(Instr::Unary(if rng.chance(50) { UnaryOp::Not } else { UnaryOp::Neg })),
            7 => code.push(Instr::Binary(BinaryOp::ALL[rng.below(14)])),
            8 => {
                let target = (pc + 1 + rng.below(n - pc)) as i32;
                code.push(match rng.below(3) {
                    0 => Instr::Jump(target),
                    1 => Instr::JumpIfFalse(target),
                    _ => Instr::ShortCircuit(rng.pick(&[BinaryOp::And, BinaryOp::Or, BinaryOp::Coalesce]), target),
                });
            }
            9 | 10 => {
                let builtin = Builtin::ALL[rng.below(SWIFT_BUILTINS)];
                code.push(Instr::Call(builtin, rng.below(5) as u8));
            }
            11 => code.push(Instr::Concat(rng.below(5) as u16)),
            12 => code.push(Instr::MakeList(rng.below(5) as u16)),
            _ => {
                let count = rng.below(4);
                let keys: Vec<Rc<str>> = (0..count).map(|_| rng.pick(&["id", "title", "x"]).into()).collect();
                code.push(Instr::MakeRecord(keys.into()));
            }
        }
    }
    Expr::new(code)
}

pub fn execute(rng: &mut Rng) {
    let mut host = Environment;
    let mut stack = Vec::new();
    for _ in 0..16 {
        let expr = random_expr(rng);
        let slots: Vec<Value> = (0..4).map(|_| random_value(rng, 3)).collect();
        let locals: Vec<Value> = (0..3).map(|_| random_value(rng, 2)).collect();
        let mut work = 0;
        let _ = eval_allowing(&expr, &slots, &locals, &[], &mut work, &mut stack, STEP_LIMIT, &mut host);
    }
}

pub fn describe_value(value: &Value, out: &mut String) {
    match value {
        Value::Null => out.push('n'),
        Value::Bool(b) => out.push_str(if *b { "t" } else { "f" }),
        Value::Int(i) => out.push_str(&format!("i{i}")),
        Value::Double(d) => out.push_str(&format!("d{:016x}", d.to_bits())),
        Value::String(s) => {
            out.push('s');
            for byte in s.bytes() {
                out.push_str(&format!("{byte:02x}"));
            }
        }
        Value::List(items) => {
            out.push('[');
            for item in items.iter() {
                describe_value(item, out);
                out.push(',');
            }
            out.push(']');
        }
        Value::Record(record) => {
            out.push('{');
            let mut pairs: Vec<_> = record.iter().collect();
            pairs.sort_by(|a, b| a.0.cmp(b.0));
            for (key, value) in pairs {
                out.push_str(&format!("{key}:"));
                describe_value(value, out);
                out.push(',');
            }
            out.push('}');
        }
        Value::LongList(_) => out.push('L'),
    }
}

pub fn describe_expr(expr: &Expr) -> String {
    let mut out = String::new();
    for instr in &expr.code {
        match instr {
            Instr::Push(value) => {
                out.push_str("push ");
                describe_value(value, &mut out);
            }
            Instr::Slot(n) => out.push_str(&format!("slot {n}")),
            Instr::Local(n) => out.push_str(&format!("local {n}")),
            Instr::Field(name) => out.push_str(&format!("field {name}")),
            Instr::Index => out.push_str("index"),
            Instr::Unary(op) => out.push_str(&format!("unary {}", *op as u8)),
            Instr::Binary(op) => out.push_str(&format!("binary {}", *op as u8)),
            Instr::Jump(t) => out.push_str(&format!("jump {t}")),
            Instr::JumpIfFalse(t) => out.push_str(&format!("jumpIfFalse {t}")),
            Instr::ShortCircuit(op, t) => out.push_str(&format!("shortCircuit {} {t}", *op as u8)),
            Instr::Call(builtin, n) => out.push_str(&format!("call {} {n}", *builtin as u8)),
            Instr::Concat(n) => out.push_str(&format!("concat {n}")),
            Instr::MakeList(n) => out.push_str(&format!("makeList {n}")),
            Instr::MakeRecord(keys) => out.push_str(&format!("makeRecord {}", keys.join(","))),
            other => out.push_str(&format!("{other:?}")),
        }
        out.push('\n');
    }
    out
}

pub fn describe(seed: u64, iteration: i64) -> String {
    let mut rng = Rng::new(seed, iteration);
    let mut out = String::new();
    for _ in 0..16 {
        let expr = random_expr(&mut rng);
        let slots: Vec<Value> = (0..4).map(|_| random_value(&mut rng, 3)).collect();
        let locals: Vec<Value> = (0..3).map(|_| random_value(&mut rng, 2)).collect();
        out.push_str(&describe_expr(&expr));
        for (name, values) in [("slots", &slots), ("locals", &locals)] {
            out.push_str(name);
            out.push(' ');
            for value in values {
                describe_value(value, &mut out);
                out.push(' ');
            }
            out.push('\n');
        }
        out.push_str("--\n");
    }
    out
}
