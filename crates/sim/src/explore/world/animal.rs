//! Wild animals on the land: direct-land sight without per-animal `Knowledge`,
//! deterministic grazing/looking cycles, danger-based flight with hysteresis,
//! single-vector velocity steering (grip), breath exhaustion/recovery, and jinking.
//!
//! All decisions come from species properties in `content/animals/animals.json`
//! and shared constants — never from any species id.
use super::combat::data::{Bestiary, Encounter};
use super::combat::{CombatantKind, Fighter};
use super::*;
use crate::explore::dungeon::{OwnDice, mix};
use crate::explore::ecs::{CarriedBy, Components};
use crate::explore::items::inventory::{Placement, cells_alone};
use crate::explore::noticing;
use crate::explore::spatial::{Plane, clear_segment, within};
use crate::explore::step::Sightings;
use crate::explore::time::TICKS_PER_SECOND;
use crate::explore::{EntityKind, Feature, Ground, residents};
use goccha_definitions::animal::{Animal as AnimalDef, Diet};
use goccha_items::{Bag, Dice, Item};
use serde::{Deserialize, Serialize};
use std::sync::Arc;

#[cfg(test)]
mod measure;
#[cfg(test)]
mod tests;

/// Decision cadence: 4 times per second (every 16 ticks at 64 tps).
pub(in crate::explore) const THINK_PERIOD: u64 = TICKS_PER_SECOND / 4;

/// Grazing head-down duration: 3..=8 s.
const GRAZE_MIN_TICKS: u64 = 3 * TICKS_PER_SECOND;
const GRAZE_MAX_TICKS: u64 = 8 * TICKS_PER_SECOND;

/// Head-up looking duration: 1..=3 s.
const LOOK_MIN_TICKS: u64 = TICKS_PER_SECOND;
const LOOK_MAX_TICKS: u64 = 3 * TICKS_PER_SECOND;

/// Breath units per tick of full-speed running. Resting recovers 1/6 as fast
/// (matches design chase distances across rabbit, chicken, duck, sheep, deer).
pub(in crate::explore) const BREATH_SCALE: u32 = 6;

/// Speed [mm/s] when fleeing after breath runs out (1.6 m/s).
const TIRED_MM_PER_SECOND: i64 = 1600;

/// Crouched height share, in thousandths (0.54x upright height).
const CROUCH_HEIGHT_PERMILLE: i64 = 540;

/// Close-range evasive turn (jink) parameters: within 1.8 m, deflect by ±0.7 rad for 0.6 s.
const JINK_NEAR_UNITS: i32 = 1843;
const JINK_DURATION_TICKS: u64 = 38;
const JINK_COS: i64 = 7648;
const JINK_SIN: i64 = 6442;

/// Obstacle avoidance probe distances [Pos units].
const AVOID_FAR_UNITS: i32 = 1536;
const AVOID_NEAR_UNITS: i32 = 512;

/// Fixed candidate deflection angles (cos, sin) scaled by 10_000: 30°, 60°, 90°, 120°, 150°.
const DEFLECTIONS: [(i64, i64); 5] = [
    (8660, 5000),
    (5000, 8660),
    (0, 10_000),
    (-5000, 8660),
    (-8660, 5000),
];

/// Temporary step-2a count near the start until step 3 places by biome (matches design P9's ~2.5 awake in 48 m).
const INITIAL_NEAR_START: usize = 3;
const START_MIN_UNITS: i32 = 11 * UNITS_PER_TILE;
const START_PREFER_MAX_UNITS: i32 = 22 * UNITS_PER_TILE;
const START_MAX_UNITS: i32 = 36 * UNITS_PER_TILE;
const BETWEEN_ANIMALS_UNITS: i32 = 5 * UNITS_PER_TILE;

// Independent salts for deterministic draws from (seed, id, tick).
const SALT_GRAZE: u64 = 0x616e_696d_6772_617a;
const SALT_LOOK: u64 = 0x616e_696d_6c6f_6f6b;
const SALT_INIT: u64 = 0x616e_696d_696e_6974;
const SALT_JINK: u64 = 0x616e_696d_6a69_6e6b;
const SALT_STEER: u64 = 0x616e_696d_7374_6565;
const SALT_PLACE: u64 = 0x616e_696d_706c_6163;
const SALT_REMAINS: u64 = 0x616e_696d_7265_6d61;

/// Public posture sent to the client for idle wildlife animation.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub enum AnimalAct {
    #[default]
    None,
    Feeding,
    Looking,
}

