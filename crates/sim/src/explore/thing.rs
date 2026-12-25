//! Things somebody put down to stay: furniture, shelves in a wall, bones. Each is a piece and the
//! way it looks. What it is a piece of decides the rest, so no rule here names a kind.
//!
//! A thing neither moves nor changes. So what a character remembers of it is only that it is
//! there, and what it is like is read from the thing itself. Whatever first moves or breaks one
//! has to give a memory its own copy. The inside of one that opens is another entity before it,
//! which [`super::chest`] opens and characters remember by itself.
use std::collections::{BTreeMap, BTreeSet};
use std::sync::Arc;

use super::identity::PersistentId;
use super::spatial::Plane;
use super::{Area, Cell, Ground, ObservedId};
use goccha_definitions::thing::{REACH, Thing};

/// What the pieces of a kind have in common, as it was when they were put down.
#[derive(Clone, Debug, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub(super) struct Piece {
    pub id: String,
    /// Steps from its own cell while it looks along +y.
    pub cells: Vec<(i8, i8)>,
    blocks: bool,
}

impl From<&Thing> for Piece {
    fn from(thing: &Thing) -> Self {
        Self {
            id: thing.id.to_string(),
            cells: thing.cells.iter().map(|step| (step.x, step.y)).collect(),
            blocks: thing.blocks,
        }
    }
}

impl Piece {
    pub fn valid(&self) -> bool {
        let near = |n: &i8| (-REACH..=REACH).contains(n);
        !self.id.is_empty()
            && self.cells.contains(&(0, 0))
            && self.cells.iter().all(|(x, y)| near(x) && near(y))
            && self.cells.iter().collect::<BTreeSet<_>>().len() == self.cells.len()
    }
}

/// A thing on the ground, in its own cell and the others it takes.
#[derive(Clone, Debug, PartialEq, Eq)]
pub(super) struct Placed {
    pub piece: Arc<Piece>,
    /// The neighbouring cell its front looks at, as a step from its own.
    pub facing: (i8, i8),
}

impl Placed {
    /// Turned as `client/furniture` turns a piece.
    pub fn cells(&self, at: Cell) -> impl Iterator<Item = Cell> + '_ {
        let (fx, fy) = (i32::from(self.facing.0), i32::from(self.facing.1));
        self.piece.cells.iter().map(move |&(x, y)| {
            let (x, y) = (i32::from(x), i32::from(y));
            Cell::new(at.x + x * fy + y * fx, at.y + y * fy - x * fx)
        })
    }

    pub fn blocks(&self) -> bool {
        self.piece.blocks
    }

    /// Whether it can be there: on floor somebody could walk otherwise or, for one that keeps nobody
    /// off, in water.
    pub fn fits(&self, area: &Area, at: Cell) -> bool {
        let wet = |cell| {
            area.tile(cell)
                .is_some_and(|tile| tile.ground == Ground::Water)
        };
        matches!(self.facing, (0, 1) | (0, -1) | (1, 0) | (-1, 0))
            && self
                .cells(at)
                .all(|cell| area.walkable(cell) || !self.blocks() && wet(cell))
    }
}

/// Where things are, by cell. Derived from them.
#[derive(Default)]
pub(super) struct Covered {
    cells: BTreeSet<(Plane, Cell, PersistentId)>,
    /// The cells of a floor nobody can walk over, shared with whoever takes a step there.
    solid: BTreeMap<Plane, Arc<BTreeSet<Cell>>>,
}

impl Covered {
    /// None where another already keeps people out of one of its cells.
    pub fn insert(
        &mut self,
        id: PersistentId,
        plane: Plane,
        at: Cell,
        placed: &Placed,
    ) -> Option<()> {
        if placed.blocks() {
            let solid = Arc::make_mut(self.solid.entry(plane).or_default());
            if placed.cells(at).any(|cell| solid.contains(&cell)) {
                return None;
            }
            solid.extend(placed.cells(at));
        }
        self.cells.extend(placed.cells(at).map(|c| (plane, c, id)));
        Some(())
    }

    pub fn solid(&self, plane: Plane) -> Arc<BTreeSet<Cell>> {
        self.solid.get(&plane).cloned().unwrap_or_default()
    }

    pub fn on(&self, plane: Plane, cell: Cell) -> impl Iterator<Item = PersistentId> + '_ {
        let from = (plane, cell, PersistentId::BEFORE_ALL);
        let on = self.cells.range(from..);
        on.take_while(move |&&(p, c, _)| (p, c) == (plane, cell))
            .map(|&(_, _, id)| id)
    }

    #[cfg(any(test, feature = "audit"))]
    pub fn holds(&self, id: PersistentId, plane: Plane, at: Cell, placed: &Placed) -> bool {
        let solid = self.solid(plane);
        placed.cells(at).all(|c| {
            self.cells.contains(&(plane, c, id)) && (!placed.blocks() || solid.contains(&c))
        })
    }

    #[cfg(any(test, feature = "audit"))]
    pub fn len(&self) -> usize {
        self.cells.len()
    }
}

/// One thing the character has seen. All of it is known from the first of its cells that is.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ThingView {
    pub observed_id: ObservedId,
    /// A piece of `client/furniture`.
    pub piece: String,
    pub cell: Cell,
    /// The neighbouring cell its front looks at, as a step from its own.
    pub facing: (i8, i8),
}
