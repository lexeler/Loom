use super::{Snapshot, Span, TREE};
use gpui::accesskit::{Node, NodeId, Rect, Role, TextDirection, TextPosition, TextSelection};
use safer_ffi::prelude::*;

const JOINS: u32 = 1;
const BACKWARDS: u32 = 1 << 1;
const MEASURED: u32 = 1 << 2;

const MIN_SHRUNK_RUNS: usize = 16;
const MIN_SHRUNK_CHARACTERS: usize = 256;

#[derive_ReprC]
#[repr(C)]
#[derive(Clone, Copy, PartialEq)]
pub struct LoomAccessRun {
    x: f32,
    y: f32,
    w: f32,
    h: f32,
    flags: u32,
}

#[derive(Clone, Copy, PartialEq)]
struct Character {
    bytes: u8,
    starts_word: bool,
    x: f32,
    width: f32,
}

#[derive(Clone, Copy, PartialEq)]
struct Run {
    node: usize,
    info: LoomAccessRun,
    characters: Span,
    bytes: Span,
}

#[derive(Clone, Copy, PartialEq, Eq)]
struct Position {
    run: u32,
    character: u32,
}

#[derive(Clone, Copy, PartialEq, Eq)]
struct Selection {
    node: usize,
    anchor: Position,
    caret: Position,
}

#[derive(Default, PartialEq)]
pub(super) struct Runs {
    runs: Vec<Run>,
    characters: Vec<Character>,
    selections: Vec<Selection>,
}

impl Runs {
    pub(super) fn clear(&mut self) {
        self.runs.clear();
        self.characters.clear();
        self.selections.clear();
    }

    pub(super) fn copy_from(&mut self, other: &Self) {
        self.clear();
        self.runs.extend_from_slice(&other.runs);
        self.characters.extend_from_slice(&other.characters);
        self.selections.extend_from_slice(&other.selections);
    }

    pub(super) fn used_bytes(&self) -> usize {
        self.runs.len() * size_of::<Run>()
            + self.characters.len() * size_of::<Character>()
            + self.selections.len() * size_of::<Selection>()
    }

    pub(super) fn capacity_bytes(&self) -> usize {
        self.runs.capacity() * size_of::<Run>()
            + self.characters.capacity() * size_of::<Character>()
            + self.selections.capacity() * size_of::<Selection>()
    }

    pub(super) fn shrink_to_used(&mut self) {
        self.runs.shrink_to(self.runs.len().max(MIN_SHRUNK_RUNS));
        self.characters
            .shrink_to(self.characters.len().max(MIN_SHRUNK_CHARACTERS));
        self.selections.shrink_to(self.selections.len().max(1));
    }

    fn of(&self, node: usize) -> &[Run] {
        let start = self.runs.partition_point(|run| run.node < node);
        let end = self.runs.partition_point(|run| run.node <= node);
        &self.runs[start..end]
    }

    fn characters(&self, run: &Run) -> &[Character] {
        &self.characters[run.characters.start as usize..run.characters.end as usize]
    }

    fn position(&self, runs: &[Run], ids: &[NodeId], at: Position) -> Option<TextPosition> {
        let run = at.run as usize;
        let count = self.characters(runs.get(run)?).len();
        Some(TextPosition {
            node: *ids.get(run)?,
            character_index: (at.character as usize).min(count),
        })
    }
}

impl Snapshot {
    fn push_run(&mut self, info: LoomAccessRun) {
        let (Some(node), Ok(first)) = (
            self.nodes.len().checked_sub(1),
            u32::try_from(self.runs.characters.len()),
        ) else {
            return;
        };
        let start = match self.runs.runs.last() {
            Some(last) if last.node == node => last.bytes.end,
            _ => self.nodes[node].value.start,
        };
        self.runs.runs.push(Run {
            node,
            info,
            characters: Span { start: first, end: first },
            bytes: Span { start, end: start },
        });
    }

    fn push_character(&mut self, character: Character) {
        let Some(run) = self.runs.runs.last_mut() else {
            return;
        };
        run.characters.end += 1;
        run.bytes.end += u32::from(character.bytes);
        self.runs.characters.push(character);
    }

    fn select(&mut self, anchor: Position, caret: Position) {
        if let Some(node) = self.nodes.len().checked_sub(1) {
            self.runs.selections.push(Selection { node, anchor, caret });
        }
    }

    fn readable_runs(&self, node: usize) -> &[Run] {
        let runs = self.runs.of(node);
        let value = self.nodes[node].value;
        let covers = runs.last().is_some_and(|run| run.bytes.end == value.end);
        let splits = |run: &Run| {
            let mut at = run.bytes.start as usize;
            self.runs.characters(run).iter().all(|character| {
                at += usize::from(character.bytes);
                self.text.is_char_boundary(at)
            })
        };
        if covers && runs.iter().all(splits) { runs } else { &[] }
    }

