//! Where the water of a land lies, how it runs and what shape it is drawn in: for whoever draws
//! the land, never for its rules. Which tile is water, who may stand where and what is seen are
//! settled elsewhere, and nothing here is asked about them.
//!
//! It reads only the public shape of the land: heights, which tiles are water, where trees stand.
//! So two lands that differ in what a traveller has yet to find have the same water.
//!
//! It depends on nothing, so that the World Studio's page can draw the same water from the same
//! numbers. Lengths are metres and a tile is one metre wide; x runs east and z south.
#![forbid(unsafe_code)]

mod run;
mod shape;
mod shore;

pub use shape::Mesh;
pub use shore::FINE;

/// How far the water's face lies under the land it takes the place of.
pub const SUNK: f32 = 0.14;
/// Tiles around a patch that its pictures reach over it.
pub const RIM: i32 = 1;
/// Tiles around a patch that `Patch::tops` reaches over it: as far as a mirrored ray is followed.
pub const TOPS_RIM: i32 = 5;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub struct Rect {
    pub x: i32,
    pub z: i32,
    pub width: i32,
    pub depth: i32,
}

impl Rect {
    fn grow(self, by: i32) -> Self {
        Self {
            x: self.x - by,
            z: self.z - by,
            width: self.width + 2 * by,
            depth: self.depth + 2 * by,
        }
    }

    fn tiles(self) -> impl Iterator<Item = (i32, i32)> {
        (self.z..self.z + self.depth)
            .flat_map(move |z| (self.x..self.x + self.width).map(move |x| (x, z)))
    }
}

/// A whole land, row by row from the north-west.
pub struct Land {
    pub width: i32,
    pub depth: i32,
    /// Heights of the tiles' corners in steps, one more row and column than tiles.
    pub heights: Vec<u8>,
    pub wet: Vec<bool>,
    pub trees: Vec<bool>,
    /// How high a step is.
    pub step: f32,
}

impl Land {
    pub fn flat(width: i32, depth: i32, step: f32) -> Self {
        let tiles = width as usize * depth as usize;
        Self {
            width,
            depth,
            heights: vec![0; (width as usize + 1) * (depth as usize + 1)],
            wet: vec![false; tiles],
            trees: vec![false; tiles],
            step,
        }
    }

    /// Writes a piece of it, row by row: the heights of its corners, and its grounds and what
    /// grows there with the number that stands for water and for a tree. None if it does not fit.
    pub fn put(
        &mut self,
        at: Rect,
        heights: &[u8],
        (grounds, water): (&[u8], Option<u8>),
        (growing, tree): (&[u8], Option<u8>),
    ) -> Option<()> {
        let inside = at.x >= 0
            && at.z >= 0
            && at.width > 0
            && at.depth > 0
            && at.width <= self.width - at.x
            && at.depth <= self.depth - at.z;
        if !inside {
            return None;
        }
        let [x, z, width, depth] = [at.x, at.z, at.width, at.depth].map(|n| n as usize);
        let whole = self.width as usize;
        if heights.len() != (width + 1) * (depth + 1)
            || grounds.len() != width * depth
            || growing.len() != width * depth
        {
            return None;
        }
        for (j, row) in heights.chunks_exact(width + 1).enumerate() {
            self.heights[(z + j) * (whole + 1) + x..][..=width].copy_from_slice(row);
        }
        for (list, wanted, into) in [
            (grounds, water, &mut self.wet),
            (growing, tree, &mut self.trees),
        ] {
            for (j, row) in list.chunks_exact(width).enumerate() {
                let to = &mut into[(z + j) * whole + x..][..width];
                for (held, &what) in to.iter_mut().zip(row) {
                    *held = Some(what) == wanted;
                }
            }
        }
        Some(())
    }

    /// Beyond its edge the land goes on as it is there, so a river leaves it open.
    fn tile(&self, x: i32, z: i32) -> usize {
        (z.clamp(0, self.depth - 1) * self.width + x.clamp(0, self.width - 1)) as usize
    }

    fn is_wet(&self, x: i32, z: i32) -> bool {
        self.wet[self.tile(x, z)]
    }

    fn steps(&self, x: i32, z: i32) -> u8 {
        self.heights[(z.clamp(0, self.depth) * (self.width + 1) + x.clamp(0, self.width)) as usize]
    }

    fn corner(&self, x: i32, z: i32) -> f32 {
        f32::from(self.steps(x, z)) * self.step
    }

