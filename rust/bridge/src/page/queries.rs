use super::{PageHandle, find, frame::Writer, host, number};
use loom_runtime::{controls::Point, session::Input};

pub(super) fn query(id: u64, request: &[Input<'_>]) -> Option<Vec<u8>> {
    let handle = find::<PageHandle>(id)?;
    let mut guard = handle.try_lock().ok()?;
    let live = guard.as_mut()?;
    let page = &mut live.page;
    let mut w = Writer(Vec::new());
    match *request {
        [Input::Text("native"), Input::List(kinds), ..] => {
            let mut wanted = [false; 256];
            for &kind in kinds {
                let Input::Int(k) = kind else { return None };
                *wanted.get_mut(usize::try_from(k).ok()?)? = true;
            }
            let snapshot = page.snapshot().ok()?;
            let protected = match &request[2..] {
                [] => &[][..],
                [Input::List(nodes)] => *nodes,
                _ => return None,
            };
            let instances = snapshot.session.instances();
            let field = !protected.is_empty() && instances.iter().any(|i| {
                i.kind == loom_runtime::layout::tree::Kind::TextField as u8 &&
                    protected.iter().any(|n| matches!(n, Input::Int(node) if *node == i64::from(i.node.0)))
            });
            let other = instances.iter().any(|i| wanted[usize::from(i.kind)]);
            w.byte(if field { 2 } else { other.into() })?;
        }
        [Input::Text("fieldOrder")] => {
            for item in page.snapshot().ok()?.session.instances() {
                if item.kind == loom_runtime::layout::tree::Kind::TextField as u8 {
                    w.put(&item.identity.0.to_le_bytes())?;
                }
            }
        }
        [Input::Text("field"), Input::Int(instance)] => {
            let at = u32::try_from(instance).ok()?;
            let session = page.snapshot().ok()?.session;
            let item = session.instances().get(at as usize)?;
            if item.kind != loom_runtime::layout::tree::Kind::TextField as u8 {
                return None;
            }
            let locals = session.instance_locals(at)?;
            w.u32(item.node.0)?;
            w.count(locals.len())?;
            for &value in locals {
                w.value(session.values(), value, 0)?;
            }
        }
        [Input::Text("foreground"), x, y] => {
            w.byte(page.foreground_hit(Point { x: number(x)?, y: number(y)? }).ok()?.into())?;
        }
        [Input::Text("dropShield"), x, y, width, height] => {
            let area = loom_runtime::model::Frame { x: number(x)?, y: number(y)?, width: number(width)?, height: number(height)? };
            if let Some(shield) = page.drop_shield(area).ok()? {
                w.byte(shield.kinds.bits())?;
                w.floats(&[shield.area.x, shield.area.y, shield.area.width, shield.area.height])?;
            }
        }
        [Input::Text("namedPin"), Input::Text(name)] => {
            let at = page.named_instance(name)?;
            w.put(&page.snapshot().ok()?.session.instances().get(at as usize)?.identity.0.to_le_bytes())?;
        }
        [Input::Text("pinEntries")] => {
            let session = page.snapshot().ok()?.session;
            let pins = session.instances().iter().enumerate().filter_map(|(at, instance)| {
                let props = instance.properties.slice(session.properties())?;
                let spec = props.iter().rev().find(|p| p.key == 292 && p.action.is_none())?.value;
                (spec != loom_runtime::model::Value::Null).then_some((at as u32, spec))
            }).collect::<Vec<_>>();
            w.count(pins.len())?;
            for (at, spec) in pins {
                let f = page.original_pin_frame(at).ok()?;
                let session = page.snapshot().ok()?.session;
                let instance = session.instances().get(at as usize)?;
                instance.parent?;
                w.put(&instance.identity.0.to_le_bytes())?;
                w.u32(instance.node.0)?;
                w.u32(crate::mac_display::name(session.instances(), at as usize))?;
                w.floats(&[f.x, f.y, f.width, f.height])?;
                w.value(session.values(), spec, 0)?;
            }
        }
        [Input::Text("positionPins"), Input::List(entries)] => {
            let pins = entries.iter().map(|&entry| {
                let Input::List(&[Input::Int(id), shift]) = entry else { return None };
                Some((loom_runtime::identity::InstanceId(id as u64), number(shift)?))
            }).collect::<Option<std::collections::HashMap<_,_>>>()?;
            page.position_pins(pins).ok()?;
            w.byte(1)?;
        }
        [Input::Text("captureMoves"), slot, field, Input::List(keys)] => {
            live.moves.capture(page, slot, field, keys, &mut w)?;
        }
        [Input::Text("presentMoves"), Input::Bool(throughout)] => {
            live.moves.present(page, throughout, &mut w)?;
        }
        [Input::Text("control"), x, y] => {
            let point = Point { x: number(x)?, y: number(y)? };
            w.byte(page.control_hit(point).ok()?.is_some().into())?;
        }
        [Input::Text(kind @ ("tap" | "menu" | "menuText")), x, y] => {
            let point = Point { x: number(x)?, y: number(y)? };
            let hit = match kind {
                "tap" => page.control_hit(point),
                _ => page.context_hit(point, kind == "menuText"),
            }.ok()??;
            let at = hit.instance;
            let frame = page.control_frame(at).ok()?;
            let session = page.snapshot().ok()?.session;
            let item = session.instances().get(at as usize)?;
            let locals = session.instance_locals(at)?;
            w.put(&item.identity.0.to_le_bytes())?;
            w.u32(item.node.0)?;
            w.floats(&[hit.point.x, hit.point.y, frame.x, frame.y, frame.width, frame.height])?;
            w.count(locals.len())?;
            for &value in locals {
                w.value(session.values(), value, 0)?;
            }
            host::append_element(session, at, &mut w.0)?;
        }
        [Input::Text("cursor"), x, y, Input::Bool(buttons), Input::Bool(hidden), action,
            Input::Bool(link), Input::Bool(field), Input::Bool(selectable)] => {
            let action = match action {
                Input::Text(s) => Some(s),
                Input::Null => None,
                _ => return None,
            };
            let shape = loom_runtime::controls::hover::over_text(hidden, || action, || link, field, || selectable);
            let point = Point { x: number(x)?, y: number(y)? };
            w.string(match shape {
                Some(name) => name,
                None => page.cursor_at(point, buttons).ok()??,
            })?;
        }
        [Input::Text("text"), x, y] => {
            let point = Point { x: number(x)?, y: number(y)? };
            let hit = page.text_hit(point).ok()??;
            let snapshot = page.snapshot().ok()?;
            let item = snapshot.session.instances().get(hit.instance as usize)?;
            w.u32(item.node.0)?;
            w.floats(&[hit.point.x, hit.point.y])?;
        }
        [Input::Text("read")] => {
            use loom_runtime::access::Role;
            for node in page.read_accessibility().ok()? {
                if node.parent.is_some() || node.number.is_some() || node.value.is_some() || node.on.is_some() {
                    return None;
                }
                let role = match node.role {
                    Role::Button => 1,
                    Role::StaticText => 2,
                    _ => return None,
                };
                let item = page.snapshot().ok()?.session.instances().get(node.instance as usize)?;
                w.put(&item.identity.0.to_le_bytes())?;
                w.byte(role)?;
                w.byte(node.enabled.into())?;
                w.string(&node.label)?;
                w.string(&node.help)?;
                let f = page.control_frame(node.instance).ok()?;
                w.floats(&[f.x, f.y, f.width, f.height])?;
            }
        }
        [Input::Text("tooltips"), x, y, width, height, scroll, distance] => {
            let clip = loom_runtime::model::Frame { x: number(x)?, y: number(y)?, width: number(width)?, height: number(height)? };
            let slide = match scroll {
                Input::Null => None,
                Input::Int(index) => Some((u32::try_from(index).ok()?, number(distance)?)),
                _ => return None,
            };
            let regions = page.slid_tooltip_regions(clip, slide).ok()?;
            w.count(regions.len())?;
            for region in regions {
                let f = region.rect;
                w.floats(&[f.x, f.y, f.width, f.height])?;
                w.string(&region.text)?;
            }
        }
        [Input::Text("pinRows"), Input::Int(instance)] => {
            let snapshot = page.snapshot().ok()?;
            let scroll = snapshot.layout.element(usize::try_from(instance).ok()?)?;
            let (list, origin, rows) = snapshot.layout.pin_rows(scroll)?;
            w.floats(&[origin])?;
            w.count(rows.offsets.len())?;
            let end = rows.offsets.len().try_into().ok()?;
            let estimate = rows.resolved_estimate();
            for (&offset, &height) in rows.offsets.iter().zip(&rows.heights) {
                w.floats(&[offset, loom_runtime::layout::rows::known(height, estimate)])?;
            }
            page.with_session(|session| session.with_row_keys(list, 0..end, |values, keys| {
                keys.iter().try_for_each(|&key| w.value(values, key, 0))
            })).ok()??;
        }
        [Input::Text("rows"), Input::Int(instance), slide] => {
            let snapshot = page.snapshot().ok()?;
            let scroll = snapshot.layout.element(usize::try_from(instance).ok()?)?;
            let (node, range) = snapshot.layout.visible_rows(scroll, number(slide)?)?;
            w.u32(node)?;
            w.count(range.start)?;
            w.count(range.end)?;
        }
        [Input::Text("contains"), Input::Text(name), Input::Bool(pending)] => {
            w.byte(page.snapshot().ok()?.session.may_have_element(name, pending).ok()?.into())?;
        }
        [Input::Text("openingFrames")] => {
            use loom_runtime::layout::tree::bit;
            let snapshot = page.snapshot().ok()?;
            let tree = &snapshot.layout.layout.tree;
            let mut lazy = None;
            for (at, item) in snapshot.session.instances().iter().enumerate() {
                if let Some(list) = lazy {
                    if item.parent.is_some_and(|parent| parent >= list) {
                        continue;
                    }
                    lazy = None;
                }
                let element = snapshot.layout.element(at)?;
                if !tree.is_live(element) {
                    return None;
                }
                let node = tree.n(element);
                if tree.is_lazy(element) {
                    lazy = Some(at as u32);
                }
                w.u32(item.node.0)?;
                w.byte(item.kind)?;
                w.byte(u8::from(node.has(bit::RTL)) | u8::from(node.has(bit::MIRRORED)) << 1)?;
                w.u32(u32::from(node.choice))?;
                let f = node.frame;
                w.floats(&[f.x, f.y, f.width, f.height])?;
            }
        }
        [Input::Text("frame"), Input::Text(name)] => {
            let at = page.named_instance(name)?;
            let f = page.control_frame(at).ok()?;
            w.floats(&[f.x, f.y, f.width, f.height])?;
        }
        [Input::Text("style"), Input::Text(name)] => {
            let at = page.named_instance(name)?;
            let snapshot = page.snapshot().ok()?;
            host::append_element(snapshot.session, at, &mut w.0)?;
        }
        [Input::Text("keyframes"), Input::Text(name)] => {
            let at = page.named_instance(name)?;
            let session = page.snapshot().ok()?.session;
            let item = session.instances().get(at as usize)?;
            let props = item.properties.slice(session.properties())?;
            let frames = props.iter().rev().find(|p| p.key == host::KEYFRAMES_KEY)?;
            w.value(session.values(), frames.value, 0)?;
        }
        _ => return None,
    }
    Some(w.0)
}

#[test]
fn context_hits_keep_the_local_point_and_skip_disabled_rows() {
    let id = super::motion_tests::test_page(r#"state hits = 0
VStack(spacing: 0) {
    Rect().frame(width: 80, height: 40).onMenu { hits += 1 }
    Rect().frame(width: 80, height: 40).onMenu { hits += 1 }.disabled(true)
}"#);
    let hit = |y| query(id, &[Input::Text("menu"), Input::Int(202), Input::Int(y)]);
    let bytes = hit(649).unwrap();
    assert_eq!(f64::from_le_bytes(bytes[12..20].try_into().unwrap()), 32.);
    assert_eq!(f64::from_le_bytes(bytes[20..28].try_into().unwrap()), 9.);
    assert!(hit(692).is_none());
    assert!(crate::free(id));
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::page::motion_tests::test_page;

    #[test]
    fn opening_frames_leave_out_lazy_rows_and_keep_following_siblings() {
        let id = test_page("VStack { ScrollView { List { for i in range(200) key i { Rect().frame(height: 30) } } }.frame(height: 90)\nRect().frame(width: 20, height: 10) }");
        let frames = query(id, &[Input::Text("openingFrames")]).unwrap();
        let records = frames.chunks_exact(42);
        assert!(records.remainder().is_empty());
        let kinds = records.map(|row| row[4]).collect::<Vec<_>>();
        assert_eq!(kinds, [0, 12, 13, 16, 17]);
        let tail = &frames[frames.len() - 16..];
        assert_eq!(f64::from_le_bytes(tail[..8].try_into().unwrap()), 20.0);
        assert_eq!(f64::from_le_bytes(tail[8..].try_into().unwrap()), 10.0);
        assert!(crate::free(id));
    }
}

#[test]
fn cursor_uses_text_before_button_and_host_cursor_targets() {
    let id = super::motion_tests::test_page(r#"state hits = 0
Rect().frame(width: 80, height: 40).onTap { hits += 1 }"#);
    let hit = |buttons, hidden, action, link, selectable| {
        query(id, &[Input::Text("cursor"), Input::Int(202), Input::Int(680),
            Input::Bool(buttons), Input::Bool(hidden), action, Input::Bool(link),
            Input::Bool(false), Input::Bool(selectable)]).map(|v| v[4..].to_vec())
    };
    assert!(hit(false, false, Input::Null, false, false).is_none());
    assert_eq!(hit(true, false, Input::Null, false, false).unwrap(), b"pointingHand");
    assert_eq!(hit(true, false, Input::Null, false, true).unwrap(), b"iBeam");
    assert_eq!(hit(true, false, Input::Text("iBeam"), true, true).unwrap(), b"iBeam");
    assert_eq!(hit(true, true, Input::Text("iBeam"), false, true).unwrap(), b"pointingHand");
    assert!(crate::free(id));
}
