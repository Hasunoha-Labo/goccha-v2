//! What is drawn of the water: the bed, the banks, the stones on the bed and the water's face.
use crate::shore::Shore;
use crate::{FINE, Land, Rect, SUNK, TOPS_RIM};

/// How far below the edge of the turf the bank's face begins [m from the line of the shore].
const LIP: f32 = 0.025;
/// How far down the bank's face reaches below the water, into the bed.
const FOOT: f32 = 0.22;
/// Squares of the bed a metre.
const SQUARES: i32 = 4;
const BED: f32 = 0.0;
const BANK: f32 = 1.0;
const STONE: f32 = 2.0;

/// Triangles, each corner on its own place in all the lists, clockwise as seen from outside.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Mesh {
    pub places: Vec<[f32; 3]>,
    pub normals: Vec<[f32; 3]>,
    /// How high the water stands over each corner, and nought.
    pub levels: Vec<[f32; 2]>,
    /// What it is (0 bed, 1 bank, 2 stone) and a stone's own tone.
    pub kinds: Vec<[f32; 2]>,
    pub triangles: Vec<u32>,
}

impl Mesh {
    fn face(&mut self, corners: &[([f32; 3], f32)], normal: [f32; 3], kind: [f32; 2]) {
        let first = self.places.len() as u32;
        for &(place, level) in corners {
            self.places.push(place);
            self.normals.push(normal);
            self.levels.push([level, 0.0]);
            self.kinds.push(kind);
        }
        for k in 1..corners.len() as u32 - 1 {
            self.triangles.extend([first, first + k, first + k + 1]);
        }
    }
}

/// Height between the four corners of a tile (north-west, north-east, south-west, south-east), as
/// the ground is drawn: level on either side of the way from north-west to south-east.
fn between(corners: [f32; 4], u: f32, v: f32) -> f32 {
    let [nw, ne, sw, se] = corners;
    if u >= v {
        nw + (ne - nw) * u + (se - ne) * v
    } else {
        nw + (se - sw) * u + (sw - nw) * v
    }
}

fn over_tile(x: f32, z: f32, corner: impl Fn(i32, i32) -> f32) -> f32 {
    let (fx, fz) = (x.floor(), z.floor());
    let (i, j) = (fx as i32, fz as i32);
    let corners = [
        corner(i, j),
        corner(i + 1, j),
        corner(i, j + 1),
        corner(i + 1, j + 1),
    ];
    between(corners, x - fx, z - fz)
}

/// Height of the land as the water has it: its own corners as they are, and beside it as if the
/// land went on level, however it climbs or falls there.
fn water_corner(land: &Land, x: i32, z: i32) -> f32 {
    if land.touches_water(x, z) {
        return land.corner(x, z);
    }
    let (mut sum, mut count) = (0.0, 0.0);
    for (i, j) in (Rect {
        x,
        z,
        width: 1,
        depth: 1,
    })
    .grow(1)
    .tiles()
    {
        if land.touches_water(i, j) {
            sum += land.corner(i, j);
            count += 1.0;
        }
    }
    if count > 0.0 {
        sum / count
    } else {
        land.corner(x, z)
    }
}

/// Height of the land the water at a spot takes the place of.
pub(crate) fn level(land: &Land, x: f32, z: f32) -> f32 {
    over_tile(x, z, |i, j| water_corner(land, i, j))
}

fn depth(shore: f32) -> f32 {
    0.10 + 1.15 * (1.0 - (-shore.max(0.0) * 0.85).exp())
}

/// Numbers drawn for one tile.
struct Draw(u64);

impl Draw {
    fn of(x: i32, z: i32) -> Self {
        Self((x as u32 as u64) << 32 | z as u32 as u64)
    }

    /// SplitMix64, from `low` to `high`.
    fn next(&mut self, low: f32, high: f32) -> f32 {
        self.0 = self.0.wrapping_add(0x9e37_79b9_7f4a_7c15);
        let mut m = self.0;
        m = (m ^ (m >> 30)).wrapping_mul(0xbf58_476d_1ce4_e5b9);
        m = (m ^ (m >> 27)).wrapping_mul(0x94d0_49bb_1331_11eb);
        low + (high - low) * ((m ^ (m >> 31)) >> 40) as f32 / (1u64 << 24) as f32
    }
}

pub(crate) struct Shape<'a> {
    land: &'a Land,
    shore: &'a Shore,
    area: Rect,
    /// Heights of the water's corners over the shore's tiles.
    corners: Vec<f32>,
}

impl<'a> Shape<'a> {
    pub fn new(land: &'a Land, shore: &'a Shore, area: Rect) -> Self {
        let over = shore.area;
        let corners = Rect {
            width: over.width + 1,
            depth: over.depth + 1,
            ..over
        };
        Self {
            land,
            shore,
            area,
            corners: corners
                .tiles()
                .map(|(x, z)| water_corner(land, x, z) - SUNK)
                .collect(),
        }
    }

