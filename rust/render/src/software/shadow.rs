//! `Command::Shadow`: the shadow of a box. As in the window, it is the box
//! (moved by the offset, grown by the spread, with its corners) filled with
//! the colour and blurred by a Gaussian whose sigma is the blur in points.

use super::{PaintError, Painter, corners};
use crate::{
    Frame,
    geometry::{Affine, Edges},
    list::{Error, Shadow},
    picture_layer::{CornerClip, PictureLayer},
};
use loom_pixels::{Blur, blur, bytes, floats, polygon_coverage};

impl Painter<'_> {
    pub(super) fn box_shadow(&self, image: &mut PictureLayer, shadow: Shadow, clip: Edges) -> Result<(), PaintError> {
        if shadow.inset {
            return Err(PaintError::Unsupported("inset shadow"));
        }
        if shadow.shape.smooth && shadow.shape.radii != [0.; 4] {
            return Err(PaintError::Unsupported("continuous corners"));
        }
        let [r, g, b, a] = shadow.color.to_be_bytes().map(|v| f32::from(v) / 255.);
        if !(a > 0.) || !clip.positive() {
            return Ok(());
        }
        let radius = shadow.shape.radii[0];
        if shadow.shape.radii != [radius; 4] {
            return Err(PaintError::Unsupported("shadow with different corners"));
        }
        let (spread, [dx, dy]) = (f64::from(shadow.spread), shadow.offset.map(f64::from));
        let frame = Frame {
            x: shadow.shape.frame.x + dx - spread,
            y: shadow.shape.frame.y + dy - spread,
            width: shadow.shape.frame.width + 2. * spread,
            height: shadow.shape.frame.height + 2. * spread,
        };
        if !(frame.width > 0. && frame.height > 0.) {
            return Ok(());
        }
        let mut layer = image.empty();
        let outer = CornerClip {
            frame,
            radius: (f64::from(radius) + spread).max(0.),
            corners: [radius > 0.; 4],
        };
        let device = Affine {
            a: self.scale,
            d: self.scale,
            ..Affine::IDENTITY
        };
        layer.fill_round(outer, None, device, [b * a, g * a, r * a, a])?;
        if shadow.blur > 0. {
            let area = layer.area().clone();
            let (width, height) = (
                (area.columns.end - area.columns.start) as usize,
                (area.rows.end - area.rows.start) as usize,
            );
            let mut pixels = floats(layer.bgra(), width, height, width * 4).ok_or(Error::Geometry)?;
            let look = Blur {
                radius: shadow.blur,
                radius_y: shadow.blur,
                within: None,
                extends_edges: false,
                linear_light: false,
                size: [width as f64 / self.scale, height as f64 / self.scale],
                scale: self.scale,
            };
            if !blur(&mut pixels, width, height, &look) {
                return Err(Error::Geometry.into());
            }
            let soft = bytes(&pixels);
            let source = loom_pixels::Image::new(&soft, width, height, width * 4).ok_or(Error::Geometry)?;
            let whole = Frame {
                x: area.columns.start as f64,
                y: area.rows.start as f64,
                width: width as f64,
                height: height as f64,
            };
            let mut blurred = image.empty();
            blurred.draw_pixels(source, whole, Affine::IDENTITY, true, None, None)?;
            layer = blurred;
        }
        let area = layer.area().clone();
        let whole = Edges {
            left: area.columns.start as f64,
            top: area.rows.start as f64,
            right: area.columns.end as f64,
            bottom: area.rows.end as f64,
        };
        if clip.intersect(whole) != whole {
            let coverage = polygon_coverage(&[corners(clip.intersect(whole))], false, layer.area());
            layer.ink().canvas_mut().keep(&coverage);
        }
        image.composite(&layer, 1.)?;
        Ok(())
    }
}
