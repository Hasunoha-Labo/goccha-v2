//! Continuous regional fields sampled at shared terrain vertices.
//! The two scales follow v1 seamless/march/basin.gd. Integer interpolation
//! keeps the quantised surface identical on different targets.
use super::*;

impl T {
    // Provisional wavelengths in metres for relief and vegetation.
    const UPLAND_M: i32 = 128;
    const SPUR_M: i32 = 48;
    const STAND_M: i32 = 64;
    const GLADE_M: i32 = 24;
    const WOOD_THRESHOLD: i32 = 42;
    const FLOODPLAIN_STEPS: i32 = 4;
    const CHANNEL_DROP: i32 = 4;
    const BEND_M: i32 = 80;
    const RIPPLE_M: i32 = 32;
}

const SCALE: i32 = 256;
fn blend(a: i32, b: i32, t: i32) -> i32 {
    a + (b - a) * t / SCALE
}
fn smooth(t: i32) -> i32 {
    t * t * (3 * SCALE - 2 * t) / (SCALE * SCALE)
}

// Precompute the lattice, not a hash for each vertex of every sample.
#[derive(Clone)]
struct Field {
    stride: usize,
    axis: Vec<(usize, i32)>,
    values: Vec<i32>,
}
impl Field {
    fn new(seed: u64, side: i32, pitch: i32) -> Self {
        let stride = (side / pitch + 2) as usize;
        let values = (0..stride * stride)
            .map(|i| (mix(seed ^ i as u64) >> 55) as i32 - SCALE)
            .collect();
        Self {
            stride,
            axis: (0..=side)
                .map(|x| ((x / pitch) as usize, smooth(x % pitch * SCALE / pitch)))
                .collect(),
            values,
        }
    }
    fn at(&self, c: Cell) -> i32 {
        let (x, u) = self.axis[c.x as usize];
        let (y, v) = self.axis[c.y as usize];
        let i = y * self.stride + x;
        let row = |i: usize| blend(self.values[i], self.values[i + 1], u);
        blend(row(i), row(i + self.stride), v)
    }
}

#[derive(Clone, Copy)]
enum Valley {
    Wooded,
    Open,
    Floodplain,
}

/// Opposite edges define a single through-river. Branching inputs with
/// no unique upstream edge keep the tributary planner.
#[derive(Clone)]
pub(super) struct Channel {
    horizontal: bool,
    uphill: i32,
    valley: Valley,
    spans: Vec<(i32, i32)>,
}
impl Channel {
    pub(super) fn new(input: &RegionInput, seed: u64) -> Option<Self> {
        use Crossing::*;
        let r = input.tuning.radius_m;
        if r < T::STANDARD.planned_sight_radius {
            return None;
        }
        let (horizontal, a, b, slope) = match input.rivers.as_slice() {
            &[West(a), East(b)] | &[East(b), West(a)] => (true, a, b, input.elevation_slope.0),
            &[North(a), South(b)] | &[South(b), North(a)] => (false, a, b, input.elevation_slope.1),
            _ => return None,
        };
        let valley = match mix(seed ^ 0x76616c65) % 3 {
            0 => Valley::Floodplain,
            1 => Valley::Open,
            _ => Valley::Wooded,
        };
        let side = r * 2;
        let bank = if mix(seed ^ 0xbad) & 1 == 0 { 1 } else { -1 };
        // Two interleaved meanders, with a protected town terrace and
        // enough space at the ends to meet the requested boundary cells.
        let wave = |pitch: i32, k: i32, salt: u64| {
            let draw = |i: i32| (mix(seed ^ salt ^ i as u64) >> 55) as i32 - SCALE;
            let i = k / pitch;
            blend(draw(i), draw(i + 1), smooth(k % pitch * SCALE / pitch))
        };
        let mut spans = Vec::with_capacity(side as usize);
        let mut previous = a;
        let offset = (mix(seed ^ 0xb311) % 66) as i32 + 36;
        for k in 0..side {
            let reach = (k - r).abs();
            let gain = (r / 4).min(offset + reach / 5);
            let bend = wave(T::BEND_M, k, 0x1000) * r.min(400) / 8
                + wave(T::RIPPLE_M, k, 0x2000) * r.min(192) / 12;
            let distance = gain + bend / SCALE;
            let margin = (r / 5).min(22);
            let interior = r + bank * distance.clamp(margin, r / 3);
            let edge = k.min(side - 1 - k);
            let t = smooth((edge * SCALE / (r / 3)).min(SCALE));
            let mid = blend(if k < r { a } else { b }, interior, t);
            // A narrow riffle between pools leaves single-cell crossings
            // for the existing lookout and ford rules.
            let spread = if edge == 0 {
                0
            } else {
                (wave(T::RIPPLE_M, k, 0x3000) + SCALE) / 180
            };
            let lo = (mid - spread).min(previous).max(0);
            let hi = (mid + spread).max(previous).min(side - 1);
            spans.push((lo, hi));
            previous = mid;
        }
        Some(Self {
            horizontal,
            uphill: i32::from(slope).signum(),
            valley,
            spans,
        })
    }
    pub(super) fn axis(&self, seed: u64) -> (i32, i32) {
        AXES[usize::from(!self.horizontal) + 2 * (seed as usize & 1)]
    }
    fn at(&self, k: i32, w: i32) -> Cell {
        if self.horizontal {
            Cell::new(k, w)
        } else {
            Cell::new(w, k)
        }
    }
    fn profile(&self, k: i32, r: i32) -> i32 {
        T::FLOODPLAIN_STEPS + (self.uphill * (k - r) * T::CHANNEL_DROP + r).div_euclid(2 * r)
    }
    pub(super) fn paint(&self, p: &mut Plan) -> Cell {
        let r = p.t.radius_m;
        for (k, &(lo, hi)) in self.spans.iter().enumerate() {
            for w in lo..=hi {
                p.paint(self.at(k as i32, w), Ground::Water, None);
            }
        }
        let k = r + if p.seed & 2 == 0 { r / 3 } else { -r / 3 };
        let (lo, hi) = self.spans[k as usize];
        self.at(
            k,
            if lo > r {
                lo - T::BANK_GAP
            } else {
                hi + T::BANK_GAP
            },
        )
    }
    fn floodplain(&self, r: i32) -> bool {
        matches!(self.valley, Valley::Floodplain)
            && r >= T::STANDARD.walking_tiles(T::START_LANDSCAPE.0) * 4
    }
}

