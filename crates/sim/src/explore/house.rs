//! Composes a house from its definition ([`goccha_definitions::house`]): the rows of its storeys
//! and where its fire is. No finished plan is kept anywhere.
//!
//! A house is laid out along its frontage, `x` to the right as one looks out of the door and `y`
//! from the front to the back, and written down as it stands in the world. What is decided along
//! the frontage is the line a wall stands on. A partition is read on the north and west of the
//! cells it is written in ([`goccha_map::Plan`]), so it is written in the cells to the south or
//! east of its line: the rooms are the same size whichever way the house faces.
use super::dungeon::mix;
use super::surface::{BuildingRole, Livelihood};
use goccha_definitions::house::{Annex, FILE, House, Houses, Kind, ROOM_CELLS};
use goccha_map::{Building, Catalogue, Cell, Facing, Plan, Storey, Thing};
use std::collections::{BTreeMap, BTreeSet};
use std::sync::LazyLock;

/// What the settlements are built from, as it is in the repository this was built from. A land
/// follows from its seed alone, so the sizes of its houses are as fixed as the breadth of its roads.
pub(super) struct Shipped {
    pub houses: Houses,
    pub known: Catalogue,
}

pub(super) static SHIPPED: LazyLock<Shipped> = LazyLock::new(|| {
    let houses = include_str!("../../../../content/houses/houses.json");
    let exterior = include_str!("../../../../client/exterior/catalog.json");
    let furniture = include_str!("../../../../client/furniture/catalog.json");
    Shipped {
        houses: goccha_definitions::read(FILE, houses).expect("valid built-in houses"),
        known: Catalogue::read(exterior, furniture).expect("valid built-in catalogues"),
    }
});

/// What a building of this role is built as.
pub(super) fn kind(role: BuildingRole) -> Kind {
    use Livelihood::*;
    match role {
        BuildingRole::GeneralStore => Kind::GeneralStore,
        BuildingRole::TavernInn => Kind::TavernInn,
        BuildingRole::TownHall => Kind::TownHall,
        BuildingRole::Chapel => Kind::Chapel,
        BuildingRole::House => Kind::House,
        BuildingRole::Workshop(Mining | Trade) => Kind::Smithy,
        BuildingRole::Workshop(Farming | Fishing | Forestry) => Kind::Storehouse,
    }
}

/// The rows of a house as it stands in the world, from the ground up.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Rows {
    pub storeys: Vec<Vec<String>>,
    /// Where the fire is, and into which room it looks.
    pub fire: Option<(Cell, Facing)>,
}

const SIDES: [(i32, i32); 4] = [(0, -1), (-1, 0), (1, 0), (0, 1)];

/// A rectangle of cells along the frontage, the high ends exclusive.
#[derive(Clone, Copy, Debug)]
struct Part {
    low: Cell,
    high: Cell,
    storeys: usize,
}

impl Part {
    fn new((x, y): (i32, i32), wide: u32, deep: u32, storeys: u32) -> Self {
        Self {
            low: Cell::new(x, y),
            high: Cell::new(x + wide as i32, y + deep as i32),
            storeys: storeys as usize,
        }
    }

    fn size(&self) -> (i32, i32) {
        (self.high.x - self.low.x, self.high.y - self.low.y)
    }

    fn has(&self, c: Cell) -> bool {
        (self.low.x..self.high.x).contains(&c.x) && (self.low.y..self.high.y).contains(&c.y)
    }
}

/// A wall inside with one way through, on the line before row `y`.
#[derive(Clone, Copy, Debug)]
struct Partition {
    y: i32,
    from: i32,
    to: i32,
    door: i32,
}

/// What is decided along the frontage, before anything is written down.
struct Layout {
    front: Facing,
    wide: i32,
    deep: i32,
    parts: Vec<Part>,
    partitions: Vec<Partition>,
    door: Cell,
    /// Whether the ridge of the main part runs from the front to the back.
    ridge_back: bool,
    /// The cell of the fire and the way it looks.
    fire: Option<(Cell, (i32, i32))>,
    /// How many cells lie between the fire and the end of the ridge above it; `None` where that
    /// ridge is the wing's, which runs on into the main part.
    from_end: Option<i32>,
}

