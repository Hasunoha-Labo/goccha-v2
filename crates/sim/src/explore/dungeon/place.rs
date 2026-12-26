//! A place below an entrance, dug from what is written of its kind: all its floors, the flights
//! between them, another way out, and room for those who live there and for its chests.
//!
//! The same journey, entrance, description and plan always give the same place. Every number is
//! whole, every set has an order, and each use has a stream of its own, so that a change in one
//! leaves the others as they were. A draw is kept only if [`proof`] finds nothing wrong with it.
//! How many are tried is counted, never timed.
mod crypt;
mod dwell;
mod flight;
mod grid;
mod proof;
mod rooms;
mod site;
mod stone;
#[cfg(test)]
mod tests;
mod things;

use super::corner::Stand;
use super::layout::Draw;
use super::{FloorLaws, Laid, Leads, Steps, Storey, Way, mix};
use crate::explore::spatial::Plane;
use crate::explore::{Area, Cell, Feature, Ground, Place as Entrance, Tile};
use dwell::Lives;
use flight::Flight;
use goccha_definitions::place::{Dig, Mouth, Place};
use goccha_definitions::{Fault, Key};
use grid::{Floor, block, shuffle};
use site::{Site, Turn};
use std::collections::{BTreeMap, BTreeSet};
use std::sync::{Arc, Mutex, PoisonError};
pub use stone::{Masonry, Stone};
pub use things::{Gift, Piece};

/// Why a draw was given up.
type Redo = &'static str;

/// Bump it when a change here gives the same inputs another place.
const VERSION: u64 = 1;
const PLACES: u64 = 64;
const FLOORS: usize = 256;
const TRIES: u64 = 16;

/// What a stream of numbers is for.
#[derive(Clone, Copy)]
enum Use {
    Plan = 1,
    Dens,
    Ground,
    Post,
    Den,
    Chests,
    Land,
    Stone,
    Things,
}

fn stream(key: u64, use_: Use, parts: [u64; 3]) -> Draw {
    let first = mix(key ^ mix(use_ as u64));
    Draw::new(parts.into_iter().fold(first, |key, part| mix(key ^ part)))
}

/// Everything about a place that is settled before its first draw.
pub struct Brief<'a> {
    place: &'a Place,
    /// Which of its plans.
    parts: &'a [Vec<Key>],
    storeys: usize,
    key: u64,
}

impl<'a> Brief<'a> {
    /// `key` is the journey's own for this entrance.
    pub fn new(place: &'a Place, key: u64) -> Self {
        let mut draw = stream(key, Use::Plan, [VERSION, 0, 0]);
        let weight = |plan: &goccha_definitions::place::Plan| plan.weight.get() as usize;
        let mut at = draw.below(place.plans.iter().map(weight).sum());
        let mut plans = place.plans.iter();
        let plan = plans.find(|plan| {
            let here = at < weight(plan);
            at = at.wrapping_sub(weight(plan));
            here
        });
        Self::of(place, plan.expect("within the sum"), key)
    }

    fn of(place: &'a Place, plan: &'a goccha_definitions::place::Plan, key: u64) -> Self {
        Self {
            place,
            parts: &plan.below,
            storeys: plan.storeys.get() as usize,
            key,
        }
    }

    fn draft(&self, again: u64) -> Draft<'a> {
        Draft {
            place: self.place,
            parts: self.parts,
            storeys: self.storeys,
            key: self.key,
            again,
            attempt: 0,
            must: vec![false; self.parts.len()],
            above: Vec::new(),
        }
    }
}

/// A place while it is dug, one floor below the other.
struct Draft<'a> {
    place: &'a Place,
    parts: &'a [Vec<Key>],
    storeys: usize,
    key: u64,
    again: u64,
    attempt: u64,
    /// Which floors have to have a den.
    must: Vec<bool>,
    above: Vec<Floor>,
}

/// What one try at a floor gives.
struct Dug {
    floor: Floor,
    /// The flight down to it, from the first floor only: every other knows its own.
    mouth: Option<Flight>,
    down: Option<Flight>,
}