impl Plan {
    // Use the same falloff as the raised peak. Bound
    // it by every nearby water vertex and every house before raising the
    // lookout.
    pub(super) fn raise_lookout(&mut self, c: Cell) {
        let mut rise = T::LOOKOUT_STEPS;
        if self.channel.is_some() {
            let reach = i32::from(MAX_HEIGHT_STEPS);
            for y in (c.y - reach).max(0)..=(c.y + reach).min(self.side - 1) {
                for x in (c.x - reach).max(0)..=(c.x + reach).min(self.side - 1) {
                    if self.tile(Cell::new(x, y)).ground == Ground::Water {
                        for v in [
                            Cell::new(x, y),
                            Cell::new(x + 1, y),
                            Cell::new(x, y + 1),
                            Cell::new(x + 1, y + 1),
                        ] {
                            let d = land::radius(c, v);
                            rise = rise.min(
                                self.height(v) + d * i32::from(SLOPE_LIMIT_STEPS) - self.height(c),
                            );
                        }
                    }
                }
            }
        }
        for house in &self.plots {
            let slope = land::radius(c, house.nearest(c)) * i32::from(SLOPE_LIMIT_STEPS);
            rise = rise.min(house.level + slope - self.height(c));
        }
        self.raise(c, rise);
    }
    pub(super) fn floodplain_at(&self, c: Cell) -> bool {
        self.channel
            .as_ref()
            .is_some_and(|river| river.floodplain(self.t.radius_m))
            && (c.x - self.town.x).abs().max((c.y - self.town.y).abs()) < self.t.radius_m / 3
    }
    pub(super) fn relief(&mut self, (east, south): (i8, i8)) {
        let side = self.side;
        let count = ((side + 1) * (side + 1)) as usize;
        if (east, south) == (0, 0) {
            self.heights = vec![T::BASE_STEPS as u8; count];
            return;
        }
        self.heights.reserve_exact(count);
        let divisor = side.max(i32::from(i8::MIN).abs());
        let a = Field::new(mix(self.seed ^ 0x101), side, T::UPLAND_M);
        let b = Field::new(mix(self.seed ^ 0x102), side, T::SPUR_M);
        let r = self.t.radius_m;
        let flat = self
            .channel
            .as_ref()
            .is_some_and(|river| river.floodplain(r));
        for y in 0..=side {
            for x in 0..=side {
                let c = Cell::new(x, y);
                let slope = (y - r) * i32::from(south) + (x - r) * i32::from(east);
                let detail = a.at(c) * 4 + b.at(c) * 2;
                let h = T::BASE_STEPS * SCALE + slope * SCALE / divisor + detail;
                // A broad alluvial plain, feathered into the uplands.
                let h = if flat {
                    let d = (x - r).abs().max((y - r).abs()) + detail / 48;
                    let t = ((d - r / 3) * SCALE / (r / 4)).clamp(0, SCALE);
                    blend(T::FLOODPLAIN_STEPS * SCALE, h, smooth(t))
                } else {
                    h
                };
                let floor = self.channel.as_ref().map_or(0, |river| {
                    river.profile(if river.horizontal { x } else { y }, r)
                });
                let level = (h + SCALE / 2).div_euclid(SCALE);
                self.heights
                    .push(level.clamp(floor, i32::from(MAX_HEIGHT_STEPS) - T::RIDGE_STEPS) as u8);
            }
        }
    }
    // Set a common bed across each section, then grade both banks with
    // v1 ground_relief.gd's two sweeps. A lower bound on land prevents
    // a depression beside the river from pulling the water uphill.
    pub(super) fn grade(&mut self) {
        const BANK: i32 = 2;
        let n = self.side as usize + 1;
        if let Some(river) = &self.channel {
            let r = self.t.radius_m;
            for k in 0..=self.side {
                let level = river.profile(k, r) as u8;
                let (a, b) = river.spans[(k - 1).max(0) as usize];
                let (c, d) = river.spans[k.min(self.side - 1) as usize];
                for w in (a.min(c) - BANK).max(0)..=(b.max(d) + 1 + BANK).min(self.side) {
                    let v = river.at(k, w);
                    self.heights[v.y as usize * n + v.x as usize] = level;
                }
            }
        }
        let h = &mut self.heights;
        for y in 0..n {
            for x in 0..n {
                let i = y * n + x;
                if x > 0 {
                    h[i] = h[i].min(h[i - 1] + 1);
                }
                if y > 0 {
                    h[i] = h[i].min(h[i - n] + 1);
                }
            }
        }
        for y in (0..n).rev() {
            for x in (0..n).rev() {
                let i = y * n + x;
                if x + 1 < n {
                    h[i] = h[i].min(h[i + 1] + 1);
                }
                if y + 1 < n {
                    h[i] = h[i].min(h[i + n] + 1);
                }
            }
        }
    }
}

