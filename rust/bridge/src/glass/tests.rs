use super::*;

#[derive(Default)]
struct Writer(Vec<u64>);

impl Writer {
    fn ints(&mut self, values: &[i64]) {
        self.0.extend(values.iter().map(|value| *value as u64));
    }

    fn numbers(&mut self, values: &[f64]) {
        self.0.extend(values.iter().map(|value| value.to_bits()));
    }

    fn rect(&mut self, r: Rect) {
        self.numbers(&[r.x, r.y, r.width, r.height]);
    }

    fn element(&mut self, e: &Element) {
        self.rect(e.frame);
        self.numbers(&[e.corner_radius]);
        self.ints(&[i64::from(e.continuous)]);
        self.numbers(&[e.gradient_ovalization, e.stretch.width, e.stretch.height]);
    }

    fn scene(&mut self, s: &Scene) {
        self.numbers(&[s.canvas.width, s.canvas.height, s.scale, s.backdrop_scale]);
        self.numbers(&[s.margin_width, s.smoothness, s.origin_px.x, s.origin_px.y]);
        self.ints(&[s.elements.len() as i64]);
        for element in &s.elements {
            self.element(element);
        }
        let mut masks = [0i64; 2];
        let mut values = Vec::new();
        for (index, number) in Number::ALL.iter().enumerate() {
            if let Some(value) = s.inputs.numbers.get(*number) {
                masks[index / 64] |= 1 << (index % 64);
                values.push(value);
            }
        }
        self.ints(&masks);
        self.numbers(&values);
        self.ints(&[0, 0, 0, 0]);
        let rim = s.rim.as_ref().unwrap();
        self.ints(&[1]);
        self.numbers(&[rim.key_angle, rim.fill_angle, rim.key_spread, rim.fill_spread]);
        self.numbers(&[rim.key_height, rim.fill_height, rim.key_amount, rim.fill_amount]);
        self.numbers(&[rim.curvature, rim.diffuse_amount_scale]);
        self.numbers(&[rim.diffuse_height_scale, rim.diffuse_spread_scale]);
        for c in [rim.key_color, rim.fill_color] {
            self.numbers(&[c.r, c.g, c.b, c.a]);
        }
        self.numbers(&[rim.opacity]);
        self.numbers(&rim.matrix);
        self.numbers(&[rim.clamp]);
        self.ints(&[0, 0, 0]);
        let o = &s.render_options;
        self.ints(&[2]);
        self.numbers(&[1.0, o.pyramid_apron_k]);
        self.ints(&[o.pyramid_edge_mode]);
        self.numbers(&[o.pyramid_reach, o.pyramid_extra_outset]);
        self.ints(&[0, 1, 0, o.pyramid_no_base_mip, 1, 0, 1, 1, 1]);
        self.numbers(&[o.headroom, o.target_gamma]);
        self.ints(&[0]);
    }

    fn plan(&mut self, p: &Plan) {
        self.scene(&p.root);
        self.numbers(&p.canvas);
        self.ints(&p.origin_pixels);
        self.ints(&p.root_pixels);
        self.ints(&[p.width, p.height]);
    }
}

fn plan() -> Plan {
    let element = Element::new(Rect::new(40.0, 40.0, 200.0, 60.0), 30.0);
    let mut inputs = Inputs::default();
    inputs.numbers.set(Number::BlurRadius, 12.0);
    inputs.numbers.set(Number::ShadowVibrancyContribution, 0.5);
    let scene = Scene::new("", 40.0, vec![element], inputs);
    Plan::new(&scene, 0.0).unwrap()
}

fn expected(glass: &Glass, frame: Frame) -> Vec<u8> {
    let mut builder = Builder::new(frame);
    assert!(builder.glass(glass, None));
    let mut out = vec![1];
    assert!(builder.finish().unwrap().encode_into(&mut out));
    out
}