impl AnimalAct {
    pub const fn code(self) -> &'static str {
        match self {
            Self::None => "",
            Self::Feeding => "feeding",
            Self::Looking => "looking",
        }
    }
}

/// Shared immutable rules of one animal species from `content/animals/animals.json`.
#[derive(Debug, PartialEq, Eq)]
pub(in crate::explore) struct AnimalLaw {
    pub(in crate::explore) id: Arc<str>,
    pub(in crate::explore) diet: Diet,
    pub(in crate::explore) nerve: u32,
    pub(in crate::explore) sight: i32,
    pub(in crate::explore) run_mm_per_second: i64,
    pub(in crate::explore) max_breath: u32,
    pub(in crate::explore) grip_mm_per_second_squared: u64,
}

impl From<&AnimalDef> for AnimalLaw {
    fn from(def: &AnimalDef) -> Self {
        let breath_ticks = def
            .breath_seconds
            .get()
            .saturating_mul(TICKS_PER_SECOND as u32);
        Self {
            id: def.id.as_str().into(),
            diet: def.diet,
            nerve: def.nerve_points.get(),
            sight: def.sight_units.get() as i32,
            run_mm_per_second: i64::from(def.run_mm_per_second.get()),
            max_breath: breath_ticks.saturating_mul(BREATH_SCALE),
            grip_mm_per_second_squared: u64::from(def.grip_mm_per_second_squared.get()),
        }
    }
}

impl AnimalLaw {
    pub(in crate::explore) fn id(&self) -> &str {
        &self.id
    }

    /// Maximum velocity change per tick in subunits (1/WALK_DENOMINATOR units per tick).
    fn grip_subunits(&self) -> u128 {
        u128::from(self.grip_mm_per_second_squared)
            * u128::from(UNITS_PER_TILE as u64)
            * u128::from(MOVE_FULL as u64)
            / u128::from(TICKS_PER_SECOND)
    }

    fn speed_subunits(mm_per_second: i64) -> u128 {
        u128::from(mm_per_second.unsigned_abs())
            * u128::from(UNITS_PER_TILE as u64)
            * u128::from(MOVE_FULL as u64)
    }
}

/// Last perceived threat summary (up to 15 ticks old, saved across reload).
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub(in crate::explore) struct Threat {
    pub(in crate::explore) position: Pos,
    pub(in crate::explore) start_dist: i32,
}

/// Per-entity wildlife state component.
#[derive(Clone, Debug, PartialEq, Eq)]
pub(in crate::explore) struct Animal {
    pub(in crate::explore) law: Arc<AnimalLaw>,
    pub(in crate::explore) number: u32,
    pub(in crate::explore) home: Pos,
    pub(in crate::explore) act: AnimalAct,
    pub(in crate::explore) act_end_tick: u64,
    pub(in crate::explore) breath: u32,
    pub(in crate::explore) fleeing: bool,
    pub(in crate::explore) jink_dir: i8,
    pub(in crate::explore) jink_end_tick: u64,
    pub(in crate::explore) last_seen_tick: u64,
    pub(in crate::explore) last_threat: Option<Threat>,
    pub(in crate::explore) next_think_tick: u64,
}

impl Animal {
    pub(in crate::explore) fn spawn(
        law: Arc<AnimalLaw>,
        number: u32,
        home: Pos,
        seed: u64,
        tick: u64,
    ) -> Self {
        let (act, act_end_tick) = if law.diet.grazes() {
            // Stagger initial posture and remaining duration deterministically across individuals.
            if draw_range(seed, SALT_INIT, number, tick, 0, 3) == 0 {
                let dur = draw_range(
                    seed,
                    SALT_LOOK,
                    number,
                    tick,
                    LOOK_MIN_TICKS,
                    LOOK_MAX_TICKS,
                );
                (AnimalAct::Looking, tick + dur)
            } else {
                let dur = draw_range(
                    seed,
                    SALT_GRAZE,
                    number,
                    tick,
                    GRAZE_MIN_TICKS,
                    GRAZE_MAX_TICKS,
                );
                (AnimalAct::Feeding, tick + dur)
            }
        } else {
            (AnimalAct::Looking, tick)
        };
        let phase = u64::from(number) % THINK_PERIOD;
        let offset = (phase + THINK_PERIOD - (tick % THINK_PERIOD)) % THINK_PERIOD;
        let next_think_tick = tick + if offset == 0 { THINK_PERIOD } else { offset };
        Self {
            breath: law.max_breath,
            law,
            number,
            home,
            act,
            act_end_tick,
            fleeing: false,
            jink_dir: 0,
            jink_end_tick: 0,
            last_seen_tick: tick,
            last_threat: None,
            next_think_tick,
        }
    }

