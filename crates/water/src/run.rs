//! How the water runs: as a thin sheet between its banks (Laplace's equation on the water), from
//! the highest place where the land's edge cuts it to the lowest. Water that lies level and is
//! cut at most once is still. Solved once for the whole land, so that no two pieces of it differ.
use crate::shore::Tile;
use crate::{Land, Rect, SUNK};
use std::collections::HashMap;

/// The current of an ordinary stretch of river [m/s].
const SPEED: f32 = 0.75;
/// Nothing is drawn faster [m/s]: a little more than the fastest narrows of the seeded rivers. All
/// the water of a pool can pass one spot at its shore, and there it would only flicker: the finer
/// the streaks are drawn together beyond this, the slower they go.
const FASTEST: f32 = 5.2;
/// Texels a metre, finest first. A coarser one is taken where a lake is so wide that the finer
/// would take long.
const FINENESS: [i32; 3] = [4, 2, 1];
/// Multiplications one land may take, about a fifth of a second.
const MOST: usize = 300_000_000;
/// How far over dry land the run is carried on, so that it does not break off at the shore [m].
const CARRIED: f32 = 1.25;
/// Tiles beside water that hold texels.
const BESIDE: i32 = 2;
const NONE: u32 = u32::MAX;

pub(crate) struct Run {
    pub fine: i32,
    slots: HashMap<(i32, i32), u32>,
    texels: Vec<[f32; 4]>,
}

/// The texels of the tiles in and beside water, tile after tile.
struct Texels {
    fine: i32,
    tiles: Vec<(i32, i32)>,
    slots: HashMap<(i32, i32), u32>,
    /// The slots west, east, north and south of each.
    beside: Vec<[u32; 4]>,
    wet: Vec<bool>,
}

const WEST: usize = 0;
const EAST: usize = 1;
const NORTH: usize = 2;
const SOUTH: usize = 3;

impl Texels {
    fn new(land: &Land, fine: i32) -> Self {
        let mut tiles = Vec::new();
        let mut slots = HashMap::new();
        for (z, row) in land.wet.chunks_exact(land.width as usize).enumerate() {
            for (x, _) in row.iter().enumerate().filter(|(_, wet)| **wet) {
                let (x, z) = (x as i32, z as i32);
                for at in (Rect {
                    x,
                    z,
                    width: 1,
                    depth: 1,
                })
                .grow(BESIDE)
                .tiles()
                {
                    if (0..land.width).contains(&at.0) && (0..land.depth).contains(&at.1) {
                        slots.entry(at).or_insert_with(|| {
                            tiles.push(at);
                            tiles.len() as u32 - 1
                        });
                    }
                }
            }
        }
        let slot = |x, z| slots.get(&(x, z)).copied().unwrap_or(NONE);
        let beside = tiles
            .iter()
            .map(|&(x, z)| {
                [
                    slot(x - 1, z),
                    slot(x + 1, z),
                    slot(x, z - 1),
                    slot(x, z + 1),
                ]
            })
            .collect();
        let mut made = Self {
            fine,
            tiles,
            slots,
            beside,
            wet: Vec::new(),
        };
        let at = |k: i32| (k as f32 + 0.5) / fine as f32;
        for &(x, z) in &made.tiles {
            let tile = Tile::new(land, x, z);
            let spots = (0..fine).flat_map(|j| (0..fine).map(move |i| (i, j)));
            made.wet
                .extend(spots.map(|(i, j)| tile.is_water(at(i), at(j))));
        }
        made
    }

    /// The texel counted from the land's north-west.
    fn place(&self, i: usize) -> (i32, i32) {
        let each = (self.fine * self.fine) as usize;
        let (x, z) = self.tiles[i / each];
        let within = (i % each) as i32;
        (
            x * self.fine + within % self.fine,
            z * self.fine + within / self.fine,
        )
    }