/// A whole place.
#[derive(Clone, Debug)]
pub struct Built {
    pub floors: Vec<Floor>,
    /// The one down to each floor.
    pub flights: Vec<Flight>,
    /// Room for two, the first to be filled first.
    pub chests: [(usize, Stand); 2],
    walls: Vec<BTreeMap<Cell, Stone>>,
    things: Vec<Vec<things::Thing>>,
}

/// How often what was tried, and why it was given up.
#[derive(Clone, Debug, Default)]
pub struct Tally {
    pub places: u64,
    pub floors: usize,
    pub given_up: BTreeMap<Redo, usize>,
}

impl Draft<'_> {
    fn is(&self, nth: usize, part: &str) -> bool {
        self.parts[nth].iter().any(|id| id.as_str() == part)
    }

    fn is_first(&self, nth: usize) -> bool {
        nth == 0
    }

    fn storeys(&self) -> usize {
        self.storeys
    }

    fn counted(&self, nth: usize) -> bool {
        counted(self.place, &self.parts[nth])
    }

    /// How far down floor `nth` lies below the one above it, or below the ground [voxels].
    fn drop(&self, nth: usize) -> i32 {
        let drop = match (nth, self.place.mouth) {
            (0, Mouth::Flight(way) | Mouth::Ramp(way)) => way.most_voxels.get(),
            _ => {
                let parts = self.parts[nth].iter().filter_map(|id| self.place.floor(id));
                let over = parts.filter_map(|f| Some(f.over.as_ref()?.drop_voxels.get()));
                over.max().unwrap_or(self.place.drop_voxels.get())
            }
        };
        drop as i32
    }

    fn room(&self, floor: &mut Floor, id: &str, cells: BTreeSet<Cell>) {
        let mut rooms = self.place.rooms.iter();
        let kind = rooms.position(|room| room.id.as_str() == id);
        let kind = kind.expect("asked for as the laws were read");
        floor.rooms.push(grid::Room { kind, cells });
    }

    fn lives(&self) -> Lives {
        let den = self.place.den;
        Lives {
            sight: den.most_sight_units.get() as i32,
            most: den.most_creatures.get() as usize,
        }
    }

    /// Whether the way on leads through the gate of this room, so that it never closes.
    fn way_on(&self, kind: usize) -> bool {
        let gate = self.place.rooms[kind].gate.as_ref();
        gate.is_none_or(|gate| gate.way_on)
    }

    fn may_be_shut(&self, kind: usize) -> bool {
        !self.way_on(kind)
    }

    fn draw(&self, use_: Use, nth: usize) -> Draw {
        stream(self.key, use_, [self.again, nth as u64, self.attempt])
    }
}

fn counted(place: &Place, parts: &[Key]) -> bool {
    let mut parts = parts.iter().filter_map(|id| place.floor(id));
    parts.any(|floor| floor.counted)
}

/// Whether `place` can be dug as it is told of, for a first creature that notices as far as
/// `sight`, and one that no journey and no land has a part in. Only for a kind that is dug here
/// yet.
pub fn diggable(place: &Place, sight: Option<i32>) -> Result<Arc<Built>, Fault> {
    let fault = |field: &str, reason: String| Err(Fault::new(field, reason));
    let Dig::Rows = place.dig else {
        return fault("dig", "only rows are dug on several floors yet".into());
    };
    let most = place.den.most_sight_units.get() as i32;
    if let Some(sight) = sight.filter(|&sight| sight > most) {
        let reason = format!("less than the {sight} of the one posted in sight of each arrival");
        return fault("den.most_sight_units", reason);
    }
    let missing = |id: &&&str| place.rooms.iter().all(|room| room.id.as_str() != **id);
    if let Some(id) = crypt::ROOMS.iter().find(missing) {
        return fault("rooms", format!("it has no {id}"));
    }
    for (i, plan) in place.plans.iter().enumerate() {
        let floors: Vec<_> = plan.below.iter().flatten().map(Key::as_str).collect();
        if floors != crypt::FLOORS || plan.below.last().is_none_or(|last| last.len() > 1) {
            let order = crypt::FLOORS.join(", ");
            return fault(
                &format!("plans[{i}].below"),
                format!("its floors are {order}, the last one alone"),
            );
        }
    }
    spare(place).ok_or_else(|| Fault::new(".", "no floors can be dug with all it asks for"))
}

