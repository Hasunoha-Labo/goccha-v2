//! What the rows of a building mean: on which sides of its cells the walls stand.
//!
//! A wall is thin and stands on a side of a cell. The cell it is written in is floor and belongs
//! to the room it is open to. The reading was decided in issue #240:
//!
//! 1. A wall cell (`#`, `w`, `d`) puts its wall on the outer side where it touches the outside,
//!    otherwise on the north and west.
//! 2. The walls of neighbouring wall cells join along the sides of the cells.
//! 3. A lone wall cell is a post, which nobody stands on.
//! 4. A closed pocket of wall cells alone is solid. One with a door in it is a passage.
//!
//! Rows are written as the building stands in the world, north at the top. Who turns a building turns
//! its rows and then reads them. A partition always goes to the north and west of the cells it is
//! written in, so the rooms of a turned plan may differ in size from those of the plan itself, and a
//! mirrored plan need not be the mirror of the other. Which way a building faces is the side its
//! door is on, and is written nowhere else.
//!
//! Rows hold at most [`MAX_SIDE`] marks, so all of this fits in fixed arrays and needs no memory of
//! its own: the studio's page runs the same code at every stroke.
use crate::{Cell, Reason, Refusal};

/// Most cells a building is wide and deep.
pub const MAX_SIDE: usize = 16;
/// Most storeys of a building.
pub const MAX_STOREYS: usize = 3;

const SIDE: i32 = MAX_SIDE as i32;
const NEXT: [(i32, i32); 4] = [(0, -1), (-1, 0), (1, 0), (0, 1)];
const DIAGONAL: [(i32, i32); 4] = [(-1, -1), (1, -1), (-1, 1), (1, 1)];

/// What stands on a side of a cell, the more solid the greater.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub enum Barrier {
    Door,
    Window,
    Wall,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Mark {
    Outside,
    Floor,
    Barrier(Barrier),
}

/// The rows of one storey, west to east and north to south from the building's corner.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Plan([[Mark; MAX_SIDE]; MAX_SIDE]);

impl Plan {
    /// `_`, and all that is beyond the rows, is outside. The cell of a refusal counts from the
    /// north-west corner of the plan.
    pub fn read<Row: AsRef<str>>(rows: &[Row]) -> Result<Self, Refusal> {
        let mut plan = [[Mark::Outside; MAX_SIDE]; MAX_SIDE];
        for (y, row) in rows.iter().enumerate() {
            for (x, letter) in row.as_ref().chars().enumerate() {
                let mark = match letter {
                    '_' => Mark::Outside,
                    // The studio's older marks for a bed, a counter, a table, a rug and a fire.
                    '.' | 'b' | 'c' | 't' | 'r' | 'f' => Mark::Floor,
                    '#' => Mark::Barrier(Barrier::Wall),
                    'w' => Mark::Barrier(Barrier::Window),
                    'd' => Mark::Barrier(Barrier::Door),
                    _ => return Err(Reason::PlanMark.at(cell(x, y))),
                };
                match plan.get_mut(y).and_then(|row| row.get_mut(x)) {
                    Some(place) => *place = mark,
                    None if mark == Mark::Outside => {}
                    None => return Err(Reason::BuildingSize.at(cell(x, y))),
                }
            }
        }
        let plan = Self(plan);
        if plan.cells().next().is_none() {
            return Err(Reason::BuildingEmpty.into());
        }
        Ok(plan)
    }

    /// The storeys of one building from the ground up, each within the one below it.
    pub fn storeys<Row: AsRef<str>>(storeys: &[Vec<Row>]) -> Result<Vec<Self>, Refusal> {
        if storeys.is_empty() {
            return Err(Reason::BuildingEmpty.into());
        }
        if storeys.len() > MAX_STOREYS {
            return Err(Reason::BuildingSize.into());
        }
        let mut plans: Vec<Self> = Vec::with_capacity(storeys.len());
        for rows in storeys {
            let plan = Self::read(rows)?;
            let past = |below: &Self| plan.cells().find(|&cell| !below.covers(cell));
            if let Some(cell) = plans.last().and_then(past) {
                return Err(Reason::Overhang.at(cell));
            }
            plans.push(plan);
        }
        Ok(plans)
    }

    /// The rows [`Self::read`] reads this from, no longer than they have to be.
    pub fn rows(&self) -> Vec<String> {
        let (wide, deep) = self.cells().fold((0, 0), |(wide, deep), cell| {
            (wide.max(cell.x + 1), deep.max(cell.y + 1))
        });
        let letter = |x, y| match self.mark(Cell::new(x, y)) {
            Mark::Outside => '_',
            Mark::Floor => '.',
            Mark::Barrier(Barrier::Wall) => '#',
            Mark::Barrier(Barrier::Window) => 'w',
            Mark::Barrier(Barrier::Door) => 'd',
        };
        let row = |y| (0..wide).map(|x| letter(x, y)).collect();
        (0..deep).map(row).collect()
    }

