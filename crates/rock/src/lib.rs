//! What shape the rock around the floors below ground is drawn in: for whoever draws them, never
//! for their rules. It is told which cells are rock, which are open and which nobody has seen, as
//! the traveller knows them, and nothing else, so no wall can show what lies behind it.
//!
//! A wall is built of blocks on the grid of the figures, [`FINE`] to the metre. How far a block
//! stands back follows from its place alone. So walls that meet stay joined, nothing repeats from
//! cell to cell, and a cell that is dug out changes the walls beside it and no others.
//!
//! Lengths are metres and a cell is one metre wide; x runs east, y up and z south.
#![forbid(unsafe_code)]

mod body;
mod faces;
mod form;
#[cfg(test)]
mod tests;

pub use faces::{Kind, Mesh, bytes, indices};
pub use form::Form;

use body::Body;

/// Blocks along a metre.
pub const FINE: usize = 16;
/// Slabs of blocks from the ground to the top of a wall.
pub const SLABS: usize = 17;
/// Slabs that stay of a wall that is seen through.
pub const FOOT: usize = 5;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Cell {
    Unseen,
    Open,
    Rock,
}

/// Cells of a floor as they are known, row by row from `origin`. Beyond them nothing is known.
#[derive(Clone, Copy, Debug)]
pub struct Known<'a> {
    pub origin: (i32, i32),
    pub width: i32,
    pub cells: &'a [Cell],
}

impl Known<'_> {
    fn at(&self, x: i32, z: i32) -> Cell {
        let (x, z) = (x - self.origin.0, z - self.origin.1);
        let row = usize::try_from(z)
            .ok()
            .filter(|_| (0..self.width).contains(&x));
        let at = row.map(|z| z * self.width as usize + x as usize);
        at.and_then(|at| self.cells.get(at).copied())
            .unwrap_or(Cell::Unseen)
    }

    /// What stands around a cell, by rows from the north-west.
    fn around(&self, x: i32, z: i32) -> Around {
        let side = |(i, j): (i32, i32)| self.at(x + i, z + j);
        Around(
            [
                (-1, -1),
                (0, -1),
                (1, -1),
                (-1, 0),
                (1, 0),
                (-1, 1),
                (0, 1),
                (1, 1),
            ]
            .map(side),
        )
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
struct Around([Cell; 8]);

/// A wall to be drawn: its cell, the height of the ground under it and where in the piece it goes,
/// from its middle on that ground.
#[derive(Clone, Copy, Debug)]
pub struct Wall {
    pub cell: (i32, i32),
    pub at: [f32; 3],
    /// Told on with every corner of it.
    pub laid: [f32; 4],
}

/// Rock `tall` metres high.
pub struct Rock {
    form: Form,
    rise: f32,
}

impl Rock {
    pub fn new(form: Form, tall: f32) -> Self {
        let rise = tall / SLABS as f32;
        Self { form, rise }
    }

    pub fn mesh(&self, known: Known, walls: &[Wall]) -> Mesh {
        let mut mesh = Mesh::default();
        for wall in walls {
            let (x, z) = wall.cell;
            let body = Body::new(&self.form, (x, z), known.around(x, z));
            faces::draw(&body, &self.form, self.rise, wall, &mut mesh);
        }
        mesh
    }
}
