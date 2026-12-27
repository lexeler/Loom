use super::*;
use crate::{
    document::{Instruction::*, Program},
    host::Hosts,
    model::{Node, NodeId, NodeTable, Property, PropertyValue, StringId, TableRange},
    session::Session,
};

const READ: Instruction = Slot(SlotId(0));

fn page(functions: Vec<Vec<Instruction>>) -> Document<'static> {
    let range = |start, count| TableRange { start, count };
    let mut instructions = vec![];
    let expressions = functions
        .into_iter()
        .map(|code| {
            let (start, count) = (instructions.len() as u32, code.len() as u32);
            instructions.extend(code);
            range(start, count)
        })
        .collect();
    Document {
        title: StringId(0),
        constants: crate::binary::Constants::from_strings(vec!["n"]),
        slots: vec![crate::binary::StateSlot {
            name: StringId(0),
            initial: Value::Int(7),
        }],
        functions: vec![],
        program: Program {
            instructions,
            expressions,
            ..Default::default()
        },
        tree: NodeTable {
            nodes: vec![Node {
                kind: 1,
                locals: 0,
                properties: range(0, 1),
                children: range(0, 0),
            }],
            children: vec![],
            properties: vec![Property {
                key: 200,
                value: PropertyValue::Expression(ExprId(0)),
            }],
        },
        root: NodeId(0),
        handlers: vec![],
        sources: vec![],
        meta: None,
    }
}

fn eval(doc: &Document<'_>, trust: Trust, budget: &mut Budget) -> (Result<Value>, usize) {
    let mut reads = vec![];
    let result = Machine {
        document: doc,
        arena: &mut Arena::default(),
        trust,
        hosts: &Hosts::resolve(doc, &[]).unwrap(),
        slots: &[Value::Int(7)],
        budget,
        reads: &mut reads,
        stack: &mut vec![],
    }
    .eval(ExprId(0), &[]);
    (result, reads.len())
}

fn steps(mut before: Vec<Instruction>, n: usize) -> Vec<Instruction> {
    let start = before.len() as u32;
    before.extend((1..n as u32).map(|i| Jump(start + i)));
    before.push(READ);
    before
}

fn open(doc: Document<'static>) -> Result<Value> {
    Session::open(doc, Trust::App).map(|session| session.properties()[0].value)
}

#[test]
fn an_expression_may_run_its_last_instruction_and_not_one_more() {
    for (trust, limit, calls) in [(Trust::Untrusted, 100_000, 1), (Trust::App, 4_000_000, 39)] {
        let doc = |more: usize| {
            let work = (0..limit / (2 * calls + 2)).flat_map(|_| [Push(Value::Null), Store(0)]);
            let calls = (0..calls).flat_map(|_| [Apply(ExprId(1), 0), Store(0)]);
            page(vec![steps(calls.collect(), more), work.collect()])
        };
        let mut budget = Budget::for_trust(trust);
        assert_eq!(eval(&doc(1), trust, &mut budget), (Ok(Value::Int(7)), 1));
        let most = 1 + budget.expression;
        for (more, left) in [(most - 1, 1), (most, 0)] {
            let mut budget = Budget::for_trust(trust);
            assert_eq!(eval(&doc(more), trust, &mut budget), (Ok(Value::Int(7)), 1));
            assert_eq!(budget.expression, left);
        }
        let error = Error::Limit("instruction limit");
        let mut budget = Budget::for_trust(trust);
        assert_eq!(eval(&doc(most + 1), trust, &mut budget), (Err(error.clone()), 0));
        if trust == Trust::App {
            assert_eq!(open(doc(most)), Ok(Value::Int(7)));
            assert_eq!(open(doc(most + 1)), Err(error));
        }
    }
}

#[test]
fn an_expression_may_hold_257_values_and_not_work_on_with_them() {
    for trust in [Trust::Untrusted, Trust::App] {
        for count in [256, 257] {
            let doc = page(vec![(0..count).map(|_| READ).collect()]);
            let mut budget = Budget::for_trust(trust);
            assert_eq!(eval(&doc, trust, &mut budget), (Ok(Value::Int(7)), count));
            assert_eq!(open(doc), Ok(Value::Int(7)));
        }
        let doc = page(vec![(0..258).map(|_| READ).collect()]);
        let error = Error::Limit("stack limit");
        let mut budget = Budget::for_trust(trust);
        assert_eq!(eval(&doc, trust, &mut budget), (Err(error.clone()), 257));
        assert_eq!(open(doc), Err(error));
    }
}

