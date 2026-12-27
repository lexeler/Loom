#![forbid(unsafe_code)]

use loom_render::{
    Frame,
    list::{Error, PathStyle, Trust},
    vector::{VectorDrawing, VectorPaint, VectorPicture},
};

fn source() -> VectorPicture<'static> {
    let mut source = VectorPicture {
        view_box: [-1., -2., 10., 5.],
        verbs: vec![0, 1, 1, 4].into(),
        ..Default::default()
    };
    source.nodes.to_mut().resize_with(3, Default::default);
    let nodes = source.nodes.to_mut();
    nodes[0].end = 2;
    nodes[0].transform = 0;
    nodes[0].is_group = true;
    nodes[0].opacity = 0.5;
    nodes[1].end = 2;
    nodes[1].verb_count = 4;
    nodes[1].fill_opacity = 0.25;
    nodes[1].fill = VectorPaint::Color(0xabcdef80);
    nodes[1].is_even_odd = true;
    nodes[2].end = 3;
    nodes[2].verb_count = 4;
    nodes[2].fill = VectorPaint::None;
    nodes[2].stroke = VectorPaint::Current;
    nodes[2].stroke_width = 1.25;
    nodes[2].dash_count = 2;
    for v in [0., 0., 3., 5., 4., 1.] {
        source.points.push(v);
    }
    for v in [1., 0., 0., 1., 3., 4.] {
        source.transforms.push(v);
    }
    for v in [1.5, 2.] {
        source.dashes.push(v);
    }
    source
}
const FRAME: Frame = Frame {
    x: 4.,
    y: 6.,
    width: 20.,
    height: 20.,
};

#[test]
fn groups_restore_transform_and_opacity_before_dashed_stroke() {
    let picture = source();
    let drawing =
        VectorDrawing::new(&picture, FRAME, [0., 1., 0., 0.5], None, Trust::Untrusted).unwrap();
    let list = drawing.list();
    assert_eq!(list.commands.len(), 2);
    assert_eq!(list.verbs.as_ptr(), picture.verbs.as_ptr());
    assert_eq!(list.paths[0].transform.apply(-1., -2.), (10., 19.));
    assert_eq!(list.paths[0].color, 0xabcdef10);
    assert!(matches!(
        list.paths[0].style,
        PathStyle::Fill { even_odd: true }
    ));
    assert_eq!(list.paths[1].transform.apply(-1., -2.), (4., 11.));
    assert_eq!(list.paths[1].color, 0x00ff0080);
    let PathStyle::Stroke { width, dash, .. } = list.paths[1].style else {
        panic!()
    };
    assert_eq!(width, 2.5);
    assert_eq!(dash.slice(list.dashes).unwrap(), [3., 4.]);
}

#[test]
fn slice_alignment_and_tint_keep_original_alpha() {
    let mut picture = source();
    picture.align = 9;
    picture.is_slice = true;
    let drawing = VectorDrawing::new(
        &picture,
        FRAME,
        [0.; 4],
        Some([1., 0., 0., 0.5]),
        Trust::App,
    )
    .unwrap();
    let list = drawing.list();
    assert_eq!(list.paths[0].color, 0xff000008);
    assert_eq!(list.paths[1].color, 0xff000080);
    assert_eq!(list.paths[1].transform.apply(9., 3.), (24., 26.));
    let invisible =
        VectorDrawing::new(&picture, FRAME, [1.; 4], Some([0.; 4]), Trust::App).unwrap();
    assert!(invisible.list().commands.is_empty());
}

#[test]
fn reject_bad_paths_and_unbounded_references_at_preparation() {
    let mut picture = source();
    picture.nodes.to_mut()[2].point_start = 2;
    assert!(matches!(
        VectorDrawing::new(&picture, FRAME, [1.; 4], None, Trust::App),
        Err(Error::Geometry)
    ));
    picture.nodes.to_mut()[2].point_start = 0;
    picture.nodes.to_mut()[2].fill = VectorPaint::Gradient(0);
    assert!(matches!(
        VectorDrawing::new(&picture, FRAME, [1.; 4], None, Trust::App),
        Err(Error::Geometry)
    ));
    picture.nodes.to_mut().resize_with(2001, Default::default);
    assert!(matches!(
        VectorDrawing::new(&picture, FRAME, [1.; 4], None, Trust::Untrusted),
        Err(Error::Geometry)
    ));
}