    fn middle(&self, i: usize) -> (f32, f32) {
        let (x, z) = self.place(i);
        let fine = self.fine as f32;
        ((x as f32 + 0.5) / fine, (z as f32 + 0.5) / fine)
    }

    fn at(&self, x: i32, z: i32) -> Option<usize> {
        let f = self.fine;
        let slot = *self.slots.get(&(x.div_euclid(f), z.div_euclid(f)))?;
        Some(slot as usize * (f * f) as usize + (z.rem_euclid(f) * f + x.rem_euclid(f)) as usize)
    }

    fn next(&self, i: usize, way: usize) -> Option<usize> {
        let f = self.fine as usize;
        let (slot, within) = (i / (f * f), i % (f * f));
        let (x, z) = (within % f, within / f);
        let inside = match way {
            WEST => x > 0,
            EAST => x + 1 < f,
            NORTH => z > 0,
            _ => z + 1 < f,
        };
        if inside {
            return Some(match way {
                WEST => i - 1,
                EAST => i + 1,
                NORTH => i - f,
                _ => i + f,
            });
        }
        let slot = self.beside[slot][way];
        (slot != NONE).then(|| {
            slot as usize * f * f
                + match way {
                    WEST => z * f + f - 1,
                    EAST => z * f,
                    NORTH => (f - 1) * f + x,
                    _ => x,
                }
        })
    }

    fn next_wet(&self, i: usize, way: usize) -> Option<usize> {
        self.next(i, way).filter(|&n| self.wet[n])
    }

    /// The texels of `among` joined to `from`, nearest first.
    fn joined(&self, from: &[usize], among: impl Fn(usize) -> bool) -> Vec<usize> {
        let mut seen = vec![false; self.wet.len()];
        for &i in from {
            seen[i] = true;
        }
        let mut out = from.to_vec();
        let mut at = 0;
        while at < out.len() {
            for way in 0..4 {
                if let Some(n) = self.next_wet(out[at], way)
                    && among(n)
                    && !seen[n]
                {
                    seen[n] = true;
                    out.push(n);
                }
            }
            at += 1;
        }
        out
    }
}

impl Run {
    pub fn new(land: &Land) -> Self {
        for fine in FINENESS {
            if let Some(run) = Self::solved(land, fine, fine == FINENESS[2]) {
                return run;
            }
        }
        unreachable!("the coarsest is taken whatever it costs")
    }

    fn solved(land: &Land, fine: i32, whatever: bool) -> Option<Self> {
        let texels = Texels::new(land, fine);
        let mut out = vec![[0.0; 4]; texels.wet.len()];
        let mut done = vec![false; texels.wet.len()];
        let mut left = MOST;
        for first in 0..texels.wet.len() {
            if done[first] || !texels.wet[first] {
                continue;
            }
            let body = texels.joined(&[first], |_| true);
            for &i in &body {
                done[i] = true;
            }
            let Some((from, to)) = ends(land, &texels, &body) else {
                continue;
            };
            let stream = Stream::new(&texels, &from, &to);
            let cost = stream.cost();
            if cost > left && !whatever {
                return None;
            }
            left = left.saturating_sub(cost);
            stream.pour(&texels, &mut out);
        }
        carry_on(&texels, &mut out);
        Some(Self {
            fine,
            slots: texels.slots,
            texels: out,
        })
    }

    pub fn picture(&self, area: Rect) -> Vec<[f32; 4]> {
        let f = self.fine;
        let mut out = vec![[0.0; 4]; (area.width * area.depth * f * f) as usize];
        for (x, z) in area.tiles() {
            let Some(&slot) = self.slots.get(&(x, z)) else {
                continue;
            };
            for j in 0..f {
                for i in 0..f {
                    let to = ((z - area.z) * f + j) * area.width * f + (x - area.x) * f + i;
                    let from = slot as i32 * f * f + j * f + i;
                    out[to as usize] = self.texels[from as usize];
                }
            }
        }
        out
    }
}