    pub(super) fn add_runs(
        &self,
        index: usize,
        node: &mut Node,
        scale: f64,
        id: impl Fn(usize) -> NodeId,
    ) -> Vec<(NodeId, Node)> {
        let runs = self.readable_runs(index);
        if runs.is_empty() {
            return vec![];
        }
        let ids: Vec<NodeId> = (0..runs.len()).map(id).collect();
        let joins = |run: usize| runs.get(run).is_some_and(|run| run.info.flags & JOINS != 0);
        let described = runs.iter().enumerate().map(|(at, run)| {
            let mut made = self.run_node(run, scale);
            if at > 0 && joins(at) {
                made.set_previous_on_line(ids[at - 1]);
            }
            if joins(at + 1) {
                made.set_next_on_line(ids[at + 1]);
            }
            (ids[at], made)
        });
        let described = described.collect();
        let selection = self.runs.selections.iter().find(|s| s.node == index);
        if let Some(selection) = selection
            && let Some(anchor) = self.runs.position(runs, &ids, selection.anchor)
            && let Some(focus) = self.runs.position(runs, &ids, selection.caret)
        {
            node.set_text_selection(TextSelection { anchor, focus });
        }
        node.set_children(ids);
        described
    }

    fn run_node(&self, run: &Run, scale: f64) -> Node {
        let characters = self.runs.characters(run);
        let mut node = Node::new(Role::TextRun);
        node.set_value(self.str(run.bytes));
        node.set_character_lengths(characters.iter().map(|c| c.bytes).collect::<Vec<_>>());
        node.set_word_starts(
            characters
                .iter()
                .enumerate()
                .filter(|(_, character)| character.starts_word)
                .filter_map(|(at, _)| u8::try_from(at).ok())
                .collect::<Vec<_>>(),
        );
        let info = run.info;
        if info.flags & MEASURED != 0 {
            let (x, y) = (f64::from(info.x), f64::from(info.y));
            node.set_bounds(Rect::new(
                x * scale,
                y * scale,
                (x + f64::from(info.w)) * scale,
                (y + f64::from(info.h)) * scale,
            ));
            node.set_text_direction(if info.flags & BACKWARDS != 0 {
                TextDirection::RightToLeft
            } else {
                TextDirection::LeftToRight
            });
            let scaled = |value: f32| (f64::from(value) * scale) as f32;
            node.set_character_positions(characters.iter().map(|c| scaled(c.x)).collect::<Vec<_>>());
            node.set_character_widths(characters.iter().map(|c| scaled(c.width)).collect::<Vec<_>>());
        }
        node
    }
}

#[derive(Clone, Copy)]
pub(super) struct RunId {
    pub(super) id: NodeId,
    pub(super) node: usize,
    pub(super) run: usize,
}

pub(super) fn chosen(ids: &[RunId], node: usize, selection: &TextSelection) -> Option<String> {
    let place = |at: &TextPosition| {
        let run = ids.iter().find(|run| run.id == at.node && run.node == node)?.run;
        Some(format!("{run} {}", at.character_index))
    };
    Some(format!("{} {}", place(&selection.anchor)?, place(&selection.focus)?))
}

#[ffi_export]
pub fn loom_access_run(info: LoomAccessRun) {
    TREE.with_borrow_mut(|tree| tree.current.push_run(info));
}

#[ffi_export]
pub fn loom_access_character(bytes: u8, starts_word: bool, x: f32, width: f32) {
    TREE.with_borrow_mut(|tree| {
        tree.current.push_character(Character {
            bytes,
            starts_word,
            x,
            width,
        });
    });
}

#[ffi_export]
pub fn loom_access_selection(anchor_run: u32, anchor_character: u32, run: u32, character: u32) {
    TREE.with_borrow_mut(|tree| {
        tree.current.select(
            Position {
                run: anchor_run,
                character: anchor_character,
            },
            Position { run, character },
        );
    });
}

#[cfg(test)]
mod tests {
    use super::super::{DISABLED, EDIT, FOCUSED, LoomAccessNode, SELECT, supported_actions};
    use super::*;
    use gpui::AccessibleAction;

    const VALUE: &str = "ab cd\nשל";

    fn info(role: u32, flags: u32) -> LoomAccessNode {
        LoomAccessNode { x: 10., y: 20., w: 100., h: 40., role, flags, value: 0., low: 0., high: 0. }
    }

    fn run(flags: u32) -> LoomAccessRun {
        LoomAccessRun { x: 10., y: 20., w: 30., h: 16., flags }
    }

    fn letter(bytes: u8, starts_word: bool, x: f32) -> Character {
        Character { bytes, starts_word, x, width: 10. }
    }

