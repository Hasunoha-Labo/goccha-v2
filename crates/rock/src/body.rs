//! Which blocks of one wall are there.
use crate::form::{Column, Form};
use crate::{Around, Cell, FINE, SLABS};

/// Blocks over which the tone of a face is one that is not looked at from near.
const COARSE: usize = 4;

/// All blocks of a line.
pub const ALL: u32 = (1 << FINE) - 1;

/// One wall as slabs, each kept as its lines of blocks twice: `rows[l][z]` holds bits along x and
/// `columns[l][x]` bits along z.
pub struct Body {
    pub cell: (i32, i32),
    pub around: Around,
    pub rows: [[u32; FINE]; SLABS],
    pub columns: [[u32; FINE]; SLABS],
    /// The face towards each of [`SIDES`]. Those towards no floor stand back nowhere.
    pub faces: [[Column; FINE]; 4],
}

/// A side of a wall. `line` is the last line of blocks towards it, of rows or of columns.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Side {
    /// To the next cell.
    pub out: (i32, i32),
    /// The neighbour there, and the slanting ones at either end of the side.
    pub next: usize,
    pub slanting: [usize; 2],
    /// The neighbours at either end of this wall.
    pub beside: [usize; 2],
}

pub const SIDES: [Side; 4] = [
    Side {
        out: (0, -1),
        next: 1,
        slanting: [0, 2],
        beside: [3, 4],
    },
    Side {
        out: (0, 1),
        next: 6,
        slanting: [5, 7],
        beside: [3, 4],
    },
    Side {
        out: (-1, 0),
        next: 3,
        slanting: [0, 5],
        beside: [1, 6],
    },
    Side {
        out: (1, 0),
        next: 4,
        slanting: [2, 7],
        beside: [1, 6],
    },
];

impl Side {
    pub fn along_x(self) -> bool {
        self.out.0 == 0
    }

    pub fn outer(self) -> usize {
        if self.out.0 + self.out.1 > 0 {
            FINE - 1
        } else {
            0
        }
    }

    /// The place on the border of `cell` at `along` of it.
    pub fn border(self, cell: (i32, i32), along: f64) -> (f64, f64) {
        let (x, z) = (f64::from(cell.0), f64::from(cell.1));
        let far = f64::from(self.out.0.max(self.out.1).max(0));
        if self.along_x() {
            (x + along, z + far)
        } else {
            (x + far, z + along)
        }
    }
}

/// The middle of block `u` of a cell.
fn middle(u: usize) -> f64 {
    (u as f64 + 0.5) / FINE as f64
}

/// The bits of `gone` blocks from the low or the high end of a line.
fn end(gone: usize, high: bool) -> u32 {
    if high {
        !(ALL >> gone) & ALL
    } else {
        !(ALL << gone) & ALL
    }
}