/// The first of the crypts that no journey is behind. Every journey that is opened asks for it,
/// of the same file each time, so the last one is kept.
fn spare(place: &Place) -> Option<Arc<Built>> {
    static LAST: Mutex<Option<(Place, Arc<Built>)>> = Mutex::new(None);
    let mut last = LAST.lock().unwrap_or_else(PoisonError::into_inner);
    if let Some((_, built)) = last.as_ref().filter(|(own, _)| own == place) {
        return Some(built.clone());
    }
    let any = |key| build(&Brief::new(place, key), |_| true, &mut Tally::default());
    let built = Arc::new((0..4).find_map(any)?);
    *last = Some((place.clone(), built.clone()));
    Some(built)
}

/// What a floor has room for, in the cells of its [`Area`].
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Lived {
    /// Where the one waits that is met first. None on all floors but the first.
    pub post: Option<Cell>,
    /// Room for the largest den, the middle of it first, or for none.
    pub den: Vec<Cell>,
    /// What the place leads to.
    pub goal: Option<Cell>,
    /// Room for the chests of the whole place, on the first floor: which floor each is on.
    pub chests: Vec<(usize, Stand)>,
    pub walls: BTreeMap<Cell, Stone>,
    /// What is put down there to stay, where, and to which side it looks.
    pub things: Vec<(Piece, Stand)>,
    /// What lies on them for anybody to take.
    pub gifts: Vec<Gift>,
}

/// The place of the journey's own `key` below `land`, and where it lies, if the counted tries
/// give one that suits it and keeps off the `others` that are entrances as well.
pub fn settle(
    place: &Place,
    key: u64,
    land: &Area,
    entrance: &Entrance,
    others: Vec<Cell>,
) -> Option<(Built, Site)> {
    // Only tests make lands so small, and none of them has room for any draw.
    if land.width().min(land.height()) < grid::WIDTH {
        return None;
    }
    let mut turns = Turn::ALL;
    shuffle(&mut stream(key, Use::Land, [0; 3]), &mut turns);
    let surface = site::Surface::about(land, entrance, others);
    let mut site = None;
    let suits = |built: &Built| {
        site = surface.find(built, &turns);
        site.is_some()
    };
    let built = build(&Brief::new(place, key), suits, &mut Tally::default())?;
    Some((built, site?))
}

/// The floors below `entrance`, from the first one down, and the cell of `land` where the other
/// way out comes up. Always some: where no draw suits the land, one that is the same everywhere.
pub fn excavate(
    laws: &FloorLaws,
    key: u64,
    land: &Area,
    entrance: &Entrance,
) -> (Vec<Storey>, Option<Cell>) {
    let others = laws.others(land, entrance);
    let settled = settle(&laws.crypt, key, land, entrance, others);
    let (built, site) = settled.unwrap_or_else(|| {
        let built = Built::clone(&laws.spare);
        let site = site::anywhere(land, entrance, &built);
        (built, site)
    });
    (storeys(&built, site, entrance), site.out)
}

