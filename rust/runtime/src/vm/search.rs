use super::*;

impl Machine<'_, '_> {
    pub(super) fn search_lowered(
        &mut self,
        code: &[Instruction],
        pc: &mut usize,
        locals: std::ops::Range<usize>,
        outer: &[Value],
        start: usize,
    ) -> Result<bool> {
        use Instruction::*;
        let part = match code.get(*pc) {
            Some(&Push(value)) => value,
            Some(Slot(slot)) => self
                .slots
                .get(slot.0 as usize)
                .copied()
                .unwrap_or(Value::Null),
            Some(&Local(id)) if outer.is_empty() => self.local(&locals, id),
            Some(&Local(id)) => outer.get(id as usize).copied().unwrap_or(Value::Null),
            _ => Value::Null,
        };
        let (&[Value::String(text)], Value::String(part), Some(&Call(op, _))) =
            (&self.stack[start..], part, code.get(*pc + 1))
        else {
            return Ok(false);
        };
        let environment = self.hosts.environment.as_ref();
        if environment.is_some_and(|env| env.handles(3) || env.handles(op)) {
            return Ok(false);
        }
        let values = self.values();
        let (text, part) = (values.string(text)?, values.string(part)?);
        let found = if op == 11 {
            crate::letters::contains_lowered(text, part).map(Value::Bool)
        } else {
            crate::letters::find_lowered(text, part).map(Value::Int)
        };
        let Some(found) = found else {
            self.budget.copies_searched_text = !crate::letters::is_lowered_query(part);
            return Ok(false);
        };
        let (lowering, searching) = (text.len() >> 5, (text.len() >> 5) + (part.len() >> 5));
        self.budget.instruction(lowering)?;
        self.budget.instruction(1)?;
        if let Some(Slot(slot)) = code.get(*pc) {
            self.reads.push(*slot);
        }
        self.budget.instruction(1)?;
        self.budget.instruction(searching)?;
        *pc += 2;
        self.stack.truncate(start);
        self.stack.push(found);
        Ok(true)
    }
}