#[test]
fn nonoverlapping_faded_grid_is_direct_until_a_transformed_overlap() {
    use loom_render::list::{Command, Layer};
    let mut source = VectorPicture {
        view_box: [0., 0., 640., 86.],
        ..Default::default()
    };
    source.verbs = vec![0, 1, 1, 1, 4].into();
    for v in [0., 0., 9., 0., 9., 9., 0., 9.] {
        source.points.push(v);
    }
    let frame = Frame {
        x: 0.,
        y: 0.,
        width: 640.,
        height: 86.,
    };
    source.nodes.to_mut().resize_with(365, Default::default);
    source.nodes.to_mut()[0].is_group = true;
    source.nodes.to_mut()[0].end = 365;
    source.nodes.to_mut()[0].opacity = 0.5;
    for i in 0..364 {
        let node = &mut source.nodes.to_mut()[i + 1];
        node.transform = i as i32;
        node.end = i as i32 + 2;
        node.verb_count = 5;
        for v in [1., 0., 0., 1., (i / 7 * 12) as f32, (i % 7 * 12) as f32] {
            source.transforms.push(v);
        }
    }
    assert!(
        VectorDrawing::new(&source, frame, [1.; 4], None, Trust::Untrusted)
            .unwrap()
            .list()
            .layers
            .is_empty()
    );
    source.nodes.to_mut().resize_with(367, Default::default);
    let nodes = source.nodes.to_mut();
    nodes[0].end = 367;
    nodes[365].is_group = true;
    nodes[365].transform = 364;
    nodes[365].end = 367;
    nodes[366].end = 367;
    nodes[366].verb_count = 5;
    for v in [1., 0., 0., 1., 120., 12.] {
        source.transforms.push(v);
    }
    for v in [4. / 9., 0., 0., 4. / 9., 0., 0.] {
        source.transforms.push(v);
    }
    nodes[366].transform = 365;
    let drawing = VectorDrawing::new(&source, frame, [1.; 4], None, Trust::Untrusted).unwrap();
    assert!(matches!(drawing.list().layers, [Layer::Opacity(0.5)]));
    assert!(matches!(
        drawing.list().commands[0],
        Command::Group { children: 365, .. }
    ));
    source.nodes.to_mut()[0].opacity = 1.;
    assert!(
        VectorDrawing::new(&source, frame, [1.; 4], None, Trust::Untrusted)
            .unwrap()
            .list()
            .layers
            .is_empty()
    );
}

#[test]
fn object_and_user_space_gradients_resolve_from_document_operands() {
    use loom_runtime::document::VectorGradient;
    let mut source = source();
    source.nodes.to_mut()[1].fill = VectorPaint::Gradient(0);
    source.gradients.to_mut().push(VectorGradient {
        is_radial: false,
        is_user_space: false,
        spread: 0,
        transform: -1,
        coordinates: [0.25, 0., 0.75, 0., 0., 0.],
        stops: vec![(0., 0xffcc88ff), (1., 0x227733ff)],
    });
    for user in [false, true] {
        source.gradients.to_mut()[0].is_user_space = user;
        let result = VectorDrawing::new(&source, FRAME, [1.; 4], None, Trust::App).unwrap();
        let list = result.list();
        let g = list.paths[0].gradient.unwrap();
        assert_eq!(g.angle, 90.);
        let stops = g.stops.slice(list.stops).unwrap();
        assert_eq!(stops[0].at, if user { 0.0625 } else { 0.25 });
        assert_eq!(stops[1].at, if user { 0.1875 } else { 0.75 });
        assert_eq!(stops[0].color, 0xffcc8820);
        assert_eq!(stops[1].color, 0x22773320);
    }
    let tint = Some([1., 0., 0., 1.]);
    let result = VectorDrawing::new(&source, FRAME, [1.; 4], tint, Trust::App).unwrap();
    assert_eq!(result.list().paths[0].color, 0xff000020);
    assert!(result.list().stops.is_empty());
    source.gradients.to_mut()[0].coordinates[2] = 0.25;
    let result = VectorDrawing::new(&source, FRAME, [1.; 4], None, Trust::App).unwrap();
    assert_eq!(result.list().paths[0].color, 0x22773320);
    assert!(result.list().paths[0].gradient.is_none());
    source.gradients.to_mut()[0].stops[0].1 = 0xffcc8880;
    assert!(matches!(
        VectorDrawing::new(&source, FRAME, [1.; 4], tint, Trust::App),
        Err(Error::Effect)
    ));
}

