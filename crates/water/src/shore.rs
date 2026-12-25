//! The line where land and water meet: the tiles' edge, rounded and a little uneven.
use crate::{Land, Rect};

/// Texels a metre.
pub const FINE: i32 = 8;
/// Further than this from the shore every spot is alike.
const FAR: i32 = 4;
/// Tiles read around a rectangle, so that a spot has the same distance in every one it lies in.
const AROUND: i32 = FAR + 1;
/// A step to the side and one to the corner, for whole numbers: sums of them do not depend on
/// their order.
const SIDE: u16 = 12;
const CORNER: u16 = 17;
/// How much harder the water gets on into dry tiles, for every metre from its own. Who stands at
/// the water's edge would else have his feet over it.
const KEEPS_OFF: f32 = 0.8;

/// How wet a tile is for the line drawn between the middles of tiles at one half. Land that falls
/// away beside the water counts less than nothing: the line keeps off its edge, or the water's
/// face would stand out into the air.
fn wetness(land: &Land, x: i32, z: i32) -> f32 {
    if land.is_wet(x, z) {
        return 1.0;
    }
    let corners = [(x, z), (x + 1, z), (x, z + 1), (x + 1, z + 1)];
    let water = corners
        .iter()
        .filter(|c| land.touches_water(c.0, c.1))
        .map(|c| land.steps(c.0, c.1))
        .min();
    let low = corners.iter().map(|c| land.steps(c.0, c.1)).min();
    match (water, low) {
        (Some(water), Some(low)) if water >= low + 2 => -1.0,
        _ => 0.0,
    }
}

/// Weights of the four middles around a spot `t` of the way from the second to the third.
fn cubic(t: f32) -> [f32; 4] {
    let (a, b) = (t * t, t * t * t);
    [
        -0.5 * t + a - 0.5 * b,
        1.0 - 2.5 * a + 1.5 * b,
        0.5 * t + 2.0 * a - 1.5 * b,
        -0.5 * a + 0.5 * b,
    ]
}

/// One tile and what lies around it, to be asked about many spots in it.
pub(crate) struct Tile {
    x: i32,
    z: i32,
    /// How wet the tiles around it are, two to each side.
    around: [[f32; 5]; 5],
    /// What the whole tile is, where all around it is alike.
    same: Option<bool>,
}

impl Tile {
    pub fn new(land: &Land, x: i32, z: i32) -> Self {
        let mut kinds = [false; 2];
        for j in z - 2..=z + 2 {
            for i in x - 2..=x + 2 {
                kinds[usize::from(land.is_wet(i, j))] = true;
            }
        }
        let same = (kinds[0] != kinds[1]).then_some(kinds[1]);
        let around = std::array::from_fn(|j| {
            std::array::from_fn(|i| match same {
                Some(_) => 0.0,
                None => wetness(land, x + i as i32 - 2, z + j as i32 - 2),
            })
        });
        Self { x, z, around, same }
    }

    /// How far a spot in it is from the nearest tile of water; nothing in water itself.
    fn off_water(&self, u: f32, v: f32) -> f32 {
        let mut least = 1.0f32;
        for (j, row) in self.around[1..4].iter().enumerate() {
            for (i, _) in row[1..4].iter().enumerate().filter(|(_, w)| **w == 1.0) {
                let (x, z) = (i as f32 - 1.0, j as f32 - 1.0);
                least = least.min((u - u.clamp(x, x + 1.0)).hypot(v - v.clamp(z, z + 1.0)));
            }
        }
        least
    }

    /// Whether there is water `u` east and `v` south of its corner.
    pub fn is_water(&self, u: f32, v: f32) -> bool {
        if let Some(same) = self.same {
            return same;
        }
        // From the middle of the tile west or north of the spot.
        let place = |t: f32| if t < 0.5 { (0, t + 0.5) } else { (1, t - 0.5) };
        let ((i, u4), (j, v4)) = (place(u), place(v));
        let (across, down) = (cubic(u4), cubic(v4));
        let sum: f32 = (0..4)
            .map(|b| {
                let row = &self.around[j + b][i..i + 4];
                down[b] * across.iter().zip(row).map(|(w, r)| w * r).sum::<f32>()
            })
            .sum();
        // More than it can stray.
        if (sum - 0.5).abs() > 0.18 {
            return sum > 0.5;
        }
        let (x, z) = (self.x as f32 + u, self.z as f32 + v);
        let uneven = 0.10 * (x * 2.3 + 1.7 * (z * 1.1).sin()).sin()
            + 0.07 * (z * 4.7 + 2.0 * (x * 3.1).sin()).sin();
        sum + uneven > 0.5 + self.off_water(u, v) * KEEPS_OFF
    }
}