    fn write(snapshot: &mut Snapshot, caret: u32) {
        snapshot.push_node((3, 0), info(4, 0), "Before", "", "");
        snapshot.push_node((7, 0), info(11, EDIT | FOCUSED | SELECT), "Note", VALUE, "");
        snapshot.push_run(run(MEASURED));
        [letter(1, true, 0.), letter(1, false, 10.), letter(1, false, 20.)].into_iter().for_each(|c| snapshot.push_character(c));
        snapshot.push_run(run(JOINS));
        [letter(1, true, 0.), letter(1, false, 0.), letter(1, false, 0.)].into_iter().for_each(|c| snapshot.push_character(c));
        snapshot.push_run(run(MEASURED | BACKWARDS));
        [letter(2, true, 0.), letter(2, false, 10.)].into_iter().for_each(|c| snapshot.push_character(c));
        snapshot.select(Position { run: 0, character: 1 }, Position { run: 2, character: caret });
        snapshot.push_node((9, 0), info(1, 0), "After", "", "");
    }

    fn described(snapshot: &Snapshot, index: usize) -> (Node, Vec<(NodeId, Node)>) {
        let mut node = Node::new(Role::TextInput);
        let runs = snapshot.add_runs(index, &mut node, 2., |run| NodeId(100 + run as u64));
        (node, runs)
    }

    #[test]
    fn runs_name_their_text_words_neighbours_and_places() {
        let mut snapshot = Snapshot::default();
        write(&mut snapshot, 1);
        let (field, runs) = described(&snapshot, 1);
        let ids = [NodeId(100), NodeId(101), NodeId(102)];
        assert_eq!(field.children(), ids);
        assert_eq!(runs.iter().map(|(id, _)| *id).collect::<Vec<_>>(), ids);
        let runs: Vec<Node> = runs.into_iter().map(|(_, run)| run).collect();
        assert!(runs.iter().all(|run| run.role() == Role::TextRun));
        assert_eq!(runs.iter().filter_map(Node::value).collect::<Vec<_>>(), ["ab ", "cd\n", "של"]);
        assert_eq!(runs.iter().map(Node::character_lengths).collect::<Vec<_>>(), [&[1, 1, 1][..], &[1, 1, 1], &[2, 2]]);
        assert_eq!(runs.iter().map(Node::word_starts).collect::<Vec<_>>(), [&[0][..], &[0], &[0]]);
        assert_eq!(runs.iter().map(Node::next_on_line).collect::<Vec<_>>(), [Some(ids[1]), None, None]);
        assert_eq!(runs.iter().map(Node::previous_on_line).collect::<Vec<_>>(), [None, Some(ids[0]), None]);
        assert_eq!(runs[0].bounds(), Some(Rect::new(20., 40., 80., 72.)));
        assert_eq!(runs[0].character_positions(), Some(&[0., 20., 40.][..]));
        assert_eq!(runs[0].character_widths(), Some(&[20.; 3][..]));
        assert_eq!((runs[1].bounds(), runs[1].character_positions()), (None, None));
        assert_eq!(
            runs.iter().map(Node::text_direction).collect::<Vec<_>>(),
            [Some(TextDirection::LeftToRight), None, Some(TextDirection::RightToLeft)]
        );
        assert_eq!(
            field.text_selection(),
            Some(&TextSelection {
                anchor: TextPosition { node: ids[0], character_index: 1 },
                focus: TextPosition { node: ids[2], character_index: 1 },
            })
        );
        assert!(described(&snapshot, 0).1.is_empty() && described(&snapshot, 2).1.is_empty());
    }

    #[test]
    fn a_moved_caret_changes_the_screen_and_a_copy_does_not() {
        let (mut one, mut same, mut moved) = (Snapshot::default(), Snapshot::default(), Snapshot::default());
        write(&mut one, 1);
        write(&mut moved, 2);
        assert!(one != moved);
        same.copy_from(&one);
        assert!(one == same);
        assert!(same.used_bytes() >= 3 * size_of::<Run>() + 8 * size_of::<Character>());
        same.clear();
        assert_eq!(same.used_bytes(), 0);
    }

    #[test]
    fn runs_that_do_not_cover_the_value_are_left_out() {
        for lengths in [&[1, 1][..], &[1, 1, 1], &[1, 2, 1], &[]] {
            let mut snapshot = Snapshot::default();
            snapshot.push_node((7, 0), info(10, SELECT), "Name", "aя", "");
            snapshot.push_run(run(0));
            lengths.iter().for_each(|&bytes| snapshot.push_character(letter(bytes, false, 0.)));
            snapshot.select(Position { run: 0, character: 0 }, Position { run: 0, character: 0 });
            let (field, runs) = described(&snapshot, 0);
            assert!(runs.is_empty(), "{lengths:?}");
            assert_eq!((field.children().len(), field.text_selection()), (0, None));
        }
    }