/// Where a body of water comes in and where it leaves, or None for still water.
fn ends(land: &Land, texels: &Texels, body: &[usize]) -> Option<(Vec<usize>, Vec<usize>)> {
    let level = |i: usize| {
        let (x, z) = texels.middle(i);
        crate::shape::level(land, x, z) - SUNK
    };
    let last = (land.width * texels.fine - 1, land.depth * texels.fine - 1);
    let on_edge = |i: usize| {
        let (x, z) = texels.place(i);
        x == 0 || z == 0 || x == last.0 || z == last.1
    };
    let mut openings: Vec<(f32, Vec<usize>)> = Vec::new();
    for &i in body {
        if on_edge(i) && !openings.iter().any(|o| o.1.contains(&i)) {
            let opening = texels.joined(&[i], on_edge);
            let mean = opening.iter().map(|&i| level(i)).sum::<f32>() / opening.len() as f32;
            openings.push((mean, opening));
        }
    }
    openings.sort_by(|a, b| b.0.total_cmp(&a.0));
    if openings.len() > 1 {
        // The lowest lets the water out, and what lies as low as it does; if all are level, the
        // first lets it in.
        let low = openings[openings.len() - 1].0 + land.step * 0.5;
        let split = openings.iter().filter(|o| o.0 > low).count().max(1);
        let out = openings.split_off(split);
        let all = |some: Vec<(f32, Vec<usize>)>| some.into_iter().flat_map(|o| o.1).collect();
        return Some((all(openings), all(out)));
    }
    // A spring or a drain takes the place of an edge that is not there. It lies at the shore:
    // away from it the run across the stream would have no beginning.
    let levels: Vec<f32> = body.iter().map(|&i| level(i)).collect();
    let high = levels.iter().copied().fold(f32::MIN, f32::max);
    let low = levels.iter().copied().fold(f32::MAX, f32::min);
    if high - low < land.step * 0.9 {
        return None;
    }
    let held: HashMap<usize, f32> = body.iter().copied().zip(levels).collect();
    let at_shore = |i: usize| (0..4).any(|way| texels.next(i, way).is_some_and(|n| !texels.wet[n]));
    let farthest = |from: &[usize], wanted: f32| {
        texels
            .joined(from, |_| true)
            .into_iter()
            .rfind(|&i| (held[&i] - wanted).abs() < land.step * 0.1 && at_shore(i))
    };
    if let Some((at, opening)) = openings.pop() {
        return Some(if at < (high + low) * 0.5 {
            (vec![farthest(&opening, high)?], opening)
        } else {
            let drain = farthest(&opening, low)?;
            (opening, vec![drain])
        });
    }
    let spring = farthest(&[farthest(&body[..1], low)?], high)?;
    Some((vec![spring], vec![farthest(&[spring], low)?]))
}

/// One running body of water: its equations, held row by row from the first texel that counts.
struct Stream {
    /// The body from where the water comes in on, so that a row reaches back about as far as the
    /// stream is wide.
    order: Vec<usize>,
    /// Place in `order` of each texel, or NONE.
    row: Vec<u32>,
    /// How far each row reaches back.
    reach: Vec<usize>,
    /// Where the water comes in (0) or leaves (1).
    held: Vec<Option<f64>>,
}

impl Stream {
    fn new(texels: &Texels, from: &[usize], to: &[usize]) -> Self {
        let order = texels.joined(from, |_| true);
        let mut row = vec![NONE; texels.wet.len()];
        for (k, &i) in order.iter().enumerate() {
            row[i] = k as u32;
        }
        let mut held = vec![None; order.len()];
        for (some, at) in [(from, 0.0), (to, 1.0)] {
            for i in some {
                held[row[*i] as usize] = Some(at);
            }
        }
        let reach = order
            .iter()
            .enumerate()
            .map(|(k, &i)| {
                let first = (0..4)
                    .filter_map(|way| texels.next_wet(i, way))
                    .map(|n| row[n] as usize)
                    .min()
                    .unwrap_or(k);
                k - first.min(k)
            })
            .collect();
        Self {
            order,
            row,
            reach,
            held,
        }
    }