fn nested(tails: usize, calls: usize, lists: usize) -> Document<'static> {
    let mut functions = vec![];
    for n in 0..tails + calls + lists {
        let next = ExprId(n as u32 + 1);
        functions.push(if n < tails {
            vec![Apply(next, 0)]
        } else if n < tails + calls {
            vec![Apply(next, 0), Jump(2)]
        } else {
            vec![Push(Value::Null), List(1), Each(0, next, 0)]
        });
    }
    functions.push(vec![READ]);
    page(functions)
}

#[test]
fn calls_stop_one_past_the_deepest_level_that_is_allowed() {
    for trust in [Trust::Untrusted, Trust::App] {
        for (tails, calls, lists, reached) in [
            (0, 31, 0, true),
            (0, 32, 0, true),
            (0, 33, 0, false),
            (0, 0, 31, true),
            (0, 0, 32, true),
            (0, 0, 33, false),
            (0, 16, 16, true),
            (0, 16, 17, false),
            (0, 17, 16, false),
            (95, 0, 0, true),
            (96, 0, 0, true),
            (97, 0, 0, false),
            (96, 32, 0, true),
            (97, 32, 0, false),
            (96, 33, 0, false),
            (96, 16, 16, true),
            (96, 16, 17, false),
        ] {
            let doc = nested(tails, calls, lists);
            let mut budget = Budget::for_trust(trust);
            let (value, reads) = eval(&doc, trust, &mut budget);
            assert_eq!(reads, usize::from(reached), "{tails} {calls} {lists}");
            if lists == 0 {
                let deepest = if reached { Value::Int(7) } else { Value::Null };
                assert_eq!(value, Ok(deepest), "{tails} {calls} {lists}");
                assert_eq!(open(doc), value, "{tails} {calls} {lists}");
            }
        }
    }
}

#[test]
fn a_call_is_counted_also_when_it_is_refused() {
    for (tails, calls, lists) in [(0, 32, 0), (0, 33, 0), (0, 0, 33), (96, 0, 0), (97, 0, 0), (3, 4, 5)] {
        let mut budget = Budget::for_trust(Trust::App);
        eval(&nested(tails, calls, lists), Trust::App, &mut budget).0.unwrap();
        assert_eq!(budget.calls.peak_depth, calls + lists);
        assert_eq!(budget.calls.peak_tail, tails);
    }
}

#[test]
fn work_and_time_end_at_the_same_instruction() {
    let whole = || Budget::frame();
    let late = || Budget {
        deadline: Some(Instant::now() - Duration::from_secs(1)),
        ..Budget::frame()
    };
    let little = || Budget {
        work: 1000,
        ..Budget::frame()
    };
    let action = || Budget {
        action_floor: Some(600),
        ..little()
    };
    let run = |mut budget: Budget, n: usize| {
        let before = budget.work;
        let (value, reads) = eval(&page(vec![steps(vec![], n)]), Trust::Untrusted, &mut budget);
        assert_eq!(reads, usize::from(value.is_ok()));
        (value.err(), before - budget.work)
    };
    for n in [255, 256, 257] {
        assert_eq!(run(whole(), n), (None, n));
    }
    let time = Some(Error::Limit("evaluation time"));
    assert_eq!(run(late(), 255), (None, 255));
    assert_eq!(run(late(), 256), (time.clone(), 256));
    assert_eq!(run(late(), 257), (time, 256));
    assert_eq!(run(little(), 999), (None, 999));
    assert_eq!(run(little(), 1000), (None, 1000));
    assert_eq!(run(little(), 1001), (Some(Error::Limit("frame work")), 1000));
    assert_eq!(run(action(), 399), (None, 399));
    assert_eq!(run(action(), 400), (None, 400));
    assert_eq!(run(action(), 401), (Some(Error::Limit("action work")), 401));
}