fn beside(c: Cell, (dx, dy): (i32, i32)) -> Cell {
    Cell::new(c.x + dx, c.y + dy)
}

/// The cell in the middle of `from..to`; of two, the later one where `late` says so.
fn middle(from: i32, to: i32, late: bool) -> i32 {
    (from + to - i32::from(!late)) / 2
}

/// Whether cell `i` touches the middle line of `from..to`.
fn on_middle(i: i32, from: i32, to: i32) -> bool {
    [false, true]
        .map(|late| middle(from, to, late))
        .contains(&i)
}

fn partition(y: i32, from: i32, to: i32, fire: Option<Cell>, late: bool) -> Partition {
    // The wall behind a fire stays whole, and the corners too.
    let fire = fire.filter(|c| c.y == y - 1);
    let door = (from + 1..to - 1).max_by_key(|&x| {
        let from_fire = fire.map_or(0, |c| (x - c.x).abs());
        (from_fire, -(x - middle(from, to, late)).abs())
    });
    let door = door.expect("no part is less than three cells wide");
    Partition { y, from, to, door }
}

impl Layout {
    /// `gable_to_street` where the look asks for it: a square is then no free choice.
    fn new(house: &House, front: Facing, draw: u64, gable_to_street: bool) -> Self {
        let drawn = |tag: u64| mix(draw ^ mix(tag));
        let size = house.sizes[(drawn(0) % house.sizes.len() as u64) as usize];
        let mirrored = drawn(1) & 1 == 1;
        let (wide, long) = (size.width_cells.get(), size.depth_cells.get());
        let main = |y| Part::new((0, y), wide, long, house.storeys.get());
        let (main, annex) = match house.annex {
            None => (main(0), None),
            Some(Annex::Tower(tower)) => {
                let (across, deep) = (tower.width_cells.get(), tower.depth_cells.get());
                let at = ((wide - across) as i32 / 2, 0);
                let annex = Part::new(at, across, deep, tower.storeys.get());
                (main(deep as i32), Some(annex))
            }
            Some(Annex::Wing(wing)) => {
                let (across, deep) = (wing.width_cells.get(), wing.depth_cells.get());
                let x = if mirrored { 0 } else { (wide - across) as i32 };
                let annex = Part::new((x, long as i32), across, deep, house.storeys.get());
                (main(0), Some(annex))
            }
        };
        let back = house.back_room_cells.map(|deep| deep.get());
        let back = back.filter(|back| back + ROOM_CELLS <= long);
        let back = back.map(|back| main.high.y - back as i32);
        // Along the longer side. A square leaves the choice.
        let ridge_back = long > wide || long == wide && (gable_to_street || drawn(3) & 1 == 1);
        let wing = annex.filter(|annex| annex.low.y == main.high.y);
        let fire = (house.fire.as_ref()).map(|_| fire(&main, wing, back, ridge_back, mirrored));
        let from_end = fire.and_then(|(c, _)| {
            let (i, n) = match ridge_back {
                true => (c.y - main.low.y, long as i32),
                false => (c.x, wide as i32),
            };
            wing.is_none().then_some(i.min(n - 1 - i))
        });

        let (wide, at) = (wide as i32, fire.map(|(c, _)| c));
        let back = back.map(|y| partition(y, 0, wide, at, mirrored));
        let joint = annex.map(|annex| {
            let y = annex.low.y.max(main.low.y);
            partition(y, annex.low.x, annex.high.x, at, mirrored)
        });
        let parts: Vec<_> = std::iter::once(main).chain(annex).collect();
        Self {
            front,
            wide,
            deep: parts.iter().map(|part| part.high.y).fold(0, i32::max),
            parts,
            partitions: back.into_iter().chain(joint).collect(),
            door: Cell::new(middle(0, wide, mirrored), 0),
            ridge_back,
            fire,
            from_end,
        }
    }

    /// A cell along the frontage as one of the world, from the building's north-west corner.
    fn world(&self, c: Cell) -> Cell {
        let (left, back) = (self.wide - 1 - c.x, self.deep - 1 - c.y);
        match self.front {
            Facing::South => Cell::new(c.x, back),
            Facing::East => Cell::new(back, left),
            Facing::North => Cell::new(left, c.y),
            Facing::West => Cell::new(c.y, c.x),
        }
    }

