#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum MenuEvent {
    Key(u16),
    LeftDown,
    RightDown,
    OtherDown,
    LeftUp,
    RightUp,
    Moved,
    Entered,
    Exited,
    Wheel,
    Other,
}

#[derive(Clone, Copy, Debug)]
pub struct MenuContext {
    pub hover: bool,
    pub consume_outside: bool,
    pub blocks_parent: bool,
    pub window_keyboard: bool,
    pub in_menu: bool,
    pub side_panel: bool,
    pub parent_event: bool,
    pub routed: bool,
    pub expanded: bool,
    pub in_expanded: bool,
    pub top: bool,
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum MenuRoute {
    Pass,
    Swallow,
    Key { swallow_if_unhandled: bool },
    OutsideDrag,
    Close { swallow: bool },
    CloseAsync,
    CloseUnanimated { swallow: bool },
    CheckHover { swallow: bool },
}

pub fn outside_monitor(same_button: bool, drag: bool, up: bool) -> (bool, bool) {
    if !same_button {
        (false, false)
    } else if drag {
        (true, false)
    } else {
        (up, true)
    }
}

pub fn hands_off(
    blocks: bool,
    expanded: bool,
    in_expanded: bool,
    parent: bool,
    event: MenuEvent,
) -> bool {
    use MenuEvent::*;
    blocks
        && expanded
        && (in_expanded
            || parent && matches!(event, LeftDown | LeftUp | RightDown | RightUp | Key(53)))
}
pub fn route(
    event: MenuEvent,
    c: MenuContext,
    interacted: &mut bool,
    consume_keep_open: impl FnOnce() -> bool,
) -> MenuRoute {
    use MenuEvent::*;
    if c.side_panel {
        return MenuRoute::Pass;
    }
    let blocked = c.blocks_parent && c.parent_event;
    if c.routed
        && hands_off(
            c.blocks_parent,
            c.expanded,
            c.in_expanded,
            c.parent_event,
            event,
        )
    {
        return MenuRoute::Pass;
    }
    let passthrough = if blocked {
        MenuRoute::Swallow
    } else {
        MenuRoute::Pass
    };
    match event {
        Key(_) => {
            if c.parent_event && !c.window_keyboard || c.in_menu {
                MenuRoute::Key {
                    swallow_if_unhandled: blocked,
                }
            } else {
                MenuRoute::Pass
            }
        }
        LeftDown | RightDown | OtherDown => {
            if c.in_menu {
                return MenuRoute::Pass;
            }
            if c.consume_outside {
                return MenuRoute::OutsideDrag;
            }
            if c.hover {
                return MenuRoute::Close { swallow: blocked };
            }
            if event == RightDown && c.parent_event && !blocked || event == OtherDown {
                return MenuRoute::CloseUnanimated { swallow: blocked };
            }
            *interacted = true;
            passthrough
        }
        LeftUp | RightUp => {
            if event == LeftUp {
                let kept = consume_keep_open();
                if c.routed && c.top {
                    return if kept {
                        MenuRoute::Pass
                    } else {
                        MenuRoute::CloseAsync
                    };
                }
            }
            if c.in_menu {
                return MenuRoute::Pass;
            }
            if c.hover {
                return passthrough;
            }
            let was = *interacted;
            *interacted = true;
            if was {
                MenuRoute::Close { swallow: blocked }
            } else {
                passthrough
            }
        }
        Moved if !c.in_menu && c.hover => MenuRoute::CheckHover { swallow: blocked },
        Moved | Entered | Exited | Wheel => passthrough,
        Other => MenuRoute::Pass,
    }
}

#[derive(Clone, Copy, Debug, Default)]
pub struct WindowCandidate {
    pub is_self: bool,
    pub visible: bool,
    pub can_become_main: bool,
}
impl WindowCandidate {
    pub fn eligible(self) -> bool {
        !self.is_self && self.visible && self.can_become_main
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum RestoreMain {
    None,
    Previous,
    Key,
}

pub fn restore_main(
    took_main: bool,
    active: bool,
    current_is_self: bool,
    current_visible: bool,
    previous: Option<WindowCandidate>,
    key: Option<WindowCandidate>,
) -> RestoreMain {
    if !took_main || !active || !current_is_self && current_visible {
        return RestoreMain::None;
    }
    if previous.is_some_and(WindowCandidate::eligible) {
        RestoreMain::Previous
    } else if key.is_some_and(WindowCandidate::eligible) {
        RestoreMain::Key
    } else {
        RestoreMain::None
    }
}

#[derive(Default)]
pub struct KeepOpen {
    owner: Option<u64>,
}

impl KeepOpen {
    pub fn last_match<T>(owners: &[T], matches: impl Fn(&T) -> bool) -> Option<usize> {
        owners.iter().rposition(matches)
    }
    pub fn arm(&mut self, owners: &[u64], matches: impl Fn(u64) -> bool) {
        if let Some(index) = Self::last_match(owners, |id| matches(*id)) {
            self.owner = Some(owners[index]);
        }
    }
    pub fn consume(&mut self, id: u64) -> bool {
        if self.owner != Some(id) {
            return false;
        }
        self.owner = None;
        true
    }
    pub fn forget(&mut self, id: u64) {
        if self.owner == Some(id) {
            self.owner = None;
        }
    }
}

impl Default for MenuContext {
    fn default() -> Self {
        Self {
            hover: false,
            consume_outside: false,
            blocks_parent: false,
            window_keyboard: false,
            in_menu: false,
            side_panel: false,
            parent_event: false,
            routed: true,
            expanded: false,
            in_expanded: false,
            top: false,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use MenuEvent::*;

    #[test]
    fn window_dismissal_restoration_priority() {
        let candidate = WindowCandidate {
            is_self: false,
            visible: true,
            can_become_main: true,
        };
        let eligible = Some(candidate);
        let own = Some(WindowCandidate {
            is_self: true,
            ..candidate
        });
        let hidden = Some(WindowCandidate {
            visible: false,
            ..candidate
        });
        let panel = Some(WindowCandidate {
            can_become_main: false,
            ..candidate
        });
        for (took, active, current, visible, previous, key, expected) in [
            (
                false,
                true,
                true,
                true,
                eligible,
                eligible,
                RestoreMain::None,
            ),
            (
                true,
                false,
                true,
                true,
                eligible,
                eligible,
                RestoreMain::None,
            ),
            (
                true,
                true,
                false,
                true,
                eligible,
                eligible,
                RestoreMain::None,
            ),
            (
                true,
                true,
                true,
                true,
                eligible,
                eligible,
                RestoreMain::Previous,
            ),
            (true, true, false, false, hidden, eligible, RestoreMain::Key),
            (true, true, true, true, own, eligible, RestoreMain::Key),
            (true, true, true, true, panel, panel, RestoreMain::None),
            (true, true, false, false, None, own, RestoreMain::None),
        ] {
            assert_eq!(
                restore_main(took, active, current, visible, previous, key),
                expected
            );
        }
    }
    #[test]
    fn last_matching_owner_can_consume_once() {
        let mut token = KeepOpen::default();
        token.arm(&[1, 2, 3], |id| id != 3);
        assert!(!token.consume(1));
        token.arm(&[3], |_| false);
        assert!(token.consume(2));
        assert!(!token.consume(2));
        token.arm(&[4], |_| true);
        token.forget(4);
        assert!(!token.consume(1));
    }
    #[test]
    fn hands_off_top_panel_input_matrix() {
        assert!(!hands_off(false, true, true, true, LeftDown));
        assert!(!hands_off(true, false, true, true, LeftDown));
        for event in [LeftDown, Moved, Wheel, Key(0), OtherDown, Other] {
            assert!(hands_off(true, true, true, false, event));
        }
        assert!(!hands_off(true, true, false, false, LeftDown));
        for event in [LeftDown, LeftUp, RightDown, RightUp, Key(53)] {
            assert!(hands_off(true, true, false, true, event));
        }
        for event in [Key(36), OtherDown, Moved, Entered, Exited, Wheel, Other] {
            assert!(!hands_off(true, true, false, true, event));
        }
    }
    #[test]
    fn route_click_hover_and_keyboard() {
        let plain = MenuContext::default();
        let click = MenuContext {
            parent_event: true,
            ..plain
        };
        let blocked = MenuContext {
            blocks_parent: true,
            ..click
        };
        let expanded = MenuContext {
            expanded: true,
            ..blocked
        };
        let window = MenuContext {
            window_keyboard: true,
            ..plain
        };
        let consuming = MenuContext {
            consume_outside: true,
            ..plain
        };
        let mut interacted = false;
        for (event, context, expected, after) in [
            (
                LeftDown,
                MenuContext {
                    side_panel: true,
                    ..consuming
                },
                MenuRoute::Pass,
                false,
            ),
            (Key(53), expanded, MenuRoute::Pass, false),
            (
                Key(36),
                expanded,
                MenuRoute::Key {
                    swallow_if_unhandled: true,
                },
                false,
            ),
            (
                Key(53),
                MenuContext {
                    parent_event: true,
                    ..window
                },
                MenuRoute::Pass,
                false,
            ),
            (
                Key(53),
                MenuContext {
                    in_menu: true,
                    ..window
                },
                MenuRoute::Key {
                    swallow_if_unhandled: false,
                },
                false,
            ),
            (
                LeftDown,
                MenuContext {
                    in_menu: true,
                    ..consuming
                },
                MenuRoute::Pass,
                false,
            ),
            (
                LeftDown,
                MenuContext {
                    parent_event: true,
                    ..consuming
                },
                MenuRoute::OutsideDrag,
                false,
            ),
            (
                RightDown,
                click,
                MenuRoute::CloseUnanimated { swallow: false },
                false,
            ),
            (
                OtherDown,
                click,
                MenuRoute::CloseUnanimated { swallow: false },
                false,
            ),
            (
                OtherDown,
                blocked,
                MenuRoute::CloseUnanimated { swallow: true },
                false,
            ),
            (RightDown, blocked, MenuRoute::Swallow, true),
        ] {
            assert_eq!(route(event, context, &mut interacted, || false), expected);
            assert_eq!(interacted, after);
        }
        interacted = false;
        assert_eq!(
            route(LeftDown, click, &mut interacted, || false),
            MenuRoute::Pass
        );
        assert!(interacted);
        interacted = false;
        assert_eq!(
            route(
                LeftDown,
                MenuContext {
                    hover: true,
                    ..blocked
                },
                &mut interacted,
                || false
            ),
            MenuRoute::Close { swallow: true }
        );
        assert!(!interacted);
    }
    #[test]
    fn mouse_up_keep_open_and_monitor() {
        let mut token = KeepOpen::default();
        token.arm(&[1], |_| true);
        let mut interacted = false;
        let top = MenuContext {
            in_menu: true,
            top: true,
            ..Default::default()
        };
        for expected in [MenuRoute::Pass, MenuRoute::CloseAsync] {
            assert_eq!(
                route(LeftUp, top, &mut interacted, || token.consume(1)),
                expected
            );
        }
        assert!(!interacted);
        let click = MenuContext {
            parent_event: true,
            ..Default::default()
        };
        token.arm(&[1], |_| true);
        assert_eq!(
            route(RightUp, click, &mut interacted, || token.consume(1)),
            MenuRoute::Pass
        );
        assert!(interacted);
        assert!(token.consume(1));
        token.arm(&[1], |_| true);
        assert_eq!(
            route(LeftUp, click, &mut interacted, || token.consume(1)),
            MenuRoute::Close { swallow: false }
        );
        assert!(!token.consume(1));
        let hover = MenuContext {
            hover: true,
            blocks_parent: true,
            ..click
        };
        for (event, c, expected) in [
            (LeftUp, hover, MenuRoute::Swallow),
            (Moved, hover, MenuRoute::CheckHover { swallow: true }),
            (
                Moved,
                MenuContext {
                    hover: true,
                    in_menu: true,
                    ..Default::default()
                },
                MenuRoute::Pass,
            ),
            (Moved, click, MenuRoute::Pass),
            (Wheel, hover, MenuRoute::Swallow),
            (Entered, hover, MenuRoute::Swallow),
            (Exited, click, MenuRoute::Pass),
            (Other, hover, MenuRoute::Pass),
        ] {
            assert_eq!(route(event, c, &mut interacted, || false), expected);
        }
        assert_eq!(outside_monitor(false, true, false), (false, false));
        assert_eq!(outside_monitor(true, true, false), (true, false));
        assert_eq!(outside_monitor(true, false, true), (true, true));
        assert_eq!(outside_monitor(true, false, false), (false, true));
    }
}
