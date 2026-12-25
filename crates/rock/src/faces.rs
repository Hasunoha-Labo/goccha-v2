//! The faces of a wall's blocks, with those side by side joined.
use crate::body::{Body, SIDES, Side};
use crate::form::{Column, Form};
use crate::{Cell, FINE, FOOT, SLABS, Wall};

/// How far a wall reaches into the ground [m].
const SUNK: f32 = 0.2;
/// How far a face reaches over the ones around it [m]. Where the corner of one lies on the edge of
/// another, a pixel between the two would else show what is behind.
const OVER: f32 = 0.0005;

/// What a face is to those next to it.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Kind {
    Bare = 0,
    /// Lies against the next wall, and shows only where that one is low.
    Covered = 1,
    /// Closes a wall that is seen through where it is cut, over [`FOOT`] slabs.
    Lid = 2,
}

/// Triangles, clockwise as seen from outside. Every list but the last has a row for each corner.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Mesh {
    pub places: Vec<[f32; 3]>,
    pub normals: Vec<[f32; 3]>,
    pub cells: Vec<[f32; 2]>,
    /// A [`Kind`], and the height of the ground under the wall.
    pub kinds: Vec<[f32; 2]>,
    pub laid: Vec<[f32; 4]>,
    /// How light, as a colour.
    pub tones: Vec<[f32; 4]>,
    pub triangles: Vec<u32>,
}

/// The numbers of a list as its bytes, here where they are made fast.
pub fn bytes(values: &[f32]) -> Vec<u8> {
    values.iter().flat_map(|v| v.to_le_bytes()).collect()
}

pub fn indices(values: &[u32]) -> Vec<u8> {
    values.iter().flat_map(|v| v.to_le_bytes()).collect()
}

/// Part of a plane of blocks: columns `from.0..to.0` and rows `from.1..to.1` of it.
type Part = ((usize, usize), (usize, usize));

/// Joins what is set in `bare`, a row of bits each, into oblong parts of one tone.
fn joined(bare: &mut [u32], tone: impl Fn(usize, usize) -> u8, mut found: impl FnMut(Part, u8)) {
    for row in 0..bare.len() {
        while bare[row] != 0 {
            let from = bare[row].trailing_zeros() as usize;
            let own = tone(from, row);
            let like = |row: usize, column: usize| tone(column, row) == own;
            let mut to = from;
            while to < FINE && bare[row] >> to & 1 == 1 && like(row, to) {
                to += 1;
            }
            let run = (1u32 << to) - (1 << from);
            let mut end = row;
            while end < bare.len() && bare[end] & run == run && (from..to).all(|u| like(end, u)) {
                bare[end] &= !run;
                end += 1;
            }
            found(((from, row), (to, end)), own);
        }
    }
}

struct Pen<'a> {
    mesh: &'a mut Mesh,
    wall: &'a Wall,
    rise: f32,
}

impl Pen<'_> {
    /// Four corners in turn from outside, each its place in blocks and how light it is.
    fn face(&mut self, corners: [([usize; 3], f32); 4], out: [f32; 3], kind: Kind) {
        let mesh = &mut *self.mesh;
        let first = mesh.places.len() as u32;
        let [x, ground, z] = self.wall.at;
        let place = |[i, l, k]: [usize; 3]| {
            let height = if l == 0 { -SUNK } else { l as f32 * self.rise };
            let along = |u: usize| u as f32 / FINE as f32 - 0.5;
            [x + along(i), ground + height, z + along(k)]
        };
        for (n, (corner, tone)) in corners.into_iter().enumerate() {
            let (own, across) = (place(corner), place(corners[(n + 2) % 4].0));
            mesh.places.push(std::array::from_fn(|axis| {
                let way = own[axis] - across[axis];
                own[axis] + if way == 0.0 { 0.0 } else { OVER.copysign(way) }
            }));
            mesh.normals.push(out);
            mesh.cells
                .push([self.wall.cell.0 as f32, self.wall.cell.1 as f32]);
            mesh.kinds.push([kind as u8 as f32, ground]);
            mesh.laid.push(self.wall.laid);
            mesh.tones.push([tone, tone, tone, 1.0]);
        }
        mesh.triangles
            .extend([0, 1, 2, 0, 2, 3].map(|corner| first + corner));
    }
}