    fn rows(&self, storey: usize) -> Vec<String> {
        let marks = self.marks(storey);
        let (wide, deep) = match self.front {
            Facing::South | Facing::North => (self.wide, self.deep),
            Facing::East | Facing::West => (self.deep, self.wide),
        };
        let mut rows = vec![vec!['_'; wide as usize]; deep as usize];
        for (c, mark) in marks {
            let c = self.world(c);
            rows[c.y as usize][c.x as usize] = mark;
        }
        rows.into_iter().map(String::from_iter).collect()
    }

    fn written(&self) -> Rows {
        let highest = self.parts.iter().map(|part| part.storeys).max();
        Rows {
            storeys: (0..highest.unwrap_or(0))
                .map(|storey| self.rows(storey))
                .collect(),
            fire: self.fire.map(|(c, way)| {
                let (from, to) = (self.world(c), self.world(beside(c, way)));
                let facing = match (to.x - from.x, to.y - from.y) {
                    (0, 1) => Facing::South,
                    (1, 0) => Facing::East,
                    (0, _) => Facing::North,
                    _ => Facing::West,
                };
                (from, facing)
            }),
        }
    }

    fn marks(&self, storey: usize) -> BTreeMap<Cell, char> {
        let parts = self.parts.iter().filter(|part| part.storeys > storey);
        let parts: Vec<_> = parts.collect();
        let covers = |c: Cell| parts.iter().any(|part| part.has(c));
        let cells = (0..self.deep).flat_map(|y| (0..self.wide).map(move |x| Cell::new(x, y)));
        let mark = |c: Cell| {
            let outer = SIDES.iter().any(|&side| !covers(beside(c, side)));
            (c, if outer { '#' } else { '.' })
        };
        let mut marks: BTreeMap<_, _> = cells.filter(|&c| covers(c)).map(mark).collect();
        // No window goes here. A chimney passes through the storeys above its fire.
        let mut kept: BTreeSet<Cell> = self.fire.iter().map(|&(c, _)| c).collect();
        for wall in &self.partitions {
            for x in wall.from..wall.to {
                let sides = [Cell::new(x, wall.y - 1), Cell::new(x, wall.y)];
                if sides.iter().all(|&c| covers(c)) {
                    let south_or_east = |c: &Cell| self.world(*c).x + self.world(*c).y;
                    let c = sides.into_iter().max_by_key(south_or_east);
                    marks.insert(
                        c.expect("one of two"),
                        if x == wall.door { 'd' } else { '#' },
                    );
                    // Both, so that the windows are the same on every side.
                    kept.extend(sides);
                }
            }
        }
        if storey == 0 {
            marks.insert(self.door, 'd');
            kept.insert(self.door);
        }
        for side in SIDES {
            windows(&mut marks, &kept, side);
        }
        marks
    }
}

/// The chimney comes out of the ridge. So the fire is on the line below it: against the wall towards
/// the wing, whose own ridge runs over it, against that of the back room at `back` where that is on
/// or across the line, or else against the end wall.
fn fire(
    main: &Part,
    wing: Option<Part>,
    back: Option<i32>,
    ridge_back: bool,
    mirrored: bool,
) -> (Cell, (i32, i32)) {
    // Of two cells, the one away from a wing.
    let x = middle(main.low.x, main.high.x, mirrored);
    let crossed = |y: &i32| ridge_back || on_middle(y - 1, main.low.y, main.high.y);
    if let Some(wing) = wing {
        let x = middle(wing.low.x, wing.high.x, mirrored);
        return (Cell::new(x, main.high.y - 1), (0, -1));
    }
    if let Some(y) = back.filter(crossed) {
        return (Cell::new(x, y - 1), (0, -1));
    }
    if ridge_back {
        return (Cell::new(x, main.high.y - 1), (0, -1));
    }
    let y = middle(main.low.y, main.high.y, mirrored);
    if mirrored {
        (Cell::new(main.high.x - 1, y), (-1, 0))
    } else {
        (Cell::new(main.low.x, y), (1, 0))
    }
}