    /// Whether the building covers this cell, with floor or wall.
    pub fn covers(&self, cell: Cell) -> bool {
        self.mark(cell) != Mark::Outside
    }

    /// The cells the building covers, row by row.
    pub fn cells(&self) -> impl Iterator<Item = Cell> {
        all().filter(|&cell| self.covers(cell))
    }

    fn mark(&self, cell: Cell) -> Mark {
        match (usize::try_from(cell.x), usize::try_from(cell.y)) {
            (Ok(x), Ok(y)) if x < MAX_SIDE && y < MAX_SIDE => self.0[y][x],
            _ => Mark::Outside,
        }
    }

    fn barrier(&self, cell: Cell) -> Option<Barrier> {
        match self.mark(cell) {
            Mark::Barrier(barrier) => Some(barrier),
            Mark::Outside | Mark::Floor => None,
        }
    }

    /// Where the walls stand.
    pub fn walls(&self) -> Walls {
        let mut lines = Lines([[[false; MAX_SIDE + 1]; MAX_SIDE + 1]; 2]);
        let mut walls = Walls {
            north: [[None; MAX_SIDE + 1]; MAX_SIDE + 1],
            west: [[None; MAX_SIDE + 1]; MAX_SIDE + 1],
            solid: [[false; MAX_SIDE]; MAX_SIDE],
        };
        for cell in self.cells().filter(|&cell| self.barrier(cell).is_some()) {
            if !self.join(cell, &mut lines) {
                walls.solid[cell.y as usize][cell.x as usize] = true;
            }
        }
        for y in 0..=SIDE {
            for x in 0..=SIDE {
                let (at, cell) = ((x as usize, y as usize), Cell::new(x, y));
                let most_solid = |beside| self.barrier(cell).max(self.barrier(beside));
                if lines.0[ALONG_X][at.1][at.0] {
                    walls.north[at.1][at.0] = most_solid(Cell::new(x, y - 1));
                }
                if lines.0[ALONG_Y][at.1][at.0] {
                    walls.west[at.1][at.0] = most_solid(Cell::new(x - 1, y));
                }
            }
        }
        self.fill_pockets(&mut walls);
        walls
    }

    /// Draws the walls between this wall cell and those it joins. False for a post, which joins
    /// none.
    fn join(&self, cell: Cell, lines: &mut Lines) -> bool {
        let wall = |(x, y)| self.barrier(Cell::new(cell.x + x, cell.y + y)).is_some();
        let straight = NEXT.into_iter().filter(|&step| wall(step));
        let slanted = DIAGONAL
            .into_iter()
            .filter(|&(x, y)| wall((x, y)) && !wall((x, 0)) && !wall((0, y)));
        for step in straight.clone().chain(slanted.clone()) {
            // The other one of the two draws it if that comes first.
            if step > (0, 0) {
                self.connect(cell, step, lines);
            }
        }
        if slanted.clone().next().is_none() {
            let mut ends = straight.clone();
            if let (Some((x, _)), None) = (ends.next(), ends.next()) {
                // The free end of a run of cells is as long as the cell.
                let corner = self.corner(cell).at;
                let mut from = [cell.x, cell.y];
                let along = if x == 0 { ALONG_Y } else { ALONG_X };
                from[1 - along] = corner[1 - along];
                let mut to = from;
                to[along] += 1;
                lines.straight(from, to);
            }
        }
        straight.chain(slanted).next().is_some()
    }

    /// The corner of a wall cell that its wall goes through.
    fn corner(&self, cell: Cell) -> Corner {
        let outside = |x, y| !self.covers(Cell::new(cell.x + x, cell.y + y));
        // Outside at a corner only, between two cells of the building.
        let notch = |x, y| outside(x, y) && !outside(x, 0) && !outside(0, y);
        let choose = |low: bool, high: bool, low_notch: bool, high_notch: bool| match (low, high) {
            (true, _) => (0, true),
            (false, true) => (1, true),
            (false, false) if high_notch && !low_notch => (1, true),
            (false, false) => (0, low_notch && !high_notch),
        };
        let (x, x_outer) = choose(
            outside(-1, 0),
            outside(1, 0),
            notch(-1, -1) || notch(-1, 1),
            notch(1, -1) || notch(1, 1),
        );
        let (y, y_outer) = choose(
            outside(0, -1),
            outside(0, 1),
            notch(-1, -1) || notch(1, -1),
            notch(-1, 1) || notch(1, 1),
        );
        Corner {
            at: [cell.x + x, cell.y + y],
            outer: [x_outer, y_outer],
        }
    }

