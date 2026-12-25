//! The body's metabolism (#60 J, #76 laws). This system is the only writer
//! of [`Metabolism`]: once per tick in ID order, the walking meter after
//! each step, and eating through the bag's Use. HP changes only through
//! combat's `heal` and `World::injure`.
use super::combat::Injury;
use super::rescue::FallCause;
use super::*;
use crate::explore::identity::PersistentId;
use crate::explore::time::{TICKS_PER_GAME_MINUTE, TICKS_PER_SECOND};
use crate::explore::{MILLIMETRES_PER_TILE, motion::WALK_DENOMINATOR};
use goccha_definitions::rescue::Waking;
use goccha_vitals::{Laws, Load, Pace, Tier, Units, Vitals};
use std::sync::Arc;

#[cfg(test)]
mod tests;

/// Exact position units per metre: a tile is `MILLIMETRES_PER_TILE` mm of
/// `UNITS_PER_TILE` units, each split into `WALK_DENOMINATOR` parts.
const DISTANCE_PER_METRE: u64 =
    UNITS_PER_TILE as u64 * WALK_DENOMINATOR as u64 * 1000 / MILLIMETRES_PER_TILE as u64;
const _: () = assert!(
    (UNITS_PER_TILE as u64 * WALK_DENOMINATOR as u64 * 1000)
        .is_multiple_of(MILLIMETRES_PER_TILE as u64)
);

pub(in crate::explore) const UNITS: Units = Units {
    ticks_per_second: TICKS_PER_SECOND,
    ticks_per_game_minute: TICKS_PER_GAME_MINUTE,
    distance_per_metre: DISTANCE_PER_METRE,
};

/// The ECS component: the laws it was made under and the body's integers.
#[derive(Clone, Debug, PartialEq, Eq)]
pub(in crate::explore) struct Metabolism {
    laws: Arc<Laws>,
    pub(in crate::explore) state: Vitals,
}

impl Metabolism {
    /// A stored body under the given laws, if reachable under them.
    pub(in crate::explore) fn restore(laws: Arc<Laws>, state: Vitals) -> Option<Self> {
        laws.accepts(&state).then_some(Self { laws, state })
    }

    pub(in crate::explore) fn laws(&self) -> &Arc<Laws> {
        &self.laws
    }
}

/// What the controlled individual feels of its own body. Never another's.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct VitalsView {
    pub sp: u16,
    pub max_sp: u16,
    /// Satiety: counts down as the body gets hungry (v1 `hunger`).
    pub hunger: u16,
    pub max_hunger: u16,
    pub hunger_tier: Tier,
    pub needs_food: bool,
    /// From the weight carried, as the bag shows it.
    pub burden_tier: Load,
    /// Where the overburdened tier starts, per mille of capacity. A public
    /// rule: it never depends on what is carried or known.
    pub burden_threshold_permille: u32,
}

/// Net accepted displacement of one tick, in exact position units. A route
/// corner turned within the tick counts as its chord.
pub(super) fn walked(v: Velocity) -> u64 {
    let square = u128::from(v.x.unsigned_abs()).pow(2) + u128::from(v.y.unsigned_abs()).pow(2);
    // One tick moves less than a tile (Motion::valid_for), so this fits.
    u64::try_from(square.isqrt()).expect("sub-tile step")
}

/// The protagonist's body as `laws` begin it.
pub(super) fn born(laws: &str) -> Option<Metabolism> {
    let laws = Arc::new(Laws::parse(laws, UNITS).ok()?);
    let state = laws.spawn(laws.protagonist())?;
    Metabolism::restore(laws, state)
}

impl World {
    /// For worlds staged by tests and the lab, as [`World::prepared`] is.
    /// Gives a new game's traveller the laws' protagonist body. Refuses an
    /// invalid table, a started world, a traveller without HP (starvation
    /// must reach it) or one that already has a body: a restored world
    /// carries its own and is never re-issued.
    pub fn with_vitals(mut self, laws: &str) -> Option<Self> {
        let body = born(laws)?;
        let actor = self.control.0;
        if self.tick != 0
            || self.individuals.fighter(actor).is_none()
            || self.individuals.metabolism(actor).is_some()
        {
            return None;
        }
        self.individuals.make_metabolism(actor, body);
        Some(self)
    }

    pub fn vitals(&self) -> Option<VitalsView> {
        let actor = self.control.0;
        let m = self.individuals.metabolism(actor)?;
        let (laws, v) = (&m.laws, &m.state);
        let (weight, max) = self.individuals.burden(actor);
        Some(VitalsView {
            sp: v.sp,
            max_sp: laws.max_sp(v),
            hunger: v.satiety,
            max_hunger: laws.max_satiety(v),
            hunger_tier: laws.tier(v),
            needs_food: laws.needs_food(v),
            burden_tier: laws.load(weight, max),
            burden_threshold_permille: laws.burden_threshold_permille(),
        })
    }

    pub(super) fn own_hunger_tier(&self) -> Option<Tier> {
        self.individuals.hunger_tier(self.control.0)
    }

    /// The extra satiety of the step `id` just took. Only an accepted
    /// displacement during a tick counts: standing, pushing into a wall,
    /// pausing and changing floors cost nothing here.
    pub(super) fn meter_walk(&mut self, id: PersistentId) {
        if !self.individuals.has_metabolism(id) {
            return;
        }
        let distance = self
            .individuals
            .read_character(id, |_, m, _| walked(m.velocity));
        if distance == 0 {
            return;
        }
        let (weight, max) = self.individuals.burden(id);
        self.individuals.with_metabolism(id, |laws, v| {
            let load = laws.load(weight, max);
            laws.walk(v, load, distance);
        });
    }

    /// One elapsed tick of every body, in ID order.
    pub(super) fn metabolise(&mut self, events: &mut Vec<Event>) {
        for id in self.individuals.metabolisers() {
            let alive = self.individuals.fighter(id).is_some_and(|f| f.alive());
            let tick = self.tick;
            let pace = self.individuals.recovery(id);
            let out = self
                .individuals
                .with_metabolism(id, |laws, v| laws.elapse(v, tick, alive, pace));
            if out.hp_gain > 0 {
                self.individuals.heal(id, out.hp_gain);
            }
            if out.hp_loss > 0 && self.injure(id, out.hp_loss, events) == Injury::Fell {
                self.felled_by(id, FallCause::Hunger);
            }
        }
    }

    /// The tick that just passed, for a body asleep after a fall. It grows
    /// hungry like any other, but its health is settled when it wakes.
    pub(super) fn sleep_through(&mut self, id: PersistentId) {
        if self.individuals.has_metabolism(id) {
            let tick = self.tick;
            self.individuals
                .with_metabolism(id, |laws, v| laws.elapse(v, tick, true, Pace::ORDINARY));
        }
    }

    /// The body that wakes after a fall, apart from its health.
    pub(super) fn recover(&mut self, id: PersistentId, waking: &Waking) {
        if !self.individuals.has_metabolism(id) {
            return;
        }
        self.individuals.with_metabolism(id, |laws, v| {
            let sp = u32::from(laws.max_sp(v)) * waking.sp_permille.get() / 1000;
            v.sp = sp as u16;
            if laws.needs_food(v) {
                let fed = waking.least_satiety_points.get() as u16;
                v.satiety = v.satiety.max(fed.min(laws.max_satiety(v)));
            }
        });
    }
}