    /// Clear active state when the animal falls.
    pub(in crate::explore) fn fall(&mut self) {
        self.act = AnimalAct::None;
        self.act_end_tick = 0;
        self.fleeing = false;
        self.jink_dir = 0;
        self.jink_end_tick = 0;
        self.last_threat = None;
    }

    pub(in crate::explore) fn valid(&self, area: &Area, tick: u64, alive: bool) -> bool {
        if !area.contains(self.home.cell())
            || self.breath > self.law.max_breath
            || !(-1..=1).contains(&self.jink_dir)
            || self.last_seen_tick > tick
        {
            return false;
        }
        if let Some(threat) = self.last_threat
            && (!area.contains(threat.position.cell()) || threat.start_dist < 0)
        {
            return false;
        }
        if !alive {
            return !self.fleeing
                && self.act == AnimalAct::None
                && self.last_threat.is_none()
                && self.jink_dir == 0;
        }
        if self.fleeing && self.last_threat.is_none() {
            return false;
        }
        if !self.fleeing && (self.jink_dir != 0 || self.jink_end_tick > tick) {
            return false;
        }
        self.next_think_tick <= tick.saturating_add(THINK_PERIOD)
    }
}

/// Pure stateless draw in `low..=high` from world seed, salt, animal number and tick.
fn draw_range(seed: u64, salt: u64, number: u32, tick: u64, low: u64, high: u64) -> u64 {
    debug_assert!(low <= high);
    let h = mix(mix(seed ^ salt) ^ mix(u64::from(number)) ^ mix(tick));
    low + (h % (high - low + 1))
}

fn draw_sign(seed: u64, salt: u64, number: u32, tick: u64) -> i8 {
    if draw_range(seed, salt, number, tick, 0, 1) == 0 {
        -1
    } else {
        1
    }
}

fn rotate_10k((x, y): (i64, i64), cos: i64, sin: i64) -> (i64, i64) {
    ((x * cos - y * sin) / 10_000, (x * sin + y * cos) / 10_000)
}

fn scale_vec((x, y): (i64, i64), target: u128) -> motion::Exact {
    let norm = motion::length_up(x, y);
    if norm == 0 {
        return (0, 0);
    }
    let part = |v: i64| -> i64 {
        let mag = i64::try_from(u128::from(v.unsigned_abs()) * target / norm).unwrap_or(i64::MAX);
        if v < 0 { -mag } else { mag }
    };
    (part(x), part(y))
}

fn dist_sq(a: Pos, b: Pos) -> i64 {
    let (dx, dy) = (i64::from(a.x - b.x), i64::from(a.y - b.y));
    dx * dx + dy * dy
}

/// Where an animal sets foot. Never on steps that lead to another floor: it stays on its own, and
/// between their walls it would only run into a corner.
fn footing(area: &Area, chests: &super::super::chest::Standing, cell: Cell) -> bool {
    area.walkable(cell) && !area.leads_across(cell) && !chests.stops(cell)
}

fn effective_height(fighter: &Fighter, crouched: bool) -> i64 {
    let h = i64::from(fighter.height());
    if crouched {
        (h * CROUCH_HEIGHT_PERMILLE / 1000).max(1)
    } else {
        h
    }
}

/// Visible threat snapshot collected by an animal's direct eyes.
#[derive(Clone, Copy)]
struct SeenThreat {
    id: PersistentId,
    pos: Pos,
    dist_sq: i64,
    see_reach: i32,
    danger: u64,
}

impl World {
    /// Public posture for `CombatantView`: only shown while living, calm and at rest.
    pub(super) fn animal_act(&self, id: PersistentId) -> AnimalAct {
        let Some(animal) = self.individuals.animal(id) else {
            return AnimalAct::None;
        };
        let alive = self.individuals.fighter(id).is_some_and(|f| f.alive());
        let still = self
            .individuals
            .read_body(id, |_, m| m.velocity == Velocity::default());
        if !alive || animal.fleeing || !still {
            AnimalAct::None
        } else {
            animal.act
        }
    }

