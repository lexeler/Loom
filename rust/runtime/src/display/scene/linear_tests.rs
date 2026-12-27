use super::*;
use crate::binary::Constants;
use crate::display::{Theme, slider::Slider};
use crate::layout::box_model::Insets;
use crate::model::Value;
use crate::session::EvaluatedProperty;
use crate::values::{Arena, Values};

#[test]
fn linear_track_clips_load_preview_and_progress_at_device_scale() {
    let constants = Constants::default();
    let mut arena = Arena::default();
    use crate::session::Input;
    let options = Input::Record(&[
        ("round", Input::Bool(true)),
        ("radius", Input::Int(0)),
        ("fetching", Input::Double(0.5)),
        ("preview", Input::Double(0.75)),
        ("previewColor", Input::Text("#ff0000")),
        (
            "ranges",
            Input::List(&[
                Input::List(&[Input::Double(0.25), Input::Double(0.5)]),
                Input::List(&[Input::Double(0.5), Input::Int(1)]),
            ]),
        ),
    ])
    .value(&constants, &mut arena)
    .unwrap();
    let props = [
        (30, Value::Double(0.375)),
        (119, Value::Int(2)),
        (169, options),
    ]
    .map(|(key, value)| EvaluatedProperty {
        key,
        value,
        action: None,
        binding: None,
    });
    let mut theme = Theme::standard(false);
    let slider = Slider::read(
        Values {
            constants: &constants,
            arena: &arena,
        },
        &props,
        Kind::Slider,
        &mut theme,
    )
    .unwrap()
    .unwrap();
    for (factor, backing, ahead, width) in [(1., 1., 75., 37.), (1., 2., 75., 37.5), (1.5, 1., 112. / 1.5, 56. / 1.5)] {
        let mut scene = Scene::default();
        let mut pen = Pen {
            unseen: false,
            element: 0,
            instance: 0,
            into: &mut scene,
        };
        slider.draw(
            Frame {
                x: 10.,
                y: 12.,
                width: 110.,
                height: 10.,
            },
            Insets {
                leading: 4.,
                trailing: 6.,
                ..Default::default()
            },
            Grid {
                backing,
                factor,
            },
            &Paint {
                background: theme.ink("#888888", true),
                ..Default::default()
            },
            &theme,
            None,
            &mut pen,
        );
        let [clip, track, loaded, range, preview, progress] = scene.commands.as_slice() else {
            panic!()
        };
        let Step::Group {
            effect: Effect::Clip(shell),
            end,
        } = clip.step
        else {
            panic!()
        };
        assert_eq!(end, 6);
        assert_eq!(
            shell.frame,
            Frame {
                x: 14.,
                y: 20.,
                width: 100.,
                height: 2.
            }
        );
        assert_eq!(shell.radii, [1.; 4]);
        for (cmd, x, w, r) in [
            (track, 14., 100., 1.),
            (loaded, 14., 50., 1.),
            (range, 39., 25., 1.),
            (preview, 14., ahead, 0.),
            (progress, 14., width, 0.),
        ] {
            let Step::Fill { shell, .. } = cmd.step else {
                panic!()
            };
            assert_eq!(
                (shell.frame.x, shell.frame.width, shell.radii),
                (x, w, [r; 4])
            );
        }
    }
}