    fn cost(&self) -> usize {
        self.reach.iter().map(|r| r * r / 2).sum()
    }

    /// How far down the stream each texel lies, from 0 to 1.
    fn fall(&self, texels: &Texels) -> Vec<f64> {
        let n = self.order.len();
        let start: Vec<usize> = self
            .reach
            .iter()
            .scan(0, |sum, r| {
                let at = *sum;
                *sum += r + 1;
                Some(at)
            })
            .collect();
        let mut low = vec![0.0f64; start[n - 1] + self.reach[n - 1] + 1];
        let mut x = vec![0.0f64; n];
        for (k, &i) in self.order.iter().enumerate() {
            let first = k - self.reach[k];
            let mut own = 0.0;
            for way in 0..4 {
                let Some(other) = texels.next_wet(i, way).map(|n| self.row[n] as usize) else {
                    continue;
                };
                own += 1.0;
                match self.held[other] {
                    Some(at) => x[k] += at,
                    None if other < k && self.held[k].is_none() => {
                        low[start[k] + other - first] = -1.0;
                    }
                    None => {}
                }
            }
            low[start[k] + k - first] = own;
            if let Some(at) = self.held[k] {
                low[start[k] + k - first] = 1.0;
                x[k] = at;
            }
        }
        // Cholesky's roots of a matrix that is nought outside its rows' reach.
        for k in 0..n {
            let first = k - self.reach[k];
            for j in first..=k {
                let from = first.max(j - self.reach[j]);
                let (a, b) = (
                    start[k] + from - first,
                    start[j] + from - (j - self.reach[j]),
                );
                let long = j - from;
                let sum: f64 = low[a..a + long]
                    .iter()
                    .zip(&low[b..b + long])
                    .map(|(a, b)| a * b)
                    .sum();
                let at = start[k] + j - first;
                low[at] = if j == k {
                    (low[at] - sum).sqrt()
                } else {
                    (low[at] - sum) / low[start[j] + self.reach[j]]
                };
            }
            let sum: f64 = (first..k).map(|j| low[start[k] + j - first] * x[j]).sum();
            x[k] = (x[k] - sum) / low[start[k] + k - first];
        }
        for k in (0..n).rev() {
            let first = k - self.reach[k];
            x[k] /= low[start[k] + k - first];
            for j in first..k {
                x[j] -= low[start[k] + j - first] * x[k];
            }
        }
        x
    }

    fn pour(&self, texels: &Texels, out: &mut [[f32; 4]]) {
        let along = self.fall(texels);
        let across = self.across(texels, &along);
        let mut speeds = Vec::with_capacity(along.len());
        for (k, &i) in self.order.iter().enumerate() {
            let slope = |back: usize, on: usize| {
                let part = |way: usize, sign: f64| {
                    texels.next_wet(i, way).map_or(0.0, |n| {
                        (along[self.row[n] as usize] - along[k]) * sign * 0.5
                    })
                };
                (part(back, -1.0) + part(on, 1.0)) * f64::from(texels.fine)
            };
            let (x, z) = (slope(WEST, EAST), slope(NORTH, SOUTH));
            out[i] = [along[k], across[k], x, z].map(|v| v as f32);
            speeds.push(x.hypot(z));
        }
        // Its narrows run faster and its corners slower than the ordinary river.
        let usual = usual(speeds);
        for (k, &i) in self.order.iter().enumerate() {
            out[i] = [
                along[k],
                across[k],
                f64::from(out[i][2]),
                f64::from(out[i][3]),
            ]
            .map(|v| (v * f64::from(SPEED) / usual) as f32);
            let much = out[i][2].hypot(out[i][3]) / FASTEST;
            if much > 1.0 {
                out[i][2] /= much * much;
                out[i][3] /= much * much;
            }
        }
    }

