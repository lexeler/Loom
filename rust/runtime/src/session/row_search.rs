use super::*;
use crate::{document::Instruction, hashing::WordHasher};
use std::{collections::HashSet, hash::BuildHasherDefault};

const ID: u16 = 48;
const CONDITION: u16 = 38;
const ITEMS: u16 = 39;
const TEMPLATE_DEPTH: usize = 128;

struct Search<'t> {
    id: &'t str,
    carriers: HashSet<u32, BuildHasherDefault<WordHasher>>,
    lets: HashMap<usize, Vec<PropertyValue>>,
    needed: HashSet<usize>,
    expressions: Vec<ExprId>,
}

fn property(doc: &Document<'_>, node: &Node, key: u16) -> Option<PropertyValue> {
    let props = node.properties.slice(&doc.tree.properties)?;
    props.iter().rev().find(|p| p.key == key).map(|p| p.value)
}

impl Search<'_> {
    fn is(&self, values: Values<'_>, value: Value) -> Result<bool> {
        if let Value::String(id) = value {
            return Ok(values.canonical(values.string(id)?)? == self.id);
        }
        Ok(values.canonical(&values.text(value)?)? == self.id)
    }

    fn collect(&mut self, turn: &mut Turn<'_, '_>, id: NodeId, depth: usize) -> Result<bool> {
        if depth > TEMPLATE_DEPTH {
            return Err(Error::Limit("element depth"));
        }
        turn.budget.charge(1)?;
        let doc = turn.doc;
        let node = doc.tree.node(id).ok_or(Error::InvalidReference)?;
        let children = node.children.slice(&doc.tree.children).ok_or(Error::InvalidReference)?;
        let mut carries = false;
        for &child in children {
            carries |= self.collect(turn, child, depth + 1)?;
        }
        let read = match node.kind {
            15 => property(doc, node, CONDITION).filter(|_| carries),
            16 => property(doc, node, ITEMS).filter(|_| carries),
            28 => {
                let props = node.properties.slice(&doc.tree.properties);
                let props = props.ok_or(Error::InvalidReference)?;
                for (at, prop) in props.iter().enumerate().filter(|_| carries) {
                    self.lets.entry(node.locals as usize + at).or_default().push(prop.value);
                }
                None
            }
            _ => match property(doc, node, ID) {
                Some(PropertyValue::Constant(value)) => {
                    carries |= self.is(turn.values(), value)?;
                    None
                }
                Some(value @ PropertyValue::Expression(_)) => {
                    carries = true;
                    Some(value)
                }
                _ => None,
            },
        };
        if let Some(PropertyValue::Expression(expr)) = read {
            self.expressions.push(expr);
        }
        if carries {
            self.carriers.insert(id.0);
        }
        Ok(carries)
    }

    fn find_needed(&mut self, turn: &mut Turn<'_, '_>) -> Result<()> {
        let program = &turn.doc.program;
        let mut seen = HashSet::new();
        while let Some(expr) = self.expressions.pop() {
            if !seen.insert(expr) {
                continue;
            }
            let range = program.expressions.get(expr.0 as usize);
            let code = range.and_then(|r| r.slice(&program.instructions));
            let code = code.ok_or(Error::InvalidReference)?;
            turn.budget.charge(1 + code.len())?;
            for op in code {
                match *op {
                    Instruction::Local(local) if self.needed.insert(local as usize) => {
                        let lets = self.lets.get(&(local as usize)).into_iter().flatten();
                        self.expressions.extend(lets.filter_map(|value| match value {
                            PropertyValue::Expression(expr) => Some(*expr),
                            _ => None,
                        }));
                    }
                    Instruction::Apply(expr, _) | Instruction::Each(_, expr, _) => {
                        self.expressions.push(expr)
                    }
                    _ => (),
                }
            }
        }
        Ok(())
    }

    fn carries(
        &self,
        turn: &mut Turn<'_, '_>,
        id: NodeId,
        scope: &mut Vec<Value>,
    ) -> Result<bool> {
        turn.budget.charge(1)?;
        if !self.carriers.contains(&id.0) {
            return Ok(false);
        }
        turn.state.reads.clear();
        let doc = turn.doc;
        let node = *doc.tree.node(id).ok_or(Error::InvalidReference)?;
        let children = node.children.slice(&doc.tree.children).ok_or(Error::InvalidReference)?;
        match node.kind {
            15 => {
                let condition = property(doc, &node, CONDITION).ok_or(Error::InvalidReference)?;
                let value = turn.resolved(condition, scope)?;
                let branch = usize::from(!turn.values().truth(value)?);
                match children.get(branch) {
                    Some(&child) => self.carries(turn, child, scope),
                    None => Ok(false),
                }
            }
            16 => {
                let items = property(doc, &node, ITEMS).ok_or(Error::InvalidReference)?;
                let base = node.locals as usize;
                let outer = scope.get(base..).unwrap_or_default().to_vec();
                let length = scope.len();
                scope.resize(base, Value::Null);
                let items = turn.resolved(items, scope)?;
                let (items, count) = turn.items(items)?;
                for index in 0..count {
                    turn.place(node, items, index, scope)?;
                    if self.any(turn, children, scope)? {
                        return Ok(true);
                    }
                }
                scope.resize(base.min(length), Value::Null);
                scope.extend(outer);
                Ok(false)
            }
            28 => {
                let base = node.locals as usize;
                let outer = scope.get(base..).unwrap_or_default().to_vec();
                let length = scope.len();
                scope.resize(base, Value::Null);
                let props = node.properties.slice(&doc.tree.properties);
                for prop in props.ok_or(Error::InvalidReference)? {
                    let value = if self.needed.contains(&scope.len()) {
                        turn.resolved(prop.value, scope)?
                    } else {
                        Value::Null
                    };
                    scope.push(value);
                }
                if self.any(turn, children, scope)? {
                    return Ok(true);
                }
                scope.resize(base.min(length), Value::Null);
                scope.extend(outer);
                Ok(false)
            }
            _ => {
                let id = match property(doc, &node, ID) {
                    Some(PropertyValue::Constant(value)) => Some(value),
                    Some(PropertyValue::Expression(expr)) => Some(turn.eval(expr, scope)?),
                    _ => None,
                };
                match id {
                    Some(value) if self.is(turn.values(), value)? => Ok(true),
                    _ => self.any(turn, children, scope),
                }
            }
        }
    }

    fn any(
        &self,
        turn: &mut Turn<'_, '_>,
        children: &[NodeId],
        scope: &mut Vec<Value>,
    ) -> Result<bool> {
        for &child in children {
            if self.carries(turn, child, scope)? {
                return Ok(true);
            }
        }
        Ok(false)
    }
}

