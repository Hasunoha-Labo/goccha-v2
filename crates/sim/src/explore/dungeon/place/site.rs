//! Where a finished place lies below the land. It is dug for no land in particular, turned and
//! mirrored until one of the eight ways suits what is above, and then never moved: its first
//! flight begins right below the entrance, and every floor lies right below the one before.
use super::Built;
use super::flight::Flight;
use super::grid::{HEIGHT, SIDES, Step, WIDTH, go};
use crate::explore::{Area, Cell, EntranceKind, Feature, Ground, Place, SiteRole};
use std::cell::OnceCell;
use std::collections::VecDeque;

/// One of the eight ways to lay a floor.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Turn(u8);

impl Turn {
    pub const ALL: [Self; 8] = [
        Self(0),
        Self(1),
        Self(2),
        Self(3),
        Self(4),
        Self(5),
        Self(6),
        Self(7),
    ];

    /// A mirror first, and then so many quarters.
    pub fn step(self, (x, y): Step) -> Step {
        let x = if self.0 >= 4 { -x } else { x };
        (0..self.0 % 4).fold((x, y), |(x, y), _| (-y, x))
    }

    pub fn size(self) -> (i32, i32) {
        match self.0 % 2 {
            0 => (WIDTH, HEIGHT),
            _ => (HEIGHT, WIDTH),
        }
    }

    pub fn cell(self, c: Cell) -> Cell {
        // About the middle, in half cells.
        let (x, y) = self.step((2 * c.x + 1 - WIDTH, 2 * c.y + 1 - HEIGHT));
        let (w, h) = self.size();
        Cell::new((x + w - 1) / 2, (y + h - 1) / 2)
    }
}

/// What it takes to lie below this land.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Site {
    pub turn: Turn,
    /// Where the other way out comes up. None for a land with no room for it, where one comes
    /// up by the entrance.
    pub out: Option<Cell>,
}

/// From a cell of the turned floors to the one right above it.
pub fn above(turn: Turn, mouth: Flight, entrance: Cell) -> impl Fn(Cell) -> Cell {
    let top = turn.cell(mouth.top);
    move |c| {
        let c = turn.cell(c);
        Cell::new(c.x + entrance.x - top.x, c.y + entrance.y - top.y)
    }
}

/// The land about an entrance, asked of every draw.
pub struct Surface<'a> {
    land: &'a Area,
    here: Cell,
    /// The other entrances with floors to keep off.
    others: Vec<Cell>,
    /// What one can walk to from the entrance, once somebody asks.
    reached: OnceCell<Reached>,
}

impl<'a> Surface<'a> {
    pub fn about(land: &'a Area, entrance: &Place, others: Vec<Cell>) -> Self {
        Self {
            land,
            here: entrance.position.cell(),
            others,
            reached: OnceCell::new(),
        }
    }

    /// The first of `turns` in which nothing the land has is dug away: no water and no house above
    /// a floor, no other entrance nearer to it than its own, and firm ground to come up on.
    pub fn find(&self, built: &Built, turns: &[Turn]) -> Option<Site> {
        let above = |turn| above(turn, built.flights[0], self.here);
        let back = built.floors.iter().find_map(|floor| floor.back)?;
        let dug = || {
            let floors = built.floors.iter();
            floors.flat_map(|f| f.open.iter().chain(f.pit.iter()))
        };
        turns.iter().find_map(|&turn| {
            let above = above(turn);
            let out = above(back);
            let suits = dug().all(|c| self.may_be_dug_under(above(c))) && self.may_come_up(out);
            suits.then_some(Site {
                turn,
                out: Some(out),
            })
        })
    }

    fn may_be_dug_under(&self, c: Cell) -> bool {
        let own = c.distance_squared(self.here);
        self.land.tile(c).is_some_and(|tile| {
            let dry = tile.ground != Ground::Water && tile.feature != Some(Feature::House);
            dry && self.others.iter().all(|o| c.distance_squared(*o) > own)
        })
    }

    fn may_come_up(&self, out: Cell) -> bool {
        let reached = || {
            self.reached
                .get_or_init(|| Reached::from(self.land, self.here))
        };
        stands(self.land, out)
            && behind(self.land, self.here, out)
            && seen(self.land, out)
            && reached().has(out)
    }
}