/// Signed distances to the shore over a rectangle of tiles.
pub(crate) struct Shore {
    pub area: Rect,
    pub near: Vec<f32>,
}

impl Shore {
    pub fn new(land: &Land, area: Rect) -> Self {
        let wide = area.grow(AROUND);
        let (width, depth) = ((wide.width * FINE) as usize, (wide.depth * FINE) as usize);
        let mut wet = vec![false; width * depth];
        for (x, z) in wide.tiles() {
            let tile = Tile::new(land, x, z);
            if tile.same == Some(false) {
                continue;
            }
            let first = ((z - wide.z) * FINE) as usize * width + ((x - wide.x) * FINE) as usize;
            let at = |k: usize| (k as f32 + 0.5) / FINE as f32;
            for j in 0..FINE as usize {
                for (i, held) in wet[first + j * width..][..FINE as usize]
                    .iter_mut()
                    .enumerate()
                {
                    *held = tile.is_water(at(i), at(j));
                }
            }
        }
        let inside = distance(&wet, false, width);
        let outside = distance(&wet, true, width);
        let signed: Vec<f32> = (0..wet.len())
            .map(|i| {
                let steps = if wet[i] { inside[i] } else { outside[i] };
                let far = (f32::from(steps) / f32::from(SIDE) - 0.5) / FINE as f32;
                far.min(FAR as f32) * if wet[i] { 1.0 } else { -1.0 }
            })
            .collect();
        let mut near = Vec::with_capacity((area.width * area.depth * FINE * FINE) as usize);
        let skip = (AROUND * FINE) as usize;
        for row in skip..depth - skip {
            for i in row * width + skip..(row + 1) * width - skip {
                // The steps of the texels show close to the line only.
                near.push(if signed[i].abs() < 0.5 {
                    signed[i] * 0.4
                        + (signed[i - 1] + signed[i + 1] + signed[i - width] + signed[i + width])
                            * 0.15
                } else {
                    signed[i]
                });
            }
        }
        Self { area, near }
    }

    pub fn texels(&self) -> (i32, i32) {
        (self.area.width * FINE, self.area.depth * FINE)
    }

    /// The distance at a spot, between the middles of texels.
    pub fn at(&self, x: f32, z: f32) -> f32 {
        let (width, depth) = self.texels();
        // Counted from the land's corner first, so that every rectangle rounds alike.
        let across = |at: f32, from: i32, texels: i32| {
            let p = at * FINE as f32 - 0.5;
            let first = p.floor() as i32 - from * FINE;
            if first < 0 {
                (0, 0.0)
            } else if first > texels - 2 {
                (texels as usize - 2, 1.0)
            } else {
                (first as usize, p - p.floor())
            }
        };
        let (i, u) = across(x, self.area.x, width);
        let (j, v) = across(z, self.area.z, depth);
        let o = j * width as usize + i;
        let row = |o: usize| self.near[o] + (self.near[o + 1] - self.near[o]) * u;
        let (north, south) = (row(o), row(o + width as usize));
        north + (south - north) * v
    }
}

/// Steps from every texel to the nearest one that is `what`, by two sweeps.
fn distance(wet: &[bool], what: bool, width: usize) -> Vec<u16> {
    const FAR_OFF: u16 = u16::MAX / 2;
    let mut d: Vec<u16> = wet
        .iter()
        .map(|&w| if w == what { 0 } else { FAR_OFF })
        .collect();
    let depth = wet.len() / width;
    for back in [false, true] {
        for n in 0..wet.len() {
            let i = if back { wet.len() - 1 - n } else { n };
            if d[i] == 0 {
                continue;
            }
            let (x, z) = (i % width, i / width);
            let (first, last) = if back { (width - 1, depth - 1) } else { (0, 0) };
            let to = |steps: usize| if back { i + steps } else { i - steps };
            let mut best = d[i];
            if x != first {
                best = best.min(d[to(1)] + SIDE);
            }
            if z != last {
                best = best.min(d[to(width)] + SIDE);
                if x != first {
                    best = best.min(d[to(width + 1)] + CORNER);
                }
                if x != width - 1 - first {
                    best = best.min(d[to(width - 1)] + CORNER);
                }
            }
            d[i] = best.min(FAR_OFF);
        }
    }
    d
}