    #[test]
    fn an_empty_field_keeps_a_run_and_a_caret_beyond_its_text_is_held() {
        let mut snapshot = Snapshot::default();
        snapshot.push_node((7, 0), info(10, SELECT), "Name", "", "");
        snapshot.push_run(run(0));
        snapshot.select(Position { run: 0, character: 4 }, Position { run: 0, character: 0 });
        let (field, runs) = described(&snapshot, 0);
        assert_eq!((runs.len(), runs[0].1.value()), (1, Some("")));
        let place = TextPosition { node: NodeId(100), character_index: 0 };
        assert_eq!(field.text_selection(), Some(&TextSelection { anchor: place, focus: place }));
        snapshot.select(Position { run: 1, character: 0 }, Position { run: 0, character: 0 });
        snapshot.runs.selections.remove(0);
        assert_eq!(described(&snapshot, 0).0.text_selection(), None);
    }

    #[test]
    fn a_selection_is_the_ninth_action_and_a_disabled_field_refuses_it() {
        let select = (8, AccessibleAction::SetTextSelection);
        assert!(supported_actions(EDIT | SELECT, false).any(|action| action == select));
        assert!(!supported_actions(EDIT, false).any(|action| action == select));
        assert!(!supported_actions(EDIT | SELECT | DISABLED, false).any(|action| action == select));
    }

    #[test]
    fn a_chosen_position_is_known_by_its_field_and_run() {
        let ids = [(5, 0, 0), (6, 1, 0), (7, 1, 1)].map(|(id, node, run)| RunId { id: NodeId(id), node, run });
        let at = |id, character_index| TextPosition { node: NodeId(id), character_index };
        let choice = |node, anchor, focus| chosen(&ids, node, &TextSelection { anchor, focus });
        assert_eq!(choice(1, at(7, 2), at(6, 0)).as_deref(), Some("1 2 0 0"));
        assert_eq!(choice(1, at(7, 2), at(5, 0)), None);
        assert_eq!(choice(0, at(9, 0), at(5, 0)), None);
    }

    #[cfg(feature = "capture")]
    #[test]
    fn every_run_of_a_drawn_field_has_one_parent() {
        use crate::desktop::{media, surface, window};
        use gpui::{TestAppContext, VisualTestContext, px, size};

        extern "C" fn frame(_: f32, _: f32, _: f32, _: f64) {
            TREE.with_borrow_mut(|tree| {
                if tree.updating {
                    write(&mut tree.current, 1);
                }
            });
        }
        extern "C" fn mouse(_: u32, _: f32, _: f32, _: u32, _: u32, _: u32) {}
        extern "C" fn scroll(_: f32, _: f32, _: f32, _: f32, _: bool) {}
        extern "C" fn key(_: u32, _: u32, _: u32) {}

        let _guard = media::tests::exclusive();
        window::forget();
        surface::recycle();
        window::install_hooks(frame, mouse, scroll, key);
        let mut cx = TestAppContext::builder().with_text_system(gpui_platform::current_text_system()).build();
        let handle = cx.open_window(size(px(480.), px(320.)), window::screen_view);
        let mut visual = VisualTestContext::from_window(handle.into(), &cx);
        visual.simulate_accessibility_activation();
        let nodes = visual.update(|window, cx| {
            window.set_a11y_debug_capture(true);
            window.activate_window();
            window.draw(cx).clear(cx);
            window.last_a11y_tree_update().map(|update| update.nodes.clone()).unwrap_or_default()
        });
        let parents = |id: NodeId| nodes.iter().filter(|(_, node)| node.children().contains(&id)).map(|(id, _)| *id).collect::<Vec<_>>();
        let (field, _) = nodes.iter().find(|(_, node)| node.label() == Some("Note")).expect("the field");
        let runs: Vec<_> = nodes.iter().filter(|(_, node)| node.role() == Role::TextRun).collect();
        assert_eq!(runs.len(), 3);
        assert!(runs.iter().all(|(id, _)| parents(*id) == [*field]));
        let [group] = parents(*field)[..] else { panic!("the field has one parent") };
        let (_, group) = nodes.iter().find(|(id, _)| *id == group).expect("the group");
        assert_eq!(group.children().len(), 3);
        TREE.with_borrow(|tree| {
            assert_eq!(tree.ids, group.children());
            assert_eq!(tree.run_ids.iter().map(|run| (run.id, run.node, run.run)).collect::<Vec<_>>(), runs.iter().enumerate().map(|(at, (id, _))| (*id, 1, at)).collect::<Vec<_>>());
        });
        drop(visual);
        drop(cx);
        window::forget();
        surface::recycle();
    }
}