    fn face_at(&self, x: f32, z: f32) -> f32 {
        over_tile(x, z, |i, j| self.corner(i, j))
    }

    fn corner(&self, x: i32, z: i32) -> f32 {
        let over = self.shore.area;
        self.corners[((z - over.z) * (over.width + 1) + x - over.x) as usize]
    }

    pub fn tops(&self) -> Vec<[f32; 2]> {
        let over = self.area.grow(TOPS_RIM);
        let corners = Rect {
            width: over.width + 1,
            depth: over.depth + 1,
            ..over
        };
        corners
            .tiles()
            .map(|(x, z)| {
                let tree = [(x, z), (x - 1, z), (x, z - 1), (x - 1, z - 1)]
                    .iter()
                    .any(|&(x, z)| self.land.trees[self.land.tile(x, z)]);
                // A pine stands well over its tile.
                let stands = if tree { 1.2 } else { 0.0 };
                [self.land.corner(x, z) + stands, f32::from(u8::from(tree))]
            })
            .collect()
    }

    pub fn bed(&self) -> Mesh {
        let mut made = Mesh::default();
        for (x, z) in self.area.tiles() {
            self.floor(&mut made, x, z);
            self.scatter(&mut made, x, z);
        }
        self.banks(&mut made);
        made
    }

    fn on_bed(&self, x: f32, z: f32, shore: f32) -> ([f32; 3], f32) {
        let level = self.face_at(x, z);
        let uneven = 0.05 * (x * 3.1 + (z * 2.3).sin()).sin();
        ([x, level - depth(shore) + uneven, z], level)
    }

    fn floor(&self, into: &mut Mesh, x: i32, z: i32) {
        const SIDE: f32 = 1.0 / SQUARES as f32;
        const POSTS: usize = SQUARES as usize + 1;
        let place = |k: usize| {
            (
                x as f32 + (k % POSTS) as f32 * SIDE,
                z as f32 + (k / POSTS) as f32 * SIDE,
            )
        };
        let near: [f32; POSTS * POSTS] =
            std::array::from_fn(|k| self.shore.at(place(k).0, place(k).1));
        if near.iter().all(|&d| d <= -0.2) {
            return;
        }
        let posts: [_; POSTS * POSTS] =
            std::array::from_fn(|k| self.on_bed(place(k).0, place(k).1, near[k]));
        for j in 0..POSTS - 1 {
            for i in 0..POSTS - 1 {
                let nw = j * POSTS + i;
                let corners = [nw, nw + 1, nw + POSTS + 1, nw + POSTS];
                if corners.iter().all(|&k| near[k] <= -0.2) {
                    continue;
                }
                let c = corners.map(|k| posts[k]);
                let (east, west) = (c[1].0[1] + c[2].0[1], c[0].0[1] + c[3].0[1]);
                let (south, north) = (c[2].0[1] + c[3].0[1], c[0].0[1] + c[1].0[1]);
                let up = unit([(west - east) / 2.0, SIDE, (north - south) / 2.0]);
                into.face(&c, up, [BED, 0.0]);
            }
        }
    }

    /// The bank's face stands along the line where the distance to the shore is nought.
    fn banks(&self, into: &mut Mesh) {
        const AT: [(i32, i32); 4] = [(0, 0), (1, 0), (1, 1), (0, 1)];
        let (width, _) = self.shore.texels();
        let from = self.shore.area;
        let rim = (self.area.x - from.x) * FINE;
        for j in rim..rim + self.area.depth * FINE {
            for i in rim..rim + self.area.width * FINE {
                let d = AT.map(|(a, b)| self.shore.near[((j + b) * width + i + a) as usize] + LIP);
                if d.iter().all(|&d| d > 0.0) || d.iter().all(|&d| d <= 0.0) {
                    continue;
                }
                let mut ends = [(0.0, 0.0); 4];
                let mut count = 0;
                for k in 0..4 {
                    let (a, b) = (d[k], d[(k + 1) % 4]);
                    if (a > 0.0) != (b > 0.0) {
                        let (p, q, t) = (AT[k], AT[(k + 1) % 4], a / (a - b));
                        let on = |o: i32, p: i32, q: i32, from: i32| {
                            let texel = (from * FINE + o + p) as f32 + (q - p) as f32 * t + 0.5;
                            texel / FINE as f32
                        };
                        ends[count] = (on(i, p.0, q.0, from.x), on(j, p.1, q.1, from.z));
                        count += 1;
                    }
                }
                let wetward = unit([d[1] + d[2] - d[0] - d[3], 0.35, d[2] + d[3] - d[0] - d[1]]);
                for pair in ends[..count].chunks_exact(2) {
                    let (mut a, mut b) = (pair[0], pair[1]);
                    if (b.0 - a.0) * wetward[2] - (b.1 - a.1) * wetward[0] < 0.0 {
                        (a, b) = (b, a);
                    }
                    let post = |(x, z): (f32, f32)| {
                        let level = self.face_at(x, z);
                        let top = over_tile(x, z, |i, j| self.land.corner(i, j));
                        ([x, top, z], [x, level - FOOT, z], level)
                    };
                    let (a, b) = (post(a), post(b));
                    let corners = [(a.0, a.2), (b.0, b.2), (b.1, b.2), (a.1, a.2)];
                    into.face(&corners, wetward, [BANK, 0.0]);
                }
            }
        }
    }