fn panel(plan: &Plan) -> Writer {
    let mut w = Writer::default();
    w.ints(&[0, 0]);
    w.ints(&plan.root_pixels);
    w.ints(&[1, 0]);
    w.plan(plan);
    w
}

#[test]
fn a_plain_panel_gives_the_bytes_of_the_crate() {
    let plan = plan();
    let mut w = panel(&plan);
    w.ints(&[0, 0, 0, 0, 0, 7, 0]);
    let out = program(&w.0, &[]).unwrap();
    assert_eq!(out, expected(&Glass::new(plan.clone()), Frame::window(plan.root_pixels)));
    assert!(out.len() > 100);
}

#[test]
fn an_outline_a_press_and_a_picture_give_the_bytes_of_the_crate() {
    let plan = plan();
    let steps = [
        Step::Move(Point::new(40.0, 40.0)),
        Step::Line(Point::new(240.0, 40.0)),
        Step::Quad(Point::new(250.0, 70.0), Point::new(240.0, 100.0)),
        Step::Line(Point::new(40.0, 100.0)),
        Step::Close,
    ];
    let frame = Rect::new(40.0, 40.0, 200.0, 60.0);
    let image = Rect::new(20.0, 20.0, 240.0, 100.0);
    let origin = Point::new(plan.canvas[0], plan.canvas[1]);
    let mut w = panel(&plan);
    w.ints(&[1, 0, 5]);
    for step in steps {
        match step {
            Step::Move(a) => {
                w.ints(&[0]);
                w.numbers(&[a.x, a.y]);
            }
            Step::Line(a) => {
                w.ints(&[1]);
                w.numbers(&[a.x, a.y]);
            }
            Step::Quad(a, b) => {
                w.ints(&[2]);
                w.numbers(&[a.x, a.y, b.x, b.y]);
            }
            _ => w.ints(&[4]),
        }
    }
    w.rect(frame);
    w.rect(image);
    w.numbers(&[origin.x, origin.y, 2.0]);
    w.ints(&[1, 2, 2]);
    w.numbers(&[50.0, 50.0, 2.0, 2.0]);
    w.ints(&[0, 0, 1]);
    let mut state = PressState::REST;
    (state.glow_opacity, state.active) = (0.5, true);
    w.numbers(&[state.scale, 0.0, 0.0, 90.0, 90.0, state.glow_limit]);
    w.ints(&[0]);
    w.numbers(&[0.5, 0.0]);
    w.ints(&[1]);
    w.rect(frame);
    w.numbers(&[30.0]);
    w.ints(&[0, 0, 0, 0, 7, 0]);
    let pixels: Vec<u8> = (0..16).collect();
    let mut glass = Glass::new(plan.clone());
    glass.shape = Shape::Path(outline::outline(&steps, frame, image, origin, 2.0), false);
    glass.content = Some(ContentPixels {
        rgba: pixels.clone(),
        width: 2,
        height: 2,
        rect: [50.0, 50.0, 2.0, 2.0],
    });
    glass.press.push(Press {
        state,
        frame,
        radius: 30.0,
        dark: false,
        highlight: None,
        origin: None,
        stretch: None,
    });
    let out = program(&w.0, &pixels).unwrap();
    assert_eq!(out, expected(&glass, Frame::window(plan.root_pixels)));
    assert!(program(&w.0, &pixels[1..]).is_none());
}

#[test]
fn short_and_damaged_input_is_refused() {
    let mut w = panel(&plan());
    w.ints(&[0, 0, 0, 0, 0, 7, 0]);
    for length in 0..w.0.len() {
        assert!(program(&w.0[..length], &[]).is_none(), "{length}");
    }
    assert!(program(&w.0, &[0]).is_none());
    for at in 0..w.0.len() {
        for word in [u64::MAX, 0, 1 << 40, f64::NAN.to_bits()] {
            let mut damaged = w.0.clone();
            damaged[at] = word;
            let _ = std::panic::catch_unwind(|| program(&damaged, &[]));
        }
    }
}