fn storeys(built: &Built, Site { turn, out }: Site, entrance: &Entrance) -> Vec<Storey> {
    let plane = |nth| Plane::nth_below(entrance.id, nth);
    let out = out.map_or(entrance.position, Cell::center);
    let steps = |flight: &Flight, down: bool| {
        let (x, y) = turn.step(flight.way);
        let gap = if down { flight.gap() } else { flight.steps() };
        Some(Steps {
            towards: if down { (x, y) } else { (-x, -y) },
            cells: flight.run(),
            gap: gap.len() as i32,
            drop_voxels: flight.drop,
        })
    };
    let stand = |stand: Stand| {
        let (x, y) = turn.step((stand.facing.0.into(), stand.facing.1.into()));
        Stand {
            at: turn.cell(stand.at),
            facing: (x as i8, y as i8),
        }
    };
    // A thing keeps its form where the place is mirrored, so its own cell is the one that no other
    // lies behind or to the left of, as it looks.
    let put = |thing: &things::Thing| {
        let (x, y) = turn.step(thing.faces);
        let cells: BTreeSet<_> = thing.cells.iter().map(|&c| turn.cell(c)).collect();
        let first = |c: &&Cell| {
            let before = [grid::go(**c, (x, y), -1), grid::go(**c, (y, -x), -1)];
            before.iter().all(|c| !cells.contains(c))
        };
        let at = *cells.iter().find(first).expect("a block of cells");
        let facing = (x as i8, y as i8);
        (thing.piece, Stand { at, facing })
    };
    let floors = built.floors.iter().zip(&built.flights).enumerate();
    floors
        .map(|(nth, (floor, flight))| {
            let mut ways = vec![Way {
                at: turn.cell(flight.foot()),
                leads: Leads::Up,
                to: nth.checked_sub(1).map(plane).unwrap_or_default(),
                arrival: match nth {
                    0 => entrance.position,
                    _ => turn.cell(flight.top).center(),
                },
                steps: steps(flight, false),
                walk: None,
            }];
            ways.extend(built.flights.get(nth + 1).map(|next| Way {
                at: turn.cell(next.top),
                leads: Leads::Down,
                to: plane(nth + 1),
                arrival: turn.cell(next.foot()).center(),
                steps: steps(next, true),
                walk: None,
            }));
            ways.extend(floor.back.map(|back| Way {
                at: turn.cell(back),
                leads: Leads::Out,
                to: Plane::default(),
                arrival: out,
                steps: None,
                walk: None,
            }));
            let mut things: Vec<_> = built.things[nth].iter().map(put).collect();
            let laid = things
                .iter()
                .map(|&(piece, own)| things::laid_on(piece, own));
            let (dishes, gifts): (Vec<_>, Vec<_>) = laid.unzip();
            things.extend(dishes.into_iter().flatten());
            let lived = Lived {
                post: floor.post.map(|c| turn.cell(c)),
                den: floor.den.iter().map(|&c| turn.cell(c)).collect(),
                goal: floor.goal().map(|c| turn.cell(c)),
                chests: match nth {
                    0 => built.chests.map(|(i, own)| (i, stand(own))).to_vec(),
                    _ => Vec::new(),
                },
                walls: built.walls[nth]
                    .iter()
                    .map(|(&c, &s)| (turn.cell(c), s))
                    .collect(),
                things,
                gifts: gifts.concat(),
            };
            let mut area = land_of(floor, flight.foot(), turn);
            area.facing = turn.step(flight.way);
            Storey::new(area, ways, Laid::Lived(lived))
        })
        .collect()
}

/// Unpaved stretches of fewer cells are a step between two rooms, not a passage.
const PASSAGE: usize = 4;

/// Where people laid slabs: where they stay and before their dead. What only leads there is dug
/// earth.
fn paved(floor: &Floor) -> BTreeSet<Cell> {
    let rooms = floor.rooms.iter().flat_map(|room| &room.cells);
    let mut paved: BTreeSet<_> = rooms.chain(floor.rows.iter().flatten()).copied().collect();
    let all = block(Cell::new(0, 0), grid::WIDTH, grid::HEIGHT).into_iter();
    let mut earth: BTreeSet<_> = all
        .filter(|c| floor.open.has(*c) && !floor.water.has(*c) && !paved.contains(c))
        .collect();
    while let Some(first) = earth.pop_first() {
        let mut stretch = vec![first];
        let mut done = 0;
        while let Some(&c) = stretch.get(done) {
            let sides = grid::SIDES.map(|side| grid::go(c, side, 1));
            stretch.extend(sides.into_iter().filter(|side| earth.remove(side)));
            done += 1;
        }
        // The way out through the drain was never built.
        if stretch.len() < PASSAGE && !floor.back.is_some_and(|c| stretch.contains(&c)) {
            paved.extend(stretch);
        }
    }
    paved
}