    /// A few stones lie on the bed, more of them near the shore, none reaching the water's face.
    fn scatter(&self, into: &mut Mesh, x: i32, z: i32) {
        let mut draw = Draw::of(x, z);
        for _ in 0..3 {
            let (at_x, at_z) = (
                x as f32 + draw.next(0.0, 1.0),
                z as f32 + draw.next(0.0, 1.0),
            );
            let (half, chance) = (draw.next(0.035, 0.12), draw.next(0.0, 1.0));
            let (flat, long) = (draw.next(0.35, 0.8), half * draw.next(0.7, 1.3));
            let tones = [draw.next(0.0, 1.0), draw.next(0.0, 1.0)];
            let shore = self.shore.at(at_x, at_z);
            if shore < 0.10 || chance > 1.1 - shore * 0.45 {
                continue;
            }
            let level = self.face_at(at_x, at_z);
            let y = level - depth(shore);
            let tall = (half * flat).min(depth(shore) - 0.06);
            let mut block = |low: [f32; 3], high: [f32; 3], tone: f32| {
                let place = |p: [f32; 3]| [at_x + p[0], y + p[1], at_z + p[2]];
                boulder(into, place(low), place(high), level, tone);
            };
            block([-half, -0.1, -long], [half, tall, long], tones[0]);
            block(
                [-half * 0.5, 0.0, -long * 1.25],
                [half * 1.2, tall * 0.55, long * 0.6],
                tones[1],
            );
        }
    }

    /// Two triangles a tile, in the ground's own planes.
    pub fn face(&self) -> Mesh {
        let mut made = Mesh::default();
        for (x, z) in self.area.tiles() {
            let (first, row) = (
                ((z - self.shore.area.z) * FINE * self.shore.texels().0
                    + (x - self.shore.area.x) * FINE) as usize,
                self.shore.texels().0 as usize,
            );
            let wet = (0..FINE as usize).any(|j| {
                self.shore.near[first + j * row..][..FINE as usize]
                    .iter()
                    .any(|&d| d > -0.05)
            });
            if !wet {
                continue;
            }
            let corner = |i: i32, j: i32| {
                let level = self.corner(x + i, z + j);
                ([(x + i) as f32, level, (z + j) as f32], level)
            };
            let (nw, ne, sw, se) = (corner(0, 0), corner(1, 0), corner(0, 1), corner(1, 1));
            let up = |west: f32, east: f32, north: f32, south: f32| {
                unit([west - east, 1.0, north - south])
            };
            made.face(&[nw, ne, se], up(nw.1, ne.1, ne.1, se.1), [0.0; 2]);
            made.face(&[nw, se, sw], up(sw.1, se.1, nw.1, sw.1), [0.0; 2]);
        }
        made
    }
}

/// A block without its underside.
fn boulder(into: &mut Mesh, a: [f32; 3], d: [f32; 3], level: f32, tone: f32) {
    let sides = [
        (
            [
                [a[0], d[1], a[2]],
                [d[0], d[1], a[2]],
                [d[0], d[1], d[2]],
                [a[0], d[1], d[2]],
            ],
            [0.0, 1.0, 0.0],
        ),
        (
            [
                [d[0], d[1], d[2]],
                [d[0], d[1], a[2]],
                [d[0], a[1], a[2]],
                [d[0], a[1], d[2]],
            ],
            [1.0, 0.0, 0.0],
        ),
        (
            [
                [a[0], d[1], a[2]],
                [a[0], d[1], d[2]],
                [a[0], a[1], d[2]],
                [a[0], a[1], a[2]],
            ],
            [-1.0, 0.0, 0.0],
        ),
        (
            [
                [a[0], d[1], d[2]],
                [d[0], d[1], d[2]],
                [d[0], a[1], d[2]],
                [a[0], a[1], d[2]],
            ],
            [0.0, 0.0, 1.0],
        ),
        (
            [
                [d[0], d[1], a[2]],
                [a[0], d[1], a[2]],
                [a[0], a[1], a[2]],
                [d[0], a[1], a[2]],
            ],
            [0.0, 0.0, -1.0],
        ),
    ];
    for (corners, normal) in sides {
        into.face(&corners.map(|c| (c, level)), normal, [STONE, tone]);
    }
}

fn unit(v: [f32; 3]) -> [f32; 3] {
    let length = v.iter().map(|c| c * c).sum::<f32>().sqrt();
    v.map(|c| c / length)
}
