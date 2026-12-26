//! What can be heard. One rule for whatever strikes whatever: heavier, faster and harder is louder.
//! It spreads over open ground and never through rock, and who hears it learns where it was and no
//! more. Whole numbers throughout, and no draw.

use super::*;
use crate::explore::Feature;
use crate::explore::Ground;
use crate::explore::Tile;
use crate::explore::area::MILLIMETRES_PER_TILE;
use crate::explore::identity::PersistentId;
use crate::explore::time::TICKS_PER_SECOND;
use goccha_definitions::content::Rules;
use goccha_definitions::material::Properties;
use goccha_items::Slot;
use std::cmp::Reverse;
use std::collections::{BTreeMap, BinaryHeap};
use std::sync::Arc;

/// How far each foot comes down from the last.
const STEP_MILLIMETRES: i64 = 480;
const STEP: u64 = (STEP_MILLIMETRES * UNITS_PER_TILE as i64 * WALK_DENOMINATOR
    / MILLIMETRES_PER_TILE as i64) as u64;
const BODY_GRAMS: u32 = 65_000;
/// Of a body and all it carries, the part that a foot brings down with it.
const FOOT_PERMILLE: u32 = 63;
/// Of what is worn, the part that knocks together at a step. Derived from the real armour weights
/// (vest 3.9 kg, scale armour 10.0 kg) so that a walk on stone stays at the main anchors (iron vest
/// 5.57 m vs 5.57 m, iron scale armour 7.75 m vs 7.76 m, every shipped armour/material/ground walk
/// within 3 %).
const SHAKEN_PERMILLE: u32 = 304;
/// How long a step would be as the speed goes to nothing. What is worn shakes as fast as the body in
/// it bends and stretches, which goes by the steps in a second and not by the way they make, and
/// steps get shorter with the speed as well: evenly from [`STEP_MILLIMETRES`] at a walk down to this.
/// Measured on the drawn body (`client/actor/gait.gd`, `crouch.gd`; root mean square of how fast the
/// trunk and the thighs turn against the hips and the shins against the thighs): 753 degrees a second
/// at 2.4 m/s, and 458 where it creeps at 0.48 m/s, with a third of the steps but each of them bent
/// further. That is 608 per mille at a fifth of the speed, which 77 gives. Without the knees, by the
/// trunk and the thighs that armor of the body hangs over, it is 526, which would be 108. The owner
/// chose the stronger effect of 77 on purpose (#120), by how far a creep in iron scale armor is heard
/// on stone: 4.18 m with this, 3.63 m with 108.
const SHORTEST_STEP_MILLIMETRES: u64 = 77;
/// What everybody walks on. No footwear is in the game yet.
const SOLE: &str = "leather";
/// What somebody takes a piece for whose substance they do not know.
const UNKNOWN: &str = "iron";
/// Sets how far any sound carries: a walk on stone in light armor reaches between five and six
/// metres.
const FAINTEST: u128 = 13_840_000_000;

/// How a substance rings when it is struck, from 0 to 10,000: a hard one that soaks up little.
fn ring(own: &Properties) -> u64 {
    u64::from(own.hardness.get() * (100 - own.absorbent.get()))
}

/// How each kind of ground rings under a foot, in the order of [`Terrain::GROUNDS`].
pub fn ground_rings(content: &Rules) -> [(Ground, u64); 8] {
    let own = content.grounds();
    Terrain::GROUNDS.map(|ground| {
        let id = match ground {
            Ground::Grass => &own.grass,
            Ground::Road => &own.road,
            Ground::Dirt => &own.dirt,
            Ground::Water => &own.water,
            Ground::Rock => &own.rock,
            Ground::Stone => &own.stone,
            Ground::Cartway => &own.cartway,
            Ground::Footway => &own.footway,
        };
        let properties = content.properties(id.as_str());
        (ground, ring(properties.expect("a checked set")))
    })
}

/// How every substance rings, as the definitions have it.
#[derive(Debug, PartialEq, Eq)]
pub(in crate::explore) struct Acoustics {
    materials: BTreeMap<String, u64>,
    /// By the discriminants of [`Ground`], as in [`Terrain::GROUNDS`].
    grounds: [u64; 8],
}