/// Stone set further back lies in its own shade, and so does the foot of the wall.
fn shaded(tone: u8, deep: usize, l: usize) -> f32 {
    let height = (l as f32 / SLABS as f32 * 2.2).min(1.0);
    f32::from(tone) / 100.0 * (1.0 - 0.07 * deep.min(6) as f32) * (0.82 + 0.18 * height)
}

pub fn draw(body: &Body, form: &Form, rise: f32, wall: &Wall, mesh: &mut Mesh) {
    let mut pen = Pen { mesh, wall, rise };
    for (side, face) in SIDES.into_iter().zip(&body.faces) {
        upright(body, form, (side, face), &mut pen);
    }
    level(body, &mut pen);
}

fn upright(body: &Body, form: &Form, (side, face): (Side, &[Column; FINE]), pen: &mut Pen) {
    let lines = if side.along_x() {
        &body.rows
    } else {
        &body.columns
    };
    let outer = side.outer();
    let forward = outer > 0;
    let out = [side.out.0 as f32, 0.0, side.out.1 as f32];
    // Seen from outside a side runs the other way where it looks north or east.
    let turned = side.out == (0, 1) || side.out == (-1, 0);
    let mut faces = |bare: &mut [u32; SLABS], line: usize, kind: Kind| {
        let at = line + usize::from(forward);
        let deep = if forward { FINE - 1 - line } else { line };
        joined(
            bare,
            |u, l| face[u].tones[l],
            |((from, low), (to, high)), tone| {
                let corner = |u: usize, l: usize| {
                    let place = if side.along_x() {
                        [u, l, at]
                    } else {
                        [at, l, u]
                    };
                    (place, shaded(tone, deep, l))
                };
                let (left, right) = if turned { (to, from) } else { (from, to) };
                let corners = [
                    corner(left, low),
                    corner(right, low),
                    corner(right, high),
                    corner(left, high),
                ];
                pen.face(corners, out, kind);
            },
        );
    };
    for line in 0..FINE {
        if line != outer {
            let front = if forward { line + 1 } else { line - 1 };
            let mut bare = std::array::from_fn(|l| lines[l][line] & !lines[l][front]);
            faces(&mut bare, line, Kind::Bare);
        } else if body.around.0[side.next] == Cell::Rock {
            let next = body.next_line(form, side);
            let mut bare = std::array::from_fn(|l| lines[l][line] & !next[l]);
            faces(&mut bare, line, Kind::Bare);
            // The next one's foot always stands before this one's.
            let mut covered = std::array::from_fn(|l| {
                if l < FOOT {
                    0
                } else {
                    lines[l][line] & next[l]
                }
            });
            faces(&mut covered, line, Kind::Covered);
        } else {
            let mut bare = std::array::from_fn(|l| lines[l][line]);
            faces(&mut bare, line, Kind::Bare);
        }
    }
}

fn level(body: &Body, pen: &mut Pen) {
    let mut faces = |bare: &mut [u32; FINE], l: usize, kind: Kind| {
        joined(
            bare,
            |_, _| 100,
            |((x, z), (east, south)), _| {
                let corner = |x: usize, z: usize| ([x, l + 1, z], 1.0);
                let corners = [
                    corner(x, z),
                    corner(east, z),
                    corner(east, south),
                    corner(x, south),
                ];
                pen.face(corners, [0.0, 1.0, 0.0], kind);
            },
        );
    };
    for l in 0..SLABS {
        let over = body.rows.get(l + 1);
        let mut bare = std::array::from_fn(|z| body.rows[l][z] & !over.map_or(0, |over| over[z]));
        faces(&mut bare, l, Kind::Bare);
        if l + 1 == FOOT {
            faces(&mut body.rows[l].clone(), l, Kind::Lid);
        }
    }
}
