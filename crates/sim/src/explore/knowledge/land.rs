//! Last observations, in row-major blocks. A search probes only the masks,
//! never the larger payload and never the actual terrain.
use super::{Cell, LandView};
use std::sync::Arc;

const WIDTH: usize = u64::BITS as usize;

#[derive(Clone, Debug, Default)]
pub(super) struct Land {
    rows: Vec<Row>,
    len: usize,
}

/// Two are the same when they remember the same, wherever a block keeps its records. A row takes
/// its blocks' records in the order they were first seen in. A save holds only when each cell last
/// changed, so a loaded row has them in that order instead (#98). Nothing outside can tell: all
/// that is read of a row goes through `blocks`, which stand from west to east, and `first` only
/// spares a look at revisions that would all have been let through.
impl PartialEq for Land {
    fn eq(&self, other: &Self) -> bool {
        self.rows.len() == other.rows.len()
            && self.len == other.len
            && self.records() == other.records()
            && self.afar() == other.afar()
    }
}

impl Eq for Land {}

#[derive(Clone, Debug, Default)]
struct Row {
    blocks: Vec<Block>,
    // Keep records of a row together, in first-sighting order. Sharing
    // just this payload leaves the masks directly accessible to search.
    records: Option<Arc<Records>>,
    first: u64,
    last: u64,
    occupied: std::ops::Range<usize>,
}

#[derive(Clone, Debug, Default)]
struct Block {
    known: u64,
    /// Seen close by, not only noticed from afar.
    near: u64,
    blocked: u64,
    /// Under something nobody can walk over, seen or not itself.
    taken: u64,
    index: usize,
}

#[derive(Clone, Debug)]
struct Revisions {
    cells: [u64; WIDTH],
    first: u64,
    last: u64,
}

#[derive(Debug, Default)]
struct Records {
    revisions: Vec<Revisions>,
    views: Vec<[LandView; WIDTH]>,
}

impl Clone for Records {
    fn clone(&self) -> Self {
        overhead!(2 * WIDTH * self.views.len());
        Self {
            revisions: self.revisions.clone(),
            views: self.views.clone(),
        }
    }
}

impl Records {
    fn append(&mut self, blocks: usize, initial: LandView, next: u64) -> usize {
        let index = self.views.len();
        if index == self.views.capacity() {
            overhead!(2 * WIDTH * index);
            let extra = index.max(1).min(blocks - index);
            self.views.reserve_exact(extra);
            self.revisions.reserve_exact(extra);
        }
        overhead!(2 * WIDTH);
        self.revisions.push(Revisions {
            cells: [0; WIDTH],
            first: next,
            last: next,
        });
        // Unknown slots are never emitted or used for planning.
        self.views.push([initial; WIDTH]);
        index
    }
}

fn directory<T: Default + Clone>(len: usize) -> Vec<T> {
    overhead!(len);
    std::vec![T::default(); len]
}

fn bit(x: usize) -> u64 {
    1 << (x % WIDTH)
}

fn indices(mut mask: u64) -> impl Iterator<Item = usize> + Clone {
    std::iter::from_fn(move || {
        if mask == 0 {
            return None;
        }
        let i = mask.trailing_zeros();
        mask &= mask - 1;
        Some(i as usize)
    })
}

impl Land {
    /// A cell's last change revision is observable via land_since, even
    /// when it was last seen many revisions before the current view.
    pub(super) fn records(&self) -> Vec<(u64, LandView)> {
        let mut cells = Vec::with_capacity(self.len);
        for row in &self.rows {
            let Some(data) = &row.records else { continue };
            for block in &row.blocks[row.occupied.clone()] {
                for i in indices(block.known) {
                    cells.push((
                        data.revisions[block.index].cells[i],
                        data.views[block.index][i],
                    ));
                }
            }
        }
        cells
    }

    /// Whether every block keeps its records in the same place too.
    #[cfg(test)]
    pub(super) fn kept_like(&self, other: &Self) -> bool {
        let places = |land: &Self| -> Vec<usize> {
            let blocks = land.rows.iter().flat_map(|row| &row.blocks);
            blocks.map(|block| block.index).collect()
        };
        places(self) == places(other)
    }