impl Acoustics {
    pub(super) fn new(content: &Rules) -> Self {
        Self {
            materials: content
                .materials()
                .iter()
                .map(|m| (m.id.to_string(), ring(&m.properties_percent)))
                .collect(),
            grounds: ground_rings(content).map(|(_, ring)| ring),
        }
    }

    fn of_material(&self, id: &str) -> u64 {
        self.materials.get(id).copied().unwrap_or_default()
    }

    /// How far a step carries [mm] for a body with `load` grams on it, of which it wears these
    /// pieces of these substances, on this ground and at this speed.
    fn step<'a>(
        &self,
        load: u32,
        worn: impl IntoIterator<Item = (u32, &'a str)>,
        ground: Ground,
        mm_per_second: u64,
    ) -> u32 {
        let foot = Strike {
            grams: (BODY_GRAMS + load) * FOOT_PERMILLE / 1000,
            rings: (self.of_material(SOLE), self.grounds[ground as usize]),
            mm_per_second,
        };
        let shaken = worn.into_iter().map(|(grams, material)| {
            let own = self.of_material(material);
            Strike {
                grams: grams * SHAKEN_PERMILLE / 1000,
                rings: (own, own),
                mm_per_second: bends(mm_per_second),
            }
        });
        carries([foot].into_iter().chain(shaken))
    }
}

/// How fast a body bends that goes at this speed, told as the speed of the walk at which it bends as
/// fast: the same at a full walk, nothing for one that stands, and never less for a faster one.
fn bends(mm_per_second: u64) -> u64 {
    const LONGEST: u64 = STEP_MILLIMETRES as u64;
    const WALK: u64 = WALK_MILLIMETRES_PER_SECOND as u64;
    let grown = (LONGEST - SHORTEST_STEP_MILLIMETRES) * mm_per_second;
    mm_per_second * LONGEST * WALK / (SHORTEST_STEP_MILLIMETRES * WALK + grown)
}

/// How far something is heard, and how far each cell within it is [mm], and those next to them, so
/// that it shows where between two it ends.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Reach {
    pub millimetres: u32,
    pub cells: Vec<(Cell, u32)>,
}

/// So much of one substance against another, and how fast.
#[derive(Clone, Copy, Debug)]
struct Strike {
    grams: u32,
    rings: (u64, u64),
    mm_per_second: u64,
}

/// How far an ordinary ear can be [mm] and just hear these at once. What they strike with adds up,
/// and the distance goes with its square root.
fn carries(all: impl IntoIterator<Item = Strike>) -> u32 {
    let of = |s: Strike| {
        let rings = u128::from(s.rings.0) * u128::from(s.rings.1);
        u128::from(s.grams) * rings * u128::from(s.mm_per_second).pow(2)
    };
    let all: u128 = all.into_iter().map(of).sum();
    let far = (all / FAINTEST).isqrt();
    u32::try_from(far).unwrap_or(u32::MAX)
}

/// How somebody walks, as others hear it.
#[derive(Clone, Debug, PartialEq, Eq)]
pub(in crate::explore) struct Tread {
    pub(in crate::explore) laws: Arc<Acoustics>,
    /// How far the body went since a foot last came down, in subunits.
    pub(in crate::explore) since: u64,
}

impl Tread {
    pub(super) fn new(laws: Arc<Acoustics>) -> Self {
        Self { laws, since: 0 }
    }

    pub(in crate::explore) fn valid(&self) -> bool {
        self.since < STEP
    }
}

/// Whether sound goes through such a cell. A tree hides more than it muffles.
fn lets_through(tile: Tile) -> bool {
    !tile.ground.opaque()
        && tile
            .feature
            .is_none_or(|own| !own.opaque() || own == Feature::Tree)
}