/// The first of `form`, a half hip and a gable whose ridge reaches over a cell `from_end` cells from
/// its end, on a part `short` cells across: a hip falls away at the end as it does at the sides, and a
/// half hip only what is higher than three half cells. `client/exterior` draws them so.
fn roof_over(form: &str, from_end: i32, short: i32) -> &str {
    let reach = 2 * from_end + 2;
    match form {
        "hip" if reach >= short => form,
        "hip" | "half_hip" if reach >= short - 3 => "half_hip",
        _ => "gable",
    }
}

/// The rows of `house` in the size and with the hand that `draw` says.
pub fn rows(house: &House, front: Facing, draw: u64) -> Rows {
    Layout::new(house, front, draw, false).written()
}

/// Windows in the outer walls on one side: about one to three cells, evenly, and none at a corner.
fn windows(marks: &mut BTreeMap<Cell, char>, kept: &BTreeSet<Cell>, side: (i32, i32)) {
    let along = (side.1.abs(), side.0.abs());
    let back = (-along.0, -along.1);
    let faces = |marks: &BTreeMap<Cell, char>, c| {
        marks.contains_key(&c) && !marks.contains_key(&beside(c, side))
    };
    let may = |marks: &BTreeMap<Cell, char>, c| {
        faces(marks, c)
            && !kept.contains(&c)
            && faces(marks, beside(c, along))
            && faces(marks, beside(c, back))
    };
    let starts = marks.keys().copied();
    let starts: Vec<_> = starts
        .filter(|&c| may(marks, c) && !may(marks, beside(c, back)))
        .collect();
    for start in starts {
        let run = std::iter::successors(Some(start), |&c| Some(beside(c, along)));
        let run: Vec<_> = run.take_while(|&c| may(marks, c)).collect();
        let (n, count) = (run.len(), run.len().div_ceil(3));
        for j in 0..count.div_ceil(2) {
            let i = ((2 * j + 1) * n / count).saturating_sub(1) / 2;
            marks.insert(run[i], 'w');
            marks.insert(run[n - 1 - i], 'w');
        }
    }
}

/// The rows of a storey as they show from outside: nothing within the outer cells is told.
pub fn outside(plan: &Plan) -> Vec<String> {
    let mut rows = plan.rows();
    for c in plan.cells() {
        if SIDES.iter().all(|&side| plan.covers(beside(c, side))) {
            let at = c.x as usize;
            rows[c.y as usize].replace_range(at..=at, ".");
        }
    }
    rows
}

/// `house` built with its north-west corner at `at`; `None` where `known` lacks a name of the
/// definition or its fire is no piece that stands in a room.
pub fn build(
    house: &House,
    at: Cell,
    front: Facing,
    draw: u64,
    known: &Catalogue,
) -> Option<Building> {
    let chosen = mix(draw ^ mix(2));
    let purpose = &house.exteriors[(chosen >> 32) as usize % house.exteriors.len()];
    let mut look = known.look(purpose.as_str(), chosen as u32)?;
    // Goods go up under the gable over the door, so a square has one there.
    let hoist = look.get("attic") == Some(&"hoist".into());
    let hoist = hoist && look.get("hoists") == Some(&"door".into());
    let layout = Layout::new(house, front, draw, hoist);
    // Which way the ridge of a square runs is a choice of the look, and here the fire's.
    let north_to_south = layout.ridge_back == matches!(front, Facing::South | Facing::North);
    let way = if north_to_south { "deep" } else { "wide" };
    look.insert("ridge_way".into(), way.into());
    if let (Some(from_end), Some(form)) = (layout.from_end, look.get("form")) {
        let (across, along) = layout.parts[0].size();
        let form = roof_over(form.as_str()?, from_end, across.min(along)).to_owned();
        look.insert("form".into(), form.into());
    }

    let Rows { storeys, fire } = layout.written();
    let plans = Plan::storeys(&storeys).ok()?.into_iter();
    let empty = |plan| Storey {
        plan,
        things: vec![],
    };
    let mut storeys: Vec<_> = plans.map(empty).collect();
    if let (Some(piece), Some((at, facing))) = (&house.fire, fire) {
        let (piece, on) = (piece.to_string(), vec![]);
        let thing = Thing {
            piece,
            at,
            facing,
            on,
        };
        known.holds(&thing).ok()?;
        storeys[0].things.push(thing);
    }
    Some(Building {
        at,
        purpose: purpose.to_string(),
        storeys,
        stairs: vec![],
        look,
    })
}