    /// Place a small fixed number of grazing animals near the start on generated lands
    /// (off roads, buildings, doors, water, entrances and outside the hero's first metres).
    /// Temporary until step 3 places animals across the land.
    pub(in crate::explore::world) fn place_animals(&mut self, encounter: &Encounter) {
        if self.area.places().is_empty() {
            return;
        }
        let animals = encounter.content().animals();
        let Some(def) = animals.iter().find(|a| a.diet.grazes()).or(animals.first()) else {
            return;
        };
        let Some((law, animal_law)) = encounter.beasts().animal(def.id.as_str()) else {
            return;
        };
        let walk_radius = def.body.walk_radius_units.get() as i32;
        let area = &self.area;
        let start_cell = area.start();
        let start = start_cell.center();
        let people_keep_out: Vec<Pos> = residents::doors(area)
            .map(|(_, c, _)| c.center())
            .chain(
                self.individuals
                    .fighters()
                    .into_iter()
                    .filter(|&fid| {
                        self.individuals.plane(fid) == Plane::default()
                            && self.individuals.fighter(fid).is_some_and(|f| f.is_person())
                    })
                    .map(|fid| self.position(fid)),
            )
            .collect();
        let other_keep_out: Vec<Pos> = area
            .places()
            .iter()
            .filter(|p| p.kind == EntityKind::DungeonEntrance)
            .map(|p| p.position)
            .chain(
                self.individuals
                    .fighters()
                    .into_iter()
                    .filter(|&fid| {
                        self.individuals.plane(fid) == Plane::default()
                            && self
                                .individuals
                                .fighter(fid)
                                .is_some_and(|f| !f.is_person())
                    })
                    .map(|fid| self.position(fid)),
            )
            .collect();

        let clean_cell = |cell: Cell| -> bool {
            let Some(tile) = area.tile(cell) else {
                return false;
            };
            if tile.ground != Ground::Grass || tile.feature.is_some() || !area.walkable(cell) {
                return false;
            }
            let pos = cell.center();
            if !motion::sweep_clear(|c| area.walkable(c), walk_radius, pos, pos)
                || people_keep_out
                    .iter()
                    .any(|&p| within(p, pos, START_MIN_UNITS))
                || other_keep_out
                    .iter()
                    .any(|&p| within(p, pos, 4 * UNITS_PER_TILE))
            {
                return false;
            }
            for dy in -2..=2 {
                for dx in -2..=2 {
                    let nb = area.tile(Cell::new(cell.x + dx, cell.y + dy));
                    if dx.abs().max(dy.abs()) <= 1 {
                        let Some(nt) = nb else { return false };
                        if nt.ground.is_road()
                            || nt.ground == Ground::Footway
                            || nt.ground == Ground::Water
                            || nt.feature.is_some_and(Feature::blocks_walking)
                        {
                            return false;
                        }
                    } else if nb
                        .and_then(|t| t.feature)
                        .is_some_and(|f| f.blocks_walking() && f.opaque())
                    {
                        return false;
                    }
                }
            }
            true
        };

        let (min_r, max_r) = (
            START_MIN_UNITS / UNITS_PER_TILE,
            START_MAX_UNITS / UNITS_PER_TILE + 1,
        );
        let (min2, pref2, max2) = (
            i64::from(START_MIN_UNITS).pow(2),
            i64::from(START_PREFER_MAX_UNITS).pow(2),
            i64::from(START_MAX_UNITS).pow(2),
        );
        let mut candidates = Vec::new();
        for dy in -max_r..=max_r {
            for dx in -max_r..=max_r {
                if dx.abs().max(dy.abs()) < min_r / 2 {
                    continue;
                }
                let cell = Cell::new(start_cell.x + dx, start_cell.y + dy);
                if !area.contains(cell) {
                    continue;
                }
                let pos = cell.center();
                let d2 = dist_sq(start, pos);
                if d2 < min2 || d2 > max2 || !clean_cell(cell) {
                    continue;
                }
                let key = mix(mix(self.seed ^ SALT_PLACE)
                    ^ ((cell.x as u32 as u64) << 32)
                    ^ (cell.y as u32 as u64));
                candidates.push((u8::from(d2 > pref2), key, pos));
            }
        }
        let mut chosen: Vec<Pos> = Vec::new();
        if let Some(&(_, _, first)) = candidates
            .iter()
            .min_by_key(|&&(ring, key, pos)| (ring, key, pos.y, pos.x))
        {
            chosen.push(first);
        }
        candidates.sort_unstable_by_key(|&(_, key, pos)| (key, pos.y, pos.x));

        for (_, _, pos) in candidates {
            if chosen.len() >= INITIAL_NEAR_START {
                break;
            }
            if !chosen
                .iter()
                .any(|&o| within(o, pos, BETWEEN_ANIMALS_UNITS))
            {
                chosen.push(pos);
            }
        }
        for (nth, at) in chosen.into_iter().enumerate() {
            self.spawn_animal(
                Plane::default(),
                at,
                nth,
                law.clone(),
                animal_law.clone(),
                encounter.beasts(),
            );
        }
    }