/// How far each cell is from `from` for a sound [mm], as far as `reach`. It goes round corners and
/// never between two cells of rock that touch. `tile` tells what is where, or nothing where none
/// can be or nobody knows, which it does not go through either.
fn spread(
    tile: impl Fn(Cell) -> Option<Tile>,
    from: Cell,
    reach: u32,
) -> impl Fn(Cell) -> Option<u32> {
    const STRAIGHT: u32 = MILLIMETRES_PER_TILE as u32;
    const ACROSS: u32 = 1414;
    let side = (reach / STRAIGHT) as i32;
    let width = 2 * side + 1;
    let slot = move |cell: Cell| {
        let (x, y) = (cell.x - from.x + side, cell.y - from.y + side);
        ((0..width).contains(&x) && (0..width).contains(&y)).then(|| (y * width + x) as usize)
    };
    let mut far = vec![u32::MAX; (width * width) as usize];
    let mut queue = BinaryHeap::from([(Reverse(0), from.x, from.y)]);
    far[slot(from).expect("the middle")] = 0;
    while let Some((Reverse(gone), x, y)) = queue.pop() {
        if gone > far[slot(Cell::new(x, y)).expect("queued inside")] {
            continue;
        }
        for (dx, dy) in (-1..=1).flat_map(|dx| (-1..=1).map(move |dy| (dx, dy))) {
            let next = Cell::new(x + dx, y + dy);
            let by = if dx != 0 && dy != 0 { ACROSS } else { STRAIGHT };
            let Some(slot) = slot(next).filter(|_| gone + by <= reach) else {
                continue;
            };
            let open = |x, y| tile(Cell::new(x, y)).is_some_and(lets_through);
            if gone + by < far[slot]
                && open(next.x, next.y)
                && (dx == 0 || dy == 0 || open(next.x, y) && open(x, next.y))
            {
                far[slot] = gone + by;
                queue.push((Reverse(gone + by), next.x, next.y));
            }
        }
    }
    move |cell| slot(cell).map(|i| far[i]).filter(|&gone| gone <= reach)
}

impl World {
    /// The way `id` just went. Only what it got over counts, as for its hunger.
    pub(super) fn tread(&mut self, id: PersistentId) {
        let Some(mut tread) = self.individuals.tread(id) else {
            return;
        };
        let (at, gone) = self
            .individuals
            .read_character(id, |p, m, _| (p, vitals::walked(m.velocity)));
        if gone == 0 {
            return;
        }
        tread.since += gone;
        let falls = tread.since >= STEP;
        tread.since %= STEP;
        let laws = tread.laws.clone();
        self.individuals.set_tread(id, tread);
        if !falls {
            return;
        }
        let (load, _) = self.individuals.burden(id);
        let worn = self.individuals.worn(id, Slot::Body);
        let worn = worn
            .as_ref()
            .and_then(|(item, _)| Some((item.weight_g(), item.source()?.material.as_str())));
        let ground = self.underfoot(id);
        let reach = laws.step(load, worn, ground, millimetres_per_second(gone));
        let plane = self.individuals.plane(id);
        self.ring_out(Some(id), plane, at.cell(), reach);
    }

    fn underfoot(&self, id: PersistentId) -> Ground {
        let area = self.individuals.plane(id).area(&self.area);
        let at = self.individuals.read_character(id, |p, _, _| p.cell());
        let tile = area.expect("live plane").tile(at);
        tile.expect("stands inside").ground
    }

    /// How far the traveller's own steps carry just now, per mille of a walk on the same ground with
    /// nothing on, and 0 while it stands. Only by what the traveller knows of what it wears, and
    /// never by who hears it.
    pub fn own_step_permille(&self) -> u32 {
        let me = self.control.0;
        let gone = self
            .individuals
            .read_character(me, |_, m, _| vitals::walked(m.velocity));
        let Some(tread) = self.individuals.tread(me).filter(|_| gone > 0) else {
            return 0;
        };
        let ground = self.underfoot(me);
        let plain = tread
            .laws
            .step(0, None, ground, WALK_MILLIMETRES_PER_SECOND as u64);
        let own = u64::from(self.own_step(&tread, millimetres_per_second(gone)));
        u32::try_from(own * 1000 / u64::from(plain.max(1))).unwrap_or(u32::MAX)
    }