    /// The other measure: what passes between two corners of texels is what they differ by.
    fn across(&self, texels: &Texels, along: &[f64]) -> Vec<f64> {
        // Not from where the water comes in: some ways from there are not taken.
        let inner = self.held.iter().position(Option::is_none).unwrap_or(0);
        let start = texels.place(self.order[inner]);
        let mut corners = HashMap::from([(start, 0.0)]);
        let mut queue = vec![start];
        let mut at = 0;
        let row = |x, z| -> Option<usize> {
            let row = self.row[texels.at(x, z)?];
            (row != NONE).then_some(row as usize)
        };
        while at < queue.len() {
            let (x, z) = queue[at];
            let here = corners[&(x, z)];
            at += 1;
            for (dx, dz) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
                let to = (x + dx, z + dz);
                if corners.contains_key(&to) {
                    continue;
                }
                // The texels on either side of the way there, the one towards north or west first.
                let (a, b, sign) = match (dx, dz) {
                    (1, 0) => (row(x, z - 1), row(x, z), 1.0),
                    (-1, 0) => (row(x - 1, z - 1), row(x - 1, z), -1.0),
                    (0, 1) => (row(x - 1, z), row(x, z), -1.0),
                    _ => (row(x - 1, z - 1), row(x, z - 1), 1.0),
                };
                let flux = match (a, b) {
                    (Some(a), Some(b)) => (along[b] - along[a]) * sign,
                    // The bank lets nothing through, but the water comes in and leaves here.
                    (Some(one), None) | (None, Some(one)) if self.held[one].is_none() => 0.0,
                    _ => continue,
                };
                corners.insert(to, here + flux);
                queue.push(to);
            }
        }
        self.order
            .iter()
            .map(|&i| {
                let (x, z) = texels.place(i);
                let known: Vec<f64> = [(x, z), (x + 1, z), (x, z + 1), (x + 1, z + 1)]
                    .iter()
                    .filter_map(|c| corners.get(c).copied())
                    .collect();
                known.iter().sum::<f64>() / known.len().max(1) as f64
            })
            .collect()
    }
}

/// What passes for the ordinary speed of a stream, before it is set to [`SPEED`]: three fifths of its
/// texels are slower. Where most of the water stands in side arms that is next to nothing, so it is
/// at least half the speed at which half of all that flows does so. In a river without them that
/// is less.
fn usual(mut speeds: Vec<f64>) -> f64 {
    speeds.sort_by(f64::total_cmp);
    let half = speeds.iter().sum::<f64>() / 2.0;
    let mut flows = 0.0;
    let middle = speeds.iter().copied().find(|speed| {
        flows += speed;
        flows >= half
    });
    speeds[speeds.len() * 3 / 5]
        .max(middle.unwrap_or(0.0) / 2.0)
        .max(1e-12)
}

/// Carries the run a little over the dry land.
fn carry_on(texels: &Texels, out: &mut [[f32; 4]]) {
    let mut known = texels.wet.clone();
    let mut edge: Vec<usize> = (0..known.len()).filter(|&i| known[i]).collect();
    for _ in 0..(CARRIED * texels.fine as f32) as i32 {
        let mut fresh: Vec<usize> = Vec::new();
        for &i in &edge {
            fresh.extend(
                (0..4)
                    .filter_map(|way| texels.next(i, way))
                    .filter(|&n| !known[n]),
            );
        }
        fresh.sort_unstable();
        fresh.dedup();
        for &i in &fresh {
            let around: Vec<usize> = (0..4)
                .filter_map(|way| texels.next(i, way))
                .filter(|&n| known[n])
                .collect();
            out[i] = std::array::from_fn(|k| {
                around.iter().map(|&n| out[n][k]).sum::<f32>() / around.len() as f32
            });
        }
        for &i in &fresh {
            known[i] = true;
        }
        edge = fresh;
    }
}