impl Body {
    pub fn new(form: &Form, cell: (i32, i32), around: Around) -> Self {
        let open = |at: usize| around.0[at] == Cell::Open;
        let faces = SIDES.map(|side| {
            let near = open(side.next);
            let mut tones = [0; SLABS];
            std::array::from_fn(|u| {
                if near {
                    return form.column(side.border(cell, middle(u)));
                }
                if u % COARSE == 0 {
                    tones = form.tones(side.border(cell, middle(u + COARSE / 2)));
                }
                Column {
                    back: [0; SLABS],
                    tones,
                }
            })
        });
        let mut rows = [[ALL; FINE]; SLABS];
        crown(form, cell, &mut rows);
        for (side, face) in SIDES.iter().zip(&faces).filter(|(side, _)| open(side.next)) {
            let high = side.outer() > 0;
            for (u, Column { back, .. }) in face.iter().enumerate() {
                for (l, slab) in rows.iter_mut().enumerate() {
                    if side.along_x() {
                        for n in 0..back[l] {
                            slab[if high { FINE - 1 - n } else { n }] &= !(1 << u);
                        }
                    } else {
                        slab[u] &= !end(back[l], high);
                    }
                }
            }
        }
        for corner in 0..4 {
            let (east, south) = (corner % 2 == 1, corner / 2 == 1);
            let (row, column) = (if south { 6 } else { 1 }, if east { 4 } else { 3 });
            let at = [0, 2, 5, 7][corner];
            let line = |n: usize| if south { FINE - 1 - n } else { n };
            let place = |x: f64, z: f64| {
                form.column((f64::from(cell.0) + x, f64::from(cell.1) + z))
                    .back
            };
            let (x, z) = (f64::from(u8::from(east)), f64::from(u8::from(south)));
            if open(row) && open(column) {
                // Rounded off where both sides are open.
                let by = form.round();
                if by == 0 {
                    continue;
                }
                let inwards = |far: bool| 0.5 + if far { 0.4 } else { -0.4 };
                let across = place(x, inwards(south));
                let down = place(inwards(east), z);
                for (l, slab) in rows.iter_mut().enumerate() {
                    for n in 0..by {
                        let (r, left) = (by as f64, (by - n) as f64 - 0.5);
                        let lost = by - (r * r - left * left).sqrt().round() as usize;
                        slab[line(down[l] + n)] &= !end(across[l] + lost, east);
                    }
                }
            } else if open(at) && !open(row) && !open(column) {
                // The inner corner of a room, where only the slanting neighbour is floor.
                let back = place(x, z);
                for (l, slab) in rows.iter_mut().enumerate() {
                    for n in 0..back[l] {
                        slab[line(n)] &= !end(back[l], east);
                    }
                }
            }
        }
        let columns = rows.map(turned);
        Self {
            cell,
            around,
            rows,
            columns,
            faces,
        }
    }

    /// The outermost line of blocks of the wall next to this one, as far as the cells around tell:
    /// they tell all of it.
    pub fn next_line(&self, form: &Form, side: Side) -> [u32; SLABS] {
        let mut found = [ALL; SLABS];
        for (end_, high) in [(0, false), (1, true)] {
            let slanting = self.around.0[side.slanting[end_]] == Cell::Open;
            if !slanting && self.around.0[side.beside[end_]] != Cell::Open {
                continue;
            }
            let (mut x, mut z) = side.border(self.cell, f64::from(u8::from(high)));
            if slanting {
                // The middle of its own outermost blocks.
                x += f64::from(side.out.0) * 0.5 / FINE as f64;
                z += f64::from(side.out.1) * 0.5 / FINE as f64;
            }
            let back = form.column((x, z)).back;
            for (line, back) in found.iter_mut().zip(back) {
                *line &= !end(back, high);
            }
        }
        for u in (0..FINE).step_by(2) {
            let (x, z) = side.border(self.cell, (u + 1) as f64 / FINE as f64);
            let at = (
                x + f64::from(side.out.0) / FINE as f64,
                z + f64::from(side.out.1) / FINE as f64,
            );
            for line in &mut found[SLABS - form.missing(at)..] {
                *line &= !(3 << u);
            }
        }
        found
    }
}

/// Takes off what is missing at the top, two blocks by two.
fn crown(form: &Form, cell: (i32, i32), rows: &mut [[u32; FINE]; SLABS]) {
    for z in (0..FINE).step_by(2) {
        for x in (0..FINE).step_by(2) {
            let at = |base: i32, u: usize| f64::from(base) + (u + 1) as f64 / FINE as f64;
            let gone = form.missing((at(cell.0, x), at(cell.1, z)));
            for slab in &mut rows[SLABS - gone..] {
                slab[z] &= !(3 << x);
                slab[z + 1] &= !(3 << x);
            }
        }
    }
}

/// The same slab by its other lines.
fn turned(rows: [u32; FINE]) -> [u32; FINE] {
    let mut columns = [0; FINE];
    for (z, row) in rows.into_iter().enumerate() {
        for (x, column) in columns.iter_mut().enumerate() {
            *column |= (row >> x & 1) << z;
        }
    }
    columns
}