#[test]
fn vector_coordinates_follow_the_runtime_operation() {
    use loom_render::runtime::Op;
    let op = Op::Vector {
        frame: FRAME,
        picture: 0,
        color: [0., 1., 0., 1.],
        tint: None,
    };
    let pictures = [source()];
    let result = VectorDrawing::from_op(&pictures, op, Trust::Untrusted).unwrap();
    assert_eq!(result.list().paths[1].color, 0x00ff00ff);
    assert!(matches!(
        VectorDrawing::from_op(&[], op, Trust::App),
        Err(Error::Index)
    ));
    assert!(matches!(
        VectorDrawing::from_op(
            &pictures,
            Op::Picture {
                frame: FRAME,
                radius: 0.
            },
            Trust::App
        ),
        Err(Error::Resource)
    ));
}

#[test]
fn vector_clip_uses_object_bounds_or_absolute_units_and_skips_empty_clips() {
    use loom_render::list::{Command, Layer};
    use loom_runtime::document::{VectorClip, VectorNode};
    let mut picture = VectorPicture {
        view_box: [0., 0., 100., 100.],
        verbs: vec![0, 1, 1, 1, 4, 0, 1, 1, 1, 4].into(),
        nodes: vec![VectorNode {
            end: 1,
            verb_count: 5,
            clip: 0,
            ..Default::default()
        }]
        .into(),
        clip_nodes: vec![VectorNode {
            end: 1,
            verb_start: 5,
            point_start: 8,
            verb_count: 5,
            ..Default::default()
        }]
        .into(),
        clips: vec![VectorClip {
            start: 0,
            end: 1,
            transform: -1,
            is_user_space: false,
        }]
        .into(),
        ..Default::default()
    };
    for value in [
        10., 10., 90., 10., 90., 70., 10., 70., 0.25, 0., 0.75, 0., 0.75, 1., 0.25, 1.,
    ] {
        picture.points.push(value);
    }
    let viewport = Frame {
        x: 0.,
        y: 0.,
        width: 100.,
        height: 100.,
    };
    for (user_space, expected) in [
        (
            false,
            Frame {
                x: 30.,
                y: 10.,
                width: 40.,
                height: 60.,
            },
        ),
        (
            true,
            Frame {
                x: 0.25,
                y: 0.,
                width: 0.5,
                height: 1.,
            },
        ),
    ] {
        picture.clips.to_mut()[0].is_user_space = user_space;
        let result = VectorDrawing::new(&picture, viewport, [1.; 4], None, Trust::App).unwrap();
        let list = result.list();
        assert!(matches!(
            list.commands,
            [
                Command::Group {
                    layer: 0,
                    children: 1
                },
                Command::Path(0)
            ]
        ));
        assert!(matches!(list.layers, [Layer::Clip(rect)] if *rect==expected));
    }
    picture.clips.to_mut()[0].end = 0;
    let result = VectorDrawing::new(&picture, viewport, [1.; 4], None, Trust::App).unwrap();
    assert!(result.list().commands.is_empty());

    picture.clips.to_mut()[0].end = 1;
    picture.nodes.to_mut()[0].is_group = true;
    let outline = &mut picture.clip_nodes.to_mut()[0];
    outline.verb_start = 0;
    outline.point_start = 0;
    outline.verb_count = 10;
    assert!(matches!(
        VectorDrawing::new(&picture, viewport, [1.; 4], None, Trust::App),
        Err(Error::Effect)
    ));
}

#[test]
fn trim_changes_only_the_stroke_geometry() {
    let input = source();
    let make = || VectorDrawing::new(&input, FRAME, [1.; 4], None, Trust::App).unwrap();
    let mut empty = make();
    empty.trim_strokes([0., 0.]).unwrap();
    let list = empty.list();
    assert_eq!(list.paths[0].verbs.count, 4);
    assert_eq!(list.paths[1].verbs.count, 0);
    assert_eq!(list.paths[1].coordinates.count, 0);
    let mut cut = make();
    cut.trim_strokes([0.25, 0.75]).unwrap();
    let list = cut.list();
    let stroke = list.paths[1];
    assert_eq!(list.paths[0].coordinates.start, 0);
    assert!(stroke.verbs.count > 0);
    assert!(stroke.coordinates.start >= 6);
    assert!(matches!(stroke.style, PathStyle::Stroke { dash, .. } if dash.count == 2));
    assert_eq!(make().trim_strokes([0., f64::NAN]), Err(Error::Geometry));
}
