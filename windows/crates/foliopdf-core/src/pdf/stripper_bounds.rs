use crate::models::Rect;
use crate::pdf::lexer::StreamToken;

#[derive(Debug, Clone, Copy)]
pub(crate) struct Affine {
    pub a: f64,
    pub b: f64,
    pub c: f64,
    pub d: f64,
    pub tx: f64,
    pub ty: f64,
}

impl Affine {
    pub const IDENTITY: Self = Self {
        a: 1.0,
        b: 0.0,
        c: 0.0,
        d: 1.0,
        tx: 0.0,
        ty: 0.0,
    };

    pub fn translation(tx: f64, ty: f64) -> Self {
        Self {
            a: 1.0,
            b: 0.0,
            c: 0.0,
            d: 1.0,
            tx,
            ty,
        }
    }

    /// Equivalent to `CGAffineTransform.concatenating(rhs)` (applies `self`, then `rhs`).
    pub fn concat(self, rhs: Self) -> Self {
        Self {
            a: self.a * rhs.a + self.b * rhs.c,
            b: self.a * rhs.b + self.b * rhs.d,
            c: self.c * rhs.a + self.d * rhs.c,
            d: self.c * rhs.b + self.d * rhs.d,
            tx: self.tx * rhs.a + self.ty * rhs.c + rhs.tx,
            ty: self.tx * rhs.b + self.ty * rhs.d + rhs.ty,
        }
    }

    pub fn apply_point(self, x: f64, y: f64) -> (f64, f64) {
        (
            self.a * x + self.c * y + self.tx,
            self.b * x + self.d * y + self.ty,
        )
    }
}

pub(crate) fn estimate_text_operator_bounds(
    operands: &[StreamToken],
    combined: Affine,
    font_size: f64,
    rise: f64,
) -> Rect {
    let (ox, oy) = combined.apply_point(0.0, rise);
    let glyph_scale_y = (combined.c * combined.c + combined.d * combined.d).sqrt();
    let height = (font_size * glyph_scale_y).max(4.0);
    let char_count = operands
        .last()
        .map(|op| estimate_character_count(&op.raw_bytes))
        .unwrap_or(1.0);
    let est_advance = (char_count * font_size * 0.72).max(font_size);
    let (ex, ey) = combined.apply_point(est_advance, rise + height / glyph_scale_y.max(0.001));
    let min_x = ox.min(ex);
    let max_x = ox.max(ex);
    let min_y = oy.min(ey).min(oy + height);
    let max_y = oy.max(ey).max(oy + height);
    Rect::new(min_x, min_y, (max_x - min_x).max(2.0), (max_y - min_y).max(2.0))
}

fn estimate_character_count(bytes: &[u8]) -> f64 {
    let Some(&first) = bytes.first() else {
        return 1.0;
    };
    if first == b'(' {
        let mut count = 0usize;
        let mut i = 1usize;
        let end = bytes.len().saturating_sub(1).max(1);
        while i < end {
            if bytes[i] == b'\\' {
                i += 2;
            } else {
                i += 1;
            }
            count += 1;
        }
        return (count.max(1)) as f64;
    }
    if first == b'<' {
        let hex_digits = bytes.iter().filter(|b| b.is_ascii_hexdigit()).count();
        return ((hex_digits as f64) / 2.5).max(1.0);
    }
    if first == b'[' {
        let mut total = 0.0;
        let mut i = 1usize;
        while i < bytes.len() {
            if bytes[i] == b'(' {
                let start = i;
                i += 1;
                let mut depth = 1usize;
                while i < bytes.len() && depth > 0 {
                    if bytes[i] == b'\\' {
                        i = (i + 2).min(bytes.len());
                        continue;
                    }
                    if bytes[i] == b'(' {
                        depth += 1;
                    } else if bytes[i] == b')' {
                        depth -= 1;
                    }
                    i += 1;
                }
                total += estimate_character_count(&bytes[start..i.min(bytes.len())]);
            } else if bytes[i] == b'<' {
                let start = i;
                i += 1;
                while i < bytes.len() && bytes[i] != b'>' {
                    i += 1;
                }
                if i < bytes.len() {
                    i += 1;
                }
                total += estimate_character_count(&bytes[start..i.min(bytes.len())]);
            } else {
                i += 1;
            }
        }
        return total.max(1.0);
    }
    1.0
}

pub(crate) fn last_six_f64(tokens: &[StreamToken]) -> Option<[f64; 6]> {
    if tokens.len() < 6 {
        return None;
    }
    let slice = &tokens[tokens.len() - 6..];
    let mut vals = [0.0; 6];
    for (idx, tok) in slice.iter().enumerate() {
        vals[idx] = tok.text().parse().ok()?;
    }
    Some(vals)
}

pub(crate) fn last_two_f64(tokens: &[StreamToken]) -> Option<(f64, f64)> {
    if tokens.len() < 2 {
        return None;
    }
    let tx = tokens[tokens.len() - 2].text().parse().ok()?;
    let ty = tokens[tokens.len() - 1].text().parse().ok()?;
    Some((tx, ty))
}