    /// Spawn one animal entity on `plane` at `at` with its remains (if any) and no `Knowledge`.
    pub(in crate::explore::world) fn spawn_animal(
        &mut self,
        plane: Plane,
        at: Pos,
        nth: usize,
        law: Arc<super::combat::Law>,
        animal_law: Arc<AnimalLaw>,
        beasts: &Bestiary,
    ) -> PersistentId {
        let remains = self.animal_remains(plane, nth, &animal_law.id, beasts);
        let bag = Bag {
            used_slots: remains.first().map_or(0, cells_alone),
            weight_g: remains.iter().map(Item::weight_g).sum(),
            ..Bag::default()
        };
        let facing_angle = mix(mix(self.seed ^ SALT_INIT) ^ (nth as u64)) % 8;
        let dirs = [
            (1000, 0),
            (707, 707),
            (0, 1000),
            (-707, 707),
            (-1000, 0),
            (-707, -707),
            (0, -1000),
            (707, -707),
        ];
        let (fx, fy) = dirs[facing_angle as usize];
        let facing = MoveIntent::new(fx, fy);

        let id = self.individuals.spawn_one(Components {
            position: Some(at),
            plane: Some(plane),
            motion: Some(Motion::new(facing)),
            sightings: Some(Sightings::default()),
            bag: Some(bag),
            ..Default::default()
        });
        for piece in remains {
            let place = Placement::alone(&piece);
            let held = self.individuals.spawn_one(Components {
                item: Some(piece),
                carried_by: Some(CarriedBy(id, place)),
                ..Default::default()
            });
            self.individuals.remember_carried(id, held);
        }
        let animal = Animal::spawn(animal_law, nth as u32, at, self.seed, self.tick);
        self.individuals.make_animal(id, animal);
        self.individuals.make_fighter(id, Fighter::new(law, plane));
        id
    }

    fn animal_remains(
        &self,
        plane: Plane,
        nth: usize,
        species: &str,
        beasts: &Bestiary,
    ) -> Vec<Item> {
        let Some(def) = beasts.animal_def(species) else {
            return Vec::new();
        };
        let Some(remains) = &def.remains else {
            return Vec::new();
        };
        let (least, most) = (remains.least_count.get(), remains.most_count.get());
        let mut dice = OwnDice::new(SALT_REMAINS, self.seed, plane, nth);
        let count = least + dice.below(most - least + 1);
        let piece = beasts.catalog().supply(remains.item.as_str());
        vec![piece.expect("a defined one").with_label(true); count as usize]
    }