    pub(super) fn new(height: usize) -> Self {
        Self {
            rows: directory(height),
            len: 0,
        }
    }

    fn block(&self, cell: Cell) -> Option<&Block> {
        work!(1);
        self.rows[cell.y as usize]
            .blocks
            .get(cell.x as usize / WIDTH)
    }

    /// Known cells that were only ever noticed from afar, in row-major order.
    pub(super) fn afar(&self) -> Vec<Cell> {
        let mut cells = Vec::new();
        for (y, row) in self.rows.iter().enumerate() {
            for column in row.occupied.clone() {
                let block = &row.blocks[column];
                let mask = block.known & !block.near;
                for i in indices(mask) {
                    cells.push(Cell::new((column * WIDTH + i) as i32, y as i32));
                }
            }
        }
        cells
    }

    pub(super) fn is_near(&self, cell: Cell) -> bool {
        let Some(row) = self.rows.get(cell.y as usize) else {
            return false;
        };
        let x = cell.x as usize;
        row.blocks
            .get(x / WIDTH)
            .is_some_and(|b| b.near & bit(x) != 0)
    }

    pub(super) fn known(&self, cell: Cell) -> bool {
        self.block(cell)
            .is_some_and(|b| b.known & bit(cell.x as usize) != 0)
    }

    pub(super) fn at(&self, cell: Cell) -> Option<LandView> {
        let row = self.rows.get(cell.y as usize)?;
        let x = cell.x as usize;
        let block = row.blocks.get(x / WIDTH)?;
        // Unseen slots in an allocated block contain a neighbour's initial view.
        if block.known & bit(x) == 0 {
            return None;
        }
        Some(row.records.as_ref()?.views[block.index][x % WIDTH])
    }

    /// Whether something is known to stand in the way there.
    pub(super) fn blocked(&self, cell: Cell) -> bool {
        self.block(cell)
            .is_some_and(|b| (b.blocked | b.taken) & bit(cell.x as usize) != 0)
    }

    pub(super) fn take_up(&mut self, width: usize, cell: Cell) {
        let row = &mut self.rows[cell.y as usize];
        if row.blocks.is_empty() {
            row.blocks = directory(width.div_ceil(WIDTH));
        }
        let x = cell.x as usize;
        row.blocks[x / WIDTH].taken |= bit(x);
    }