impl Session<'_> {
    pub fn may_have_element(&self, id: &str, pending: bool) -> Result<bool> {
        let values = self.values();
        let name = values.canonical(id)?;
        if pending {
            for prop in self.document.tree.properties.iter().filter(|p| p.key == ID) {
                match prop.value {
                    PropertyValue::Constant(Value::String(key)) if values.key(key)? != name => (),
                    _ => return Ok(true),
                }
            }
            return Ok(false);
        }
        for prop in self.properties().iter().filter(|p| p.key == ID) {
            if match prop.value {
                Value::String(key) => values.key(key)? == name,
                value => values.canonical(&values.text(value)?)? == name,
            } {
                return Ok(true);
            }
        }
        for list in self.frame.lists.values() {
            if list.window.range.len() + list.window.retained.len() < list.count as usize {
                let instance = &self.frame.instances[list.instance as usize];
                if self.document.tree.holds(instance.node, |key| key == ID) {
                    return Ok(true);
                }
            }
        }
        Ok(false)
    }

    pub fn row_with_id(&mut self, list: InstanceId, id: &str) -> Result<Option<u32>> {
        let found = self.frame.lists.get(&list).ok_or(Error::InvalidReference)?;
        let (count, items) = (found.count, found.items);
        let built = found.window.clone();
        let instance = &self.frame.instances[found.instance as usize];
        let doc = &self.document;
        let node = *doc.tree.node(instance.node).ok_or(Error::InvalidReference)?;
        let children = node.children.slice(&doc.tree.children);
        let children = children.ok_or(Error::InvalidReference)?.to_vec();
        let mut scope = instance
            .locals
            .slice(&self.frame.locals)
            .ok_or(Error::InvalidReference)?
            .to_vec();
        let id = self.values().canonical(id)?.into_owned();
        let mark = self.frame.arena.mark();
        let result = self.with_turn(|turn| {
            let mut search = Search {
                id: &id,
                carriers: HashSet::default(),
                lets: HashMap::new(),
                needed: HashSet::new(),
                expressions: Vec::new(),
            };
            let mut carries = false;
            for &child in &children {
                carries |= search.collect(turn, child, 0)?;
            }
            if !carries {
                return Ok(None);
            }
            search.find_needed(turn)?;
            let mut retained = built.retained.iter().copied().peekable();
            for index in 0..count {
                if retained.next_if_eq(&index).is_some() || built.range.contains(&index) {
                    continue;
                }
                let row_mark = turn.state.arena.mark();
                turn.place(node, items, index, &mut scope)?;
                if search.any(turn, &children, &mut scope)? {
                    return Ok(Some(index));
                }
                turn.state.arena.rewind(row_mark);
            }
            Ok(None)
        });
        self.frame.arena.rewind(mark);
        result
    }
}