    /// One simulation tick for all living animals, in persistent ID order.
    pub(super) fn advance_animals(&mut self) {
        let ids = self.individuals.active_animals(self.tick);
        if ids.is_empty() {
            return;
        }
        for id in ids {
            let Some(fighter) = self.individuals.fighter(id) else {
                continue;
            };
            if !fighter.alive() {
                continue;
            }
            let Some(mut animal) = self.individuals.animal(id) else {
                continue;
            };
            let plane = self.individuals.plane(id);
            let Some(area) = plane.area(&self.area) else {
                continue;
            };
            let (pos, cur_vel, cur_pace) = self
                .individuals
                .read_body(id, |p, m| (p, m.velocity, m.pace));

            // A blow interrupts head-down grazing immediately.
            let hurt = fighter.pose(MoveIntent::STOP).phase == super::combat::Phase::Hurt;
            if hurt && !animal.fleeing && animal.act == AnimalAct::Feeding {
                animal.act = AnimalAct::Looking;
                animal.next_think_tick = self.tick;
            }

            // 1. Decisions 4x/sec (plus immediate reaction if hurt).
            let thought = self.tick >= animal.next_think_tick;
            if thought {
                let steps = (self.tick - animal.next_think_tick) / THINK_PERIOD + 1;
                animal.next_think_tick += steps * THINK_PERIOD;
                self.think_animal(id, plane, area, pos, &fighter, &mut animal);
            }

            // Fast path: calm animal already at rest needs no collision or spatial scan.
            if !animal.fleeing && cur_vel == Velocity::default() && cur_pace == Velocity::default()
            {
                let recovered = animal.breath < animal.law.max_breath;
                if recovered {
                    animal.breath = animal.breath.saturating_add(1).min(animal.law.max_breath);
                }
                if thought || recovered || hurt {
                    self.individuals.set_animal(id, animal);
                }
                continue;
            }

            // 2. Breath update and target velocity every tick.
            let chests = self.individuals.standing(id);
            let wanted = if animal.fleeing {
                let pace = if animal.breath > 0 {
                    animal.breath = animal.breath.saturating_sub(BREATH_SCALE);
                    animal.law.run_mm_per_second
                } else {
                    TIRED_MM_PER_SECOND
                };
                self.flee_velocity(id, area, pos, &fighter, &mut animal, pace, &chests)
            } else {
                animal.breath = animal.breath.saturating_add(1).min(animal.law.max_breath);
                (0, 0)
            };

            // 3. Single-vector velocity clamping (grip) & collision movement.
            let grip = animal.law.grip_subunits();
            let walk_radius = fighter.walk_radius();
            let held = if fighter.solid() {
                self.solid_bodies_near(id, plane, pos)
            } else {
                Vec::new()
            };

            self.individuals.move_body(id, |at, motion| {
                let cur = (motion.velocity.x, motion.velocity.y);
                let by = motion::towards(cur, (wanted.0 - cur.0, wanted.1 - cur.1), grip).0;
                motion.pace = Velocity { x: by.0, y: by.1 };
                let from = motion.exact(*at);
                let collision = Collision {
                    radius: walk_radius,
                    walkable: |c| footing(area, &chests, c),
                };
                let to = collision.past(&held, from, collision.walk(from, by));
                *at = motion.place(to);
                motion.velocity = Velocity {
                    x: to.0 - from.0,
                    y: to.1 - from.1,
                };
                let dir = if motion.velocity != Velocity::default() {
                    (motion.velocity.x, motion.velocity.y)
                } else {
                    by
                };
                if dir != (0, 0) {
                    let way = MoveIntent::new(dir.0, dir.1);
                    if way != MoveIntent::STOP {
                        motion.face(way);
                    }
                }
            });

            self.individuals.set_animal(id, animal);
        }
    }

    /// Direct-land eyes and grazing/looking/flee state transitions (4x/sec).
    fn think_animal(
        &self,
        id: PersistentId,
        plane: Plane,
        area: &Area,
        pos: Pos,
        fighter: &Fighter,
        animal: &mut Animal,
    ) {
        if !animal.fleeing {
            if animal.law.diet.grazes() {
                if self.tick >= animal.act_end_tick {
                    let (next, salt, lo, hi) = match animal.act {
                        AnimalAct::Feeding => (
                            AnimalAct::Looking,
                            SALT_LOOK,
                            LOOK_MIN_TICKS,
                            LOOK_MAX_TICKS,
                        ),
                        AnimalAct::Looking | AnimalAct::None => (
                            AnimalAct::Feeding,
                            SALT_GRAZE,
                            GRAZE_MIN_TICKS,
                            GRAZE_MAX_TICKS,
                        ),
                    };
                    animal.act = next;
                    animal.act_end_tick =
                        self.tick + draw_range(self.seed, salt, animal.number, self.tick, lo, hi);
                }
                if animal.act == AnimalAct::Feeding {
                    return;
                }
            } else {
                animal.act = AnimalAct::Looking;
            }
        }

        let mut total_danger = 0u64;
        let mut stack_buf: [Option<SeenThreat>; 8] = [None; 8];
        let mut stack_len = 0usize;
        let mut overflow = Vec::new();
        self.visit_threats(id, plane, area, pos, fighter, animal, |threat| {
            total_danger = total_danger.saturating_add(threat.danger);
            if stack_len < stack_buf.len() {
                stack_buf[stack_len] = Some(threat);
                stack_len += 1;
            } else {
                overflow.push(threat);
            }
        });
        animal.last_seen_tick = self.tick;

        if total_danger <= u64::from(animal.law.nerve) || stack_len == 0 {
            if animal.fleeing {
                self.stop_fleeing(animal);
            }
            return;
        }

        let excess = total_danger - u64::from(animal.law.nerve);
        let mut active: Option<(SeenThreat, i32)> = None;
        for threat in stack_buf[..stack_len]
            .iter()
            .flatten()
            .copied()
            .chain(overflow)
        {
            let start_dist = (i128::from(threat.see_reach) * i128::from(excess)
                / i128::from(total_danger)) as i32;
            let limit = if animal.fleeing {
                start_dist.saturating_mul(3) / 2
            } else {
                start_dist
            };
            if threat.dist_sq <= i64::from(limit).pow(2)
                && active
                    .is_none_or(|(prev, _)| (threat.dist_sq, threat.id) < (prev.dist_sq, prev.id))
            {
                active = Some((threat, start_dist));
            }
        }

        if let Some((nearest, start_dist)) = active {
            animal.fleeing = true;
            animal.act = AnimalAct::None;
            animal.last_threat = Some(Threat {
                position: nearest.pos,
                start_dist,
            });
        } else if animal.fleeing {
            self.stop_fleeing(animal);
        }
    }