fn land_of(floor: &Floor, start: Cell, turn: Turn) -> Area {
    let (w, h) = turn.size();
    let rock = Tile {
        ground: Ground::Rock,
        feature: None,
    };
    let mut tiles = vec![rock; (w * h) as usize];
    let paved = paved(floor);
    for c in block(Cell::new(0, 0), grid::WIDTH, grid::HEIGHT) {
        let stone = |feature| Tile {
            ground: Ground::Stone,
            feature,
        };
        let at = turn.cell(c);
        tiles[(at.y * w + at.x) as usize] = match () {
            _ if floor.pit.has(c) && !floor.open.has(c) => stone(Some(Feature::Opening)),
            _ if !floor.open.has(c) => continue,
            _ if floor.pillars.has(c) => stone(Some(Feature::Pillar)),
            _ if floor.water.has(c) => Tile {
                ground: Ground::Water,
                feature: None,
            },
            _ if paved.contains(&c) => stone(None),
            _ => Tile {
                ground: Ground::Dirt,
                feature: None,
            },
        };
    }
    let heights = vec![0; ((w + 1) * (h + 1)) as usize];
    let area = Area::new(w, h, tiles, heights, Vec::new(), turn.cell(start));
    area.expect("one arrives on floor")
}

/// The first draw of `brief` that keeps every promise and that `suits` the land above it.
/// None if the counted tries give none.
pub fn build(
    brief: &Brief,
    mut suits: impl FnMut(&Built) -> bool,
    tally: &mut Tally,
) -> Option<Built> {
    for again in 0..PLACES {
        tally.places += 1;
        let made = draw(brief, again, tally).and_then(|built| match suits(&built) {
            true => Ok(built),
            false => Err("the land above does not suit it"),
        });
        match made {
            Ok(built) => return Some(built),
            Err(why) => *tally.given_up.entry(why).or_default() += 1,
        }
        if tally.floors >= FLOORS {
            break;
        }
    }
    None
}

fn draw(brief: &Brief, again: u64, tally: &mut Tally) -> Result<Built, Redo> {
    let mut draft = brief.draft(again);
    let &Brief {
        parts,
        storeys,
        key,
        ..
    } = brief;
    let mut able: Vec<_> = (0..parts.len()).filter(|&i| draft.counted(i)).collect();
    shuffle(&mut stream(key, Use::Dens, [again, 0, 0]), &mut able);
    for &i in &able[..storeys.div_ceil(2)] {
        draft.must[i] = true;
    }
    let mut flights: Vec<Flight> = Vec::new();
    for nth in 0..parts.len() {
        let arriving = flights.get(nth).copied();
        let mut made = None;
        for attempt in 0..TRIES {
            if tally.floors >= FLOORS {
                return Err("tried enough floors");
            }
            tally.floors += 1;
            draft.attempt = attempt;
            match crypt::level(&draft, &mut draft.draw(Use::Ground, nth), nth, arriving) {
                Ok(dug) => {
                    made = Some(dug);
                    break;
                }
                Err(why) => *tally.given_up.entry(why).or_default() += 1,
            }
        }
        let Dug { floor, mouth, down } = made.ok_or("a floor that would not fit")?;
        flights.extend(mouth.into_iter().chain(down));
        draft.above.push(floor);
    }
    let mut floors = std::mem::take(&mut draft.above);
    draft.attempt = 0;
    let chests = dwell::chests(&draft, &mut floors)?;
    let walls = (0..floors.len()).map(|nth| stone::walls(&draft, &floors, &flights, nth));
    let walls: Vec<_> = walls.collect();
    // The room kept for a chest stays free, whether a journey fills it or not.
    for &(nth, stand) in &chests {
        floors[nth].chests.push(stand.at);
    }
    let things =
        (0..floors.len()).map(|nth| things::things(&draft, &floors[nth], &walls[nth], nth));
    let things = things.collect();
    for floor in &mut floors {
        floor.chests.clear();
    }
    let built = Built {
        floors,
        flights,
        chests,
        walls,
        things,
    };
    if let Some(why) = proof::broken(&draft, &built).into_iter().next() {
        return Err(why);
    }
    let shape = proof::shape(&built);
    match () {
        _ if shape.loops < 1 => Err("no loop"),
        _ if shape.bends < 4 => Err("too straight"),
        _ if shape.aside < 33 => Err("too little off the way"),
        _ if shape.shown > 35 => Err("too much in sight"),
        _ => Ok(built),
    }
}