#[derive(Clone)]
pub(super) struct Growth {
    canopy: Field,
    edge: Field,
}

impl Growth {
    pub(super) fn new(seed: u64, side: i32) -> Self {
        Self {
            canopy: Field::new(mix(seed ^ 0x201), side, T::STAND_M),
            edge: Field::new(mix(seed ^ 0x202), side, T::GLADE_M),
        }
    }

    pub(super) fn at(&self, c: Cell) -> i32 {
        self.canopy.at(c) + self.edge.at(c) / 2
    }
}

impl Plan {
    // The planner and the final vegetation pass use the same ragged belt.
    pub(super) fn in_district(&self, c: Cell, at: Cell, width: i32, growth: i32) -> bool {
        let dx = c.x - at.x;
        let dy = c.y - at.y;
        let (u, v) = if mix(self.seed ^ self.index(at) as u64) & 1 == 0 {
            (dx, dy)
        } else {
            (dy, dx)
        };
        let size = width * (SCALE + growth / 2).clamp(SCALE / 2, SCALE * 3 / 2) / SCALE;
        u * u + 3 * v * v <= size * size
    }

    // The same fields that break up the district edges leave glades
    // and outlying woods elsewhere. Timber still controls the main stand.
    pub(super) fn vegetation(
        &mut self,
        input: &RegionInput,
        [ridge, forest, fields, _]: [Cell; 4],
        width: i32,
        trees: u64,
    ) {
        let timber = input.resources.contains(&Resource::Timber);
        let farm = input.resources.contains(&Resource::Farmland);
        let open = self
            .channel
            .as_ref()
            .is_some_and(|r| matches!(r.valley, Valley::Open));
        let r = self.t.radius_m;
        for y in 1..self.side - 1 {
            for x in 1..self.side - 1 {
                let c = Cell::new(x, y);
                let tree_site = x % 2 == 0 && y % 2 == 0;
                let near =
                    |at: Cell| (at.x - x).abs() <= 2 * width && (at.y - y).abs() <= 2 * width;
                if !(tree_site || near(ridge) || farm && near(fields)) {
                    continue;
                }
                let growth = self.growth.at(c);
                let district = |at: Cell| near(at) && self.in_district(c, at, width, growth);
                let rocky = district(ridge);
                let farmland = farm && district(fields);
                let woods = timber && district(forest);
                let dry = open && (x - r).abs().max((y - r).abs()) < r / 3 + growth / 8;
                let tree = tree_site
                    && (woods || (!dry && growth > T::WOOD_THRESHOLD))
                    && (self.draw(c, 100) as u64) < if woods { trees } else { trees / 3 };
                if !(rocky || farmland || tree) || !self.free(c) {
                    continue;
                }
                if rocky {
                    let rock = self.isolated(c) && (self.draw(c, 100) as u64) < T::OUTCROP_PERCENT;
                    self.paint(c, if rock { Ground::Rock } else { Ground::Stone }, None);
                } else if farmland && y % T::FIELD_ROWS != 0 {
                    self.paint(c, Ground::Dirt, None);
                } else if tree && self.isolated(c) {
                    self.paint(c, Ground::Grass, Some(Feature::Tree));
                }
            }
        }
    }
}