    fn touches_water(&self, x: i32, z: i32) -> bool {
        self.is_wet(x, z)
            || self.is_wet(x - 1, z)
            || self.is_wet(x, z - 1)
            || self.is_wet(x - 1, z - 1)
    }
}

/// The water of a land.
pub struct Water {
    land: Land,
    run: run::Run,
}

/// The water of a rectangle of tiles. Its pictures cover [`RIM`] tiles more on every side.
pub struct Patch {
    /// Distance to the shore, positive in water, [`FINE`] texels a metre.
    pub shore: Vec<f32>,
    /// Along the stream, across it, and how fast it runs east and south [m/s], `run_fine` texels
    /// a metre. A streak drawn in the first two follows every bend; both grow by the speed for
    /// each metre, so what is carried at that speed moves by its square each second.
    pub run: Vec<[f32; 4]>,
    pub run_fine: i32,
    /// Height of what stands at each corner, and 1 where that is a tree, over [`TOPS_RIM`].
    pub tops: Vec<[f32; 2]>,
    /// Which tiles lie in or beside water, over the rim.
    pub near: Vec<bool>,
    /// The bed, the banks' faces and the stones lying on the bed.
    pub bed: Mesh,
    /// The water's face.
    pub face: Mesh,
}

impl Water {
    /// None for a land without water.
    pub fn new(land: Land) -> Option<Self> {
        assert!(land.width > 0 && land.depth > 0);
        let tiles = (land.width * land.depth) as usize;
        assert_eq!(land.wet.len(), tiles);
        assert_eq!(land.trees.len(), tiles);
        assert_eq!(
            land.heights.len(),
            ((land.width + 1) * (land.depth + 1)) as usize
        );
        if !land.wet.contains(&true) {
            return None;
        }
        let run = run::Run::new(&land);
        Some(Self { land, run })
    }

    /// Height of the water's face at a spot in or beside it.
    pub fn level(&self, x: f32, z: f32) -> f32 {
        shape::level(&self.land, x, z) - SUNK
    }

    /// None where no water reaches into `area`.
    pub fn patch(&self, area: Rect) -> Option<Patch> {
        let rim = area.grow(RIM);
        if !rim.tiles().any(|(x, z)| self.land.is_wet(x, z)) {
            return None;
        }
        let shore = shore::Shore::new(&self.land, rim);
        let shape = shape::Shape::new(&self.land, &shore, area);
        Some(Patch {
            run: self.run.picture(rim),
            run_fine: self.run.fine,
            tops: shape.tops(),
            near: rim
                .tiles()
                .map(|(x, z)| {
                    Rect {
                        x,
                        z,
                        width: 1,
                        depth: 1,
                    }
                    .grow(1)
                    .tiles()
                    .any(|(x, z)| self.land.is_wet(x, z))
                })
                .collect(),
            bed: shape.bed(),
            face: shape.face(),
            shore: shore.near,
        })
    }
}

/// The numbers of a picture as its bytes.
pub fn bytes(values: &[f32]) -> Vec<u8> {
    values.iter().flat_map(|v| v.to_le_bytes()).collect()
}

pub fn indices(values: &[u32]) -> Vec<u8> {
    values.iter().flat_map(|v| v.to_le_bytes()).collect()
}

/// Distance to the nearest of `blocks` (west, north, width, depth) for the texels of a patch's
/// shore picture. What stands in the water is not part of the land; the traveller finds it.
pub fn beside(area: Rect, blocks: &[[f32; 4]]) -> Vec<f32> {
    /// Nothing asks beyond this.
    const FAR: f32 = 2.0;
    let rim = area.grow(RIM);
    let (width, depth) = (rim.width * FINE, rim.depth * FINE);
    let mut out = vec![FAR; (width * depth) as usize];
    let texel =
        |at: f32, from: i32, most: i32| (((at - from as f32) * FINE as f32) as i32).clamp(0, most);
    for &[west, north, wide, deep] in blocks {
        for j in texel(north - FAR, rim.z, depth)..texel(north + deep + FAR, rim.z, depth) {
            for i in texel(west - FAR, rim.x, width)..texel(west + wide + FAR, rim.x, width) {
                let x = rim.x as f32 + (i as f32 + 0.5) / FINE as f32;
                let z = rim.z as f32 + (j as f32 + 0.5) / FINE as f32;
                let away = (x - x.clamp(west, west + wide)).hypot(z - z.clamp(north, north + deep));
                let held = &mut out[(j * width + i) as usize];
                *held = held.min(away);
            }
        }
    }
    out
}

#[cfg(test)]
mod tests;