    fn stop_fleeing(&self, animal: &mut Animal) {
        let start_dist = animal
            .last_threat
            .map_or(animal.law.sight, |t| t.start_dist)
            .max(0);
        animal.fleeing = false;
        animal.jink_dir = 0;
        animal.jink_end_tick = 0;
        animal.last_threat = None;

        // Keep head up long enough that a persistent walker closing the 1.5x hysteresis
        // gap (plus one think period of flight overshoot and braking slide) is seen again
        // before the animal drops its head to feed. A hunter who waits or crouches after
        // the flight still gets their opening once this vigilance passes.
        let hysteresis_mm = (u64::from(start_dist as u32) * 1000) / (2 * UNITS_PER_TILE as u64);
        let run = animal.law.run_mm_per_second.max(0) as u64;
        let grip = animal.law.grip_mm_per_second_squared.max(1);
        let slide_mm = run.saturating_mul(run) / (2 * grip);
        let overshoot_mm = run * THINK_PERIOD / TICKS_PER_SECOND;
        let gap_mm = hysteresis_mm
            .saturating_add(slide_mm)
            .saturating_add(overshoot_mm);
        let walk = self.tuning.walk_mm_per_second.max(1) as u64;
        let reapproach = (gap_mm.saturating_mul(TICKS_PER_SECOND)).div_ceil(walk) + THINK_PERIOD;
        let look = draw_range(
            self.seed,
            SALT_LOOK,
            animal.number,
            self.tick,
            LOOK_MIN_TICKS,
            LOOK_MAX_TICKS,
        );
        animal.act = AnimalAct::Looking;
        animal.act_end_tick = self.tick + reapproach + look;
    }

    /// Scan nearby bodies on `plane` over `area` directly (no `Knowledge`, no heap allocation).
    #[allow(clippy::too_many_arguments)]
    fn visit_threats(
        &self,
        id: PersistentId,
        plane: Plane,
        area: &Area,
        pos: Pos,
        me: &Fighter,
        animal: &Animal,
        mut on_threat: impl FnMut(SeenThreat),
    ) {
        // Upper bound covering tall bodies and 1.5x hysteresis while fleeing.
        let scan_radius = if animal.fleeing {
            animal.law.sight.saturating_mul(3)
        } else {
            animal.law.sight.saturating_mul(2)
        };
        let hp = u64::from(me.hp().max(1));
        let my_kind = me.kind();
        self.individuals.fighters_near(
            plane,
            pos,
            scan_radius,
            id,
            |other_id, other_pos, crouched, other| {
                if !self.threatens(other, other_id, my_kind) {
                    return;
                }
                let tall = effective_height(other, crouched);
                let see_reach = (i64::from(animal.law.sight) * tall / i64::from(noticing::PERSON))
                    .clamp(0, i64::from(i32::MAX)) as i32;
                let max_reach = if animal.fleeing {
                    see_reach.saturating_mul(3) / 2
                } else {
                    see_reach
                };
                let d2 = dist_sq(pos, other_pos);
                if d2 > i64::from(max_reach).pow(2) {
                    return;
                }
                if !clear_segment(pos, other_pos, |c| !area.contains(c) || area.opaque(c)) {
                    return;
                }
                // Bare-body blow through this animal's layers (ignores weapon and armor).
                let pain = u64::from(other.bare_striker().on(me.layers()).pain());
                let danger = pain.saturating_mul(1000) / hp;
                on_threat(SeenThreat {
                    id: other_id,
                    pos: other_pos,
                    dist_sq: d2,
                    see_reach,
                    danger,
                });
            },
        );
    }

    /// Whether `other` counts as a potential predator of an animal of `my_kind`:
    /// any person, dungeon creature, or meat-eating animal of a different species.
    fn threatens(&self, other: &Fighter, other_id: PersistentId, my_kind: &CombatantKind) -> bool {
        if other.kind() == my_kind {
            return false;
        }
        match other.kind() {
            CombatantKind::Player | CombatantKind::Person(_) | CombatantKind::Creature(_) => true,
            CombatantKind::Animal(_) => self
                .individuals
                .animal(other_id)
                .is_some_and(|a| a.law.diet.eats_meat()),
        }
    }