/// For a land that suits no draw, as one drawn with water all about the entrance, or too small for
/// the place, as only tests make them: wherever one can come up nearest to where one should.
pub fn anywhere(land: &Area, entrance: &Place, built: &Built) -> Site {
    let turn = Turn::ALL[0];
    let here = entrance.position.cell();
    let back = built.floors.iter().find_map(|floor| floor.back);
    let wanted = above(turn, built.flights[0], here)(back.unwrap_or(built.flights[0].top));
    let reached = Reached::from(land, here);
    let free = reached.cells().filter(|&c| c != here && stands(land, c));
    Site {
        turn,
        out: free.min_by_key(|c| (c.distance_squared(wanted), *c)),
    }
}

/// Whether a ladder may come up on `c`. One that is there already is the one asked about: a
/// saved land has it, and has to give the same answer.
fn stands(land: &Area, c: Cell) -> bool {
    let Some(tile) = land.tile(c) else {
        return false;
    };
    let mut places = land.places().iter().filter(|p| p.position.cell() == c);
    let ours = places.all(|p| land.role(p.id) == Some(SiteRole::BackWay(EntranceKind::Crypt)));
    let clear = tile.feature.is_none_or(|f| f == Feature::Shaft);
    ours && clear && !tile.ground.is_road() && land.walkable(c)
}

/// Whether whoever comes from where the journey begins meets the entrance before the back way.
fn behind(land: &Area, entrance: Cell, out: Cell) -> bool {
    let start = land.start();
    out.distance_squared(start) > entrance.distance_squared(start)
}

/// Whether no tower stands in a line with `c`, where it would hide whoever comes up there from
/// one of the four sides one looks from.
fn seen(land: &Area, c: Cell) -> bool {
    const FAR: i32 = 14;
    let tower = |c| {
        let tile = land.tile(c);
        tile.is_some_and(|tile| tile.feature == Some(Feature::Landmark))
    };
    let line = |side| {
        let mut cells = (1..=FAR).flat_map(|far| {
            let at = go(c, side, far);
            [-1, 0, 1].map(|by| go(at, (side.1, side.0), by))
        });
        !cells.any(tower)
    };
    SIDES.into_iter().all(line)
}

/// The ground about `from` that one can walk to without going far.
struct Reached {
    from: Cell,
    there: Vec<bool>,
}

impl Reached {
    const FAR: i32 = 60;
    const SIDE: i32 = 2 * Self::FAR + 1;

    fn from(land: &Area, from: Cell) -> Self {
        let there = vec![false; (Self::SIDE * Self::SIDE) as usize];
        let mut reached = Self { from, there };
        reached.add(from);
        let mut queue = VecDeque::from([from]);
        while let Some(c) = queue.pop_front() {
            for side in SIDES {
                let next = go(c, side, 1);
                if !reached.has(next) && land.walkable(next) && reached.add(next) {
                    queue.push_back(next);
                }
            }
        }
        reached
    }

    fn slot(&self, c: Cell) -> Option<usize> {
        let (x, y) = (c.x - self.from.x + Self::FAR, c.y - self.from.y + Self::FAR);
        let near = (0..Self::SIDE).contains(&x) && (0..Self::SIDE).contains(&y);
        near.then_some((y * Self::SIDE + x) as usize)
    }

    fn has(&self, c: Cell) -> bool {
        self.slot(c).is_some_and(|slot| self.there[slot])
    }

    /// Whether it is near enough to be added.
    fn add(&mut self, c: Cell) -> bool {
        let slot = self.slot(c);
        slot.map(|slot| self.there[slot] = true).is_some()
    }

    fn cells(&self) -> impl Iterator<Item = Cell> + '_ {
        let there = self.there.iter().enumerate().filter(|(_, there)| **there);
        there.map(|(i, _)| {
            let (x, y) = (i as i32 % Self::SIDE, i as i32 / Self::SIDE);
            Cell::new(self.from.x + x - Self::FAR, self.from.y + y - Self::FAR)
        })
    }
}