    /// Draws the wall from this cell's corner to that of the wall cell one step east, south or
    /// aslant.
    fn connect(&self, cell: Cell, (x, y): (i32, i32), lines: &mut Lines) {
        let next = Cell::new(cell.x + x, cell.y + y);
        let (from, to) = (self.corner(cell), self.corner(next));
        if x != 0 && y != 0 {
            let shared = [cell.x + 1, cell.y + i32::from(y > 0)];
            lines.around(from.at, shared);
            lines.around(shared, to.at);
            return;
        }
        let along = if x == 0 { ALONG_Y } else { ALONG_X };
        let across = 1 - along;
        // Where the two are not in line, the wall turns once: at the corner of the one that lies
        // on the outside, or else between the two.
        let turn = match (from.outer[across], to.outer[across]) {
            (true, false) => from.at[along],
            (false, true) => to.at[along],
            _ => [next.x, next.y][along],
        };
        let (mut first, mut second) = (from.at, to.at);
        first[along] = turn;
        second[along] = turn;
        lines.straight(from.at, first);
        lines.straight(first, second);
        lines.straight(second, to.at);
    }

    /// Makes the closed pockets solid. It goes from wall cell to wall cell where no wall is
    /// between them and never through a room.
    fn fill_pockets(&self, walls: &mut Walls) {
        let mut seen = walls.solid;
        for start in self.cells() {
            if self.barrier(start).is_none() || seen[start.y as usize][start.x as usize] {
                continue;
            }
            let mut pocket = [start; MAX_SIDE * MAX_SIDE];
            let (mut done, mut found, mut closed) = (0, 1, true);
            seen[start.y as usize][start.x as usize] = true;
            while done < found {
                let cell = pocket[done];
                done += 1;
                closed &= self.barrier(cell) != Some(Barrier::Door);
                for (x, y) in NEXT {
                    let next = Cell::new(cell.x + x, cell.y + y);
                    if walls.between(cell, next).is_some() || walls.solid(next) {
                        continue;
                    }
                    if self.barrier(next).is_none() {
                        closed = false;
                    } else if !seen[next.y as usize][next.x as usize] {
                        seen[next.y as usize][next.x as usize] = true;
                        pocket[found] = next;
                        found += 1;
                    }
                }
            }
            if closed {
                for cell in &pocket[..found] {
                    walls.solid[cell.y as usize][cell.x as usize] = true;
                }
            }
        }
    }
}

/// Where the walls of a storey stand, on the sides of its cells.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Walls {
    north: [[Option<Barrier>; MAX_SIDE + 1]; MAX_SIDE + 1],
    west: [[Option<Barrier>; MAX_SIDE + 1]; MAX_SIDE + 1],
    solid: [[bool; MAX_SIDE]; MAX_SIDE],
}

impl Walls {
    /// What stands on the north side of a cell. The south side is the north side of the next cell.
    pub fn north(&self, cell: Cell) -> Option<Barrier> {
        of(&self.north, cell).flatten()
    }

    /// What stands on the west side of a cell. The east side is the west side of the next cell.
    pub fn west(&self, cell: Cell) -> Option<Barrier> {
        of(&self.west, cell).flatten()
    }

    /// What one meets stepping from a cell to the one north, west, east or south of it. A wall and
    /// a window stop the step.
    pub fn between(&self, from: Cell, to: Cell) -> Option<Barrier> {
        debug_assert_eq!((from.x - to.x).abs() + (from.y - to.y).abs(), 1);
        let further = Cell::new(from.x.max(to.x), from.y.max(to.y));
        if from.x == to.x {
            self.north(further)
        } else {
            self.west(further)
        }
    }

    /// Whether the whole cell is wall: a post, or the inside of a thick wall. Nobody stands on it.
    pub fn solid(&self, cell: Cell) -> bool {
        of(&self.solid, cell).unwrap_or(false)
    }
}

/// Places in a point `[x, y]`, and in [`Lines`].
const ALONG_X: usize = 0;
const ALONG_Y: usize = 1;

struct Corner {
    at: [i32; 2],
    /// Whether the outside decided its x and its y.
    outer: [bool; 2],
}

/// The sides a wall runs along: the north sides of cells, then the west sides.
struct Lines([[[bool; MAX_SIDE + 1]; MAX_SIDE + 1]; 2]);

impl Lines {
    fn straight(&mut self, a: [i32; 2], b: [i32; 2]) {
        let along = if a[1] == b[1] { ALONG_X } else { ALONG_Y };
        for step in a[along].min(b[along])..a[along].max(b[along]) {
            let mut at = a;
            at[along] = step;
            self.0[along][at[1] as usize][at[0] as usize] = true;
        }
    }

    /// Along the sides of the cell that has both corners. Between opposite corners it goes over
    /// the north or south side first.
    fn around(&mut self, a: [i32; 2], b: [i32; 2]) {
        self.straight(a, [b[0], a[1]]);
        self.straight([b[0], a[1]], b);
    }
}

fn of<T: Copy, const N: usize>(rows: &[[T; N]; N], cell: Cell) -> Option<T> {
    let (x, y) = (usize::try_from(cell.x).ok()?, usize::try_from(cell.y).ok()?);
    rows.get(y)?.get(x).copied()
}

fn cell(x: usize, y: usize) -> Cell {
    let whole = |n| i32::try_from(n).unwrap_or(i32::MAX);
    Cell::new(whole(x), whole(y))
}

fn all() -> impl Iterator<Item = Cell> {
    (0..SIDE).flat_map(|y| (0..SIDE).map(move |x| Cell::new(x, y)))
}