    /// What the traveller takes a step of theirs at this speed to carry [mm].
    fn own_step(&self, tread: &Tread, mm_per_second: u64) -> u32 {
        let me = self.control.0;
        let (load, _) = self.individuals.burden(me);
        let worn = self.individuals.worn(me, Slot::Body);
        let worn = worn.as_ref().and_then(|(item, known)| {
            let own = item.source()?.material.as_str();
            Some((item.weight_g(), if *known { own } else { UNKNOWN }))
        });
        tread
            .laws
            .step(load, worn, self.underfoot(me), mm_per_second)
    }

    /// Where an ordinary ear would hear the traveller creep along: `None` unless they crouch. It is
    /// the same whether they go or stand. Only over land they have seen, by what they know of what
    /// they wear, and never by who is there to hear it.
    pub fn own_reach(&self) -> Option<Reach> {
        let me = self.control.0;
        let tread = self.individuals.tread(me)?;
        let speed = self
            .individuals
            .speed_drawing(me, self.tuning.walk_mm_per_second);
        self.individuals.read_character(me, |at, motion, memory| {
            let speed = motion.crouched.then(|| motion.slowed(speed))?;
            let reach = self.own_step(&tread, speed.unsigned_abs());
            let beyond = reach + 1414;
            let away = spread(|cell| Some(memory.land_at(cell)?.tile), at.cell(), beyond);
            let side = (beyond / MILLIMETRES_PER_TILE as u32) as i32;
            let round = (-side..=side).flat_map(|dy| (-side..=side).map(move |dx| (dx, dy)));
            let here = at.cell();
            let cells = round.filter_map(|(dx, dy)| {
                let cell = Cell::new(here.x + dx, here.y + dy);
                Some((cell, away(cell)?))
            });
            Some(Reach {
                millimetres: reach,
                cells: cells.collect(),
            })
        })
    }

    /// Everybody with an ear for it who does not see whom it comes from anyway. `reach` is how far
    /// an ordinary ear hears it.
    pub(super) fn ring_out(
        &mut self,
        from: Option<PersistentId>,
        plane: Plane,
        at: Cell,
        reach: u32,
    ) {
        let near = |id: &PersistentId, cell: Cell, own: u32| {
            let away = cell.x.abs_diff(at.x).max(cell.y.abs_diff(at.y));
            u64::from(away) * (MILLIMETRES_PER_TILE as u64) < u64::from(own)
                && from.is_none_or(|from| !self.makes_out(*id, from))
        };
        let ears = self.individuals.listeners(plane).into_iter();
        let ears: Vec<_> = ears
            .filter(|&(id, _)| Some(id) != from)
            .map(|(id, permille)| {
                let own = u64::from(reach) * u64::from(permille) / 1000;
                let cell = self.individuals.read_character(id, |p, _, _| p.cell());
                (id, cell, u32::try_from(own).unwrap_or(u32::MAX))
            })
            .filter(|(id, cell, own)| near(id, *cell, *own))
            .collect();
        // Nobody near enough: most steps end here.
        let Some(most) = ears.iter().map(|&(_, _, own)| own).max() else {
            return;
        };
        let area = plane.area(&self.area).expect("live plane");
        let away = spread(|cell| area.tile(cell), at, most);
        let heard: Vec<_> = ears
            .into_iter()
            .filter_map(|(id, cell, own)| Some((id, own.checked_sub(away(cell)?)?)))
            .filter(|&(_, margin)| margin > 0)
            .collect();
        for (id, margin) in heard {
            let (_, mut own) = self.individuals.dwells(id).expect("listens");
            let keeps = self
                .individuals
                .drive(id)
                .expect("listens")
                .keeps(at.center());
            own.hear(at.center(), margin, keeps, self.tick);
            self.individuals.set_attention(id, own);
        }
    }
}

/// From what a tick took a body over, in subunits.
fn millimetres_per_second(gone: u64) -> u64 {
    gone * TICKS_PER_SECOND * MILLIMETRES_PER_TILE as u64
        / (UNITS_PER_TILE as u64 * WALK_DENOMINATOR as u64)
}

#[cfg(test)]
mod tests;