    /// Desired velocity vector [subunits/tick] while fleeing, including jink and obstacle avoidance.
    #[allow(clippy::too_many_arguments)]
    fn flee_velocity(
        &self,
        id: PersistentId,
        area: &Area,
        pos: Pos,
        fighter: &Fighter,
        animal: &mut Animal,
        pace_mm_s: i64,
        chests: &super::super::chest::Standing,
    ) -> motion::Exact {
        let Some(threat) = animal.last_threat else {
            return (0, 0);
        };
        let mut dir = (
            i64::from(pos.x - threat.position.x),
            i64::from(pos.y - threat.position.y),
        );
        if dir == (0, 0) {
            let facing = self.individuals.read_body(id, |_, m| m.facing());
            dir = if facing == MoveIntent::STOP {
                (1000, 0)
            } else {
                (i64::from(facing.x()), i64::from(facing.y()))
            };
        }

        // Jink ±0.7 rad when threatened within 1.8 m, for 0.6 s.
        let d2 = dist_sq(pos, threat.position);
        if d2 < i64::from(JINK_NEAR_UNITS).pow(2) && self.tick >= animal.jink_end_tick {
            animal.jink_dir = draw_sign(self.seed, SALT_JINK, animal.number, self.tick);
            animal.jink_end_tick = self.tick + JINK_DURATION_TICKS;
        }
        if self.tick < animal.jink_end_tick && animal.jink_dir != 0 {
            dir = rotate_10k(dir, JINK_COS, i64::from(animal.jink_dir) * JINK_SIN);
        }

        // Obstacle avoidance: deflect away from blocked tiles (walls, water, buildings, chests).
        let walk_radius = fighter.walk_radius();
        let walkable = |c: Cell| footing(area, chests, c);
        let cur = self.individuals.read_body(id, |_, m| m.velocity);
        let chosen = self.clear_flee_direction(
            animal.number,
            pos,
            dir,
            (cur.x, cur.y),
            walk_radius,
            walkable,
        );

        scale_vec(chosen, AnimalLaw::speed_subunits(pace_mm_s))
    }

    fn clear_flee_direction(
        &self,
        number: u32,
        pos: Pos,
        base: (i64, i64),
        cur_vel: (i64, i64),
        radius: i32,
        walkable: impl Fn(Cell) -> bool,
    ) -> (i64, i64) {
        let probe_clear = |dir: (i64, i64), dist: i32| -> bool {
            let len = motion::length_up(dir.0, dir.1);
            if len == 0 {
                return false;
            }
            let step = |g: i64| (i128::from(g) * i128::from(dist) / len as i128) as i32;
            let to = Pos {
                x: pos.x + step(dir.0),
                y: pos.y + step(dir.1),
            };
            motion::sweep_clear(&walkable, radius, pos, to)
        };

        if probe_clear(base, AVOID_FAR_UNITS) {
            return base;
        }
        let cross =
            i128::from(base.0) * i128::from(cur_vel.1) - i128::from(base.1) * i128::from(cur_vel.0);
        let pref: i64 = if cross > 0 {
            1
        } else if cross < 0 {
            -1
        } else {
            i64::from(draw_sign(
                self.seed,
                SALT_STEER,
                number,
                self.tick / THINK_PERIOD,
            ))
        };

        for dist in [AVOID_FAR_UNITS, AVOID_NEAR_UNITS] {
            if dist == AVOID_NEAR_UNITS && probe_clear(base, dist) {
                return base;
            }
            for &(cos, sin) in &DEFLECTIONS {
                for sign in [pref, -pref] {
                    let cand = rotate_10k(base, cos, sign * sin);
                    if probe_clear(cand, dist) {
                        return cand;
                    }
                }
            }
        }
        base
    }

    fn solid_bodies_near(&self, id: PersistentId, plane: Plane, pos: Pos) -> Vec<(Pos, i32)> {
        let mut held = Vec::new();
        self.individuals.fighters_near(
            plane,
            pos,
            3 * UNITS_PER_TILE,
            id,
            |_, other_pos, _, other| {
                if other.solid() {
                    held.push((other_pos, other.walk_radius()));
                }
            },
        );
        if held.len() > 1 {
            held.sort_unstable_by_key(|&(p, r)| (p.y, p.x, r));
        }
        held
    }
}