    pub(super) fn stops(&self, low: Cell, high: Cell) -> impl Iterator<Item = Cell> + Clone + '_ {
        (low.y..=high.y)
            .flat_map(|y| {
                work!(1);
                let row = &self.rows[y as usize];
                row.occupied
                    .clone()
                    .map(move |column| (column, &row.blocks[column]))
                    .filter_map(move |(column, b)| {
                        work!(1);
                        let open = b.known & !b.blocked & !b.taken;
                        (open != 0).then_some((y, column * WIDTH, open))
                    })
            })
            .flat_map(|(y, start, open)| {
                indices(open).map(move |i| {
                    work!(1);
                    Cell::new((start + i) as i32, y)
                })
            })
            // Preserve a cheap upper bound for sparse stop selection.
            .take(self.len)
    }

    /// Return the previous observation. A missing view means loss of sight.
    /// `near` records that the cell was seen close by, which outlasts later looks from afar.
    pub(super) fn update(
        &mut self,
        width: usize,
        cell: Cell,
        view: Option<LandView>,
        next: u64,
        delta: &mut Vec<LandView>,
        near: bool,
    ) -> Option<LandView> {
        work!(1);
        let row = &mut self.rows[cell.y as usize];
        if row.records.is_none() {
            row.first = next;
        }
        if row.blocks.is_empty() {
            row.blocks = directory(width.div_ceil(WIDTH));
        }
        let x = cell.x as usize;
        let block = &mut row.blocks[x / WIDTH];
        let mask = bit(x);
        let i = x % WIDTH;
        let shared = row.records.get_or_insert_with(Arc::default);
        let old = (block.known & mask != 0).then(|| shared.views[block.index][i]);
        let promoted = near && old.is_some() && block.near & mask == 0;
        if old == view && !promoted {
            return old;
        }
        let data = Arc::make_mut(shared);
        if block.known == 0 {
            block.index = data.append(width.div_ceil(WIDTH), view.expect("first sight"), next);
            let column = x / WIDTH;
            if block.index == 0 {
                row.occupied = column..column + 1;
            } else {
                row.occupied.start = row.occupied.start.min(column);
                row.occupied.end = row.occupied.end.max(column + 1);
            }
        }
        let current = view.unwrap_or_else(|| LandView {
            visible: false,
            ..old.expect("previously visible")
        });
        if old.is_none() {
            block.known |= mask;
            self.len += 1;
        }
        if near {
            block.near |= mask;
        }
        if current.tile.walkable(current.corners) {
            block.blocked &= !mask;
        } else {
            block.blocked |= mask;
        }
        overhead!(1);
        delta.push(current);
        data.views[block.index][i] = current;
        data.revisions[block.index].cells[i] = next;
        data.revisions[block.index].last = next;
        row.last = next;
        old
    }

    pub(super) fn since(&self, since: u64, low: Cell, high: Cell) -> Vec<LandView> {
        let blocks = || {
            self.rows[low.y as usize..=high.y as usize]
                .iter()
                .filter(|row| {
                    work!(1);
                    row.last > since
                })
                .flat_map(|row| {
                    let data = row.records.as_deref().expect("observed row");
                    let entire = since < row.first;
                    row.blocks[row.occupied.clone()]
                        .iter()
                        .filter_map(move |b| {
                            work!(1);
                            if b.known == 0 {
                                return None;
                            }
                            // Full snapshots need not load the revision arrays.
                            let revisions = (!entire).then(|| &data.revisions[b.index]);
                            revisions
                                .is_none_or(|r| r.last > since)
                                .then_some((b, data, revisions))
                        })
                })
        };
        // A touched block contributes at most 64 records. Reserve once,
        // even if a client has missed almost the entire walk.
        let capacity = if since == 0 {
            self.len
        } else {
            blocks()
                .map(|(b, _, _)| b.known.count_ones() as usize)
                .sum()
        };
        let mut out = Vec::with_capacity(capacity);
        for (block, data, revisions) in blocks() {
            let known = block.known;
            let views = &data.views[block.index];
            if let Some(revisions) = revisions.filter(|r| r.first <= since) {
                for i in indices(known) {
                    work!(1);
                    if revisions.cells[i] > since {
                        work!(1);
                        debug_assert!(out.len() < out.capacity());
                        out.push(views[i]);
                    }
                }
            } else if known == u64::MAX {
                work!(WIDTH);
                debug_assert!(out.capacity() - out.len() >= WIDTH);
                out.extend_from_slice(views);
            } else {
                work!(known.count_ones() as usize);
                for i in indices(known) {
                    out.push(views[i]);
                }
            }
        }
        out
    }
}

#[test]
fn planning_needs_only_masks_in_observed_rows() {
    use crate::explore::{Corners, Ground, Tile};
    let mut land = Land::new(1536);
    let cell = Cell::new(65, 7);
    let view = LandView {
        cell,
        tile: Tile {
            ground: Ground::Rock,
            feature: None,
        },
        corners: Corners {
            nw: 0,
            ne: 0,
            sw: 0,
            se: 0,
        },
        visible: true,
    };
    land.update(1536, cell, Some(view), 1, &mut Vec::new(), true);
    assert_eq!(
        land.rows
            .iter()
            .filter(|row| !row.blocks.is_empty())
            .count(),
        1
    );
    assert_eq!(land.rows[7].records.as_ref().unwrap().views.len(), 1);
    // Drop the payload to make accidental traversal of the records observable.
    land.rows[7].records = None;
    assert!(land.known(cell));
    assert!(land.blocked(cell));
    for other in [Cell::new(1, 7), Cell::new(64, 7), Cell::new(65, 8)] {
        assert!(!land.known(other));
        assert!(!land.blocked(other));
    }
}
