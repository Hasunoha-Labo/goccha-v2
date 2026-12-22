//! Movement first, then perception, then timed actions in persistent-ID
//! order. A command locks a target, never a hit or a future position.
use super::rescue::FallCause;
use super::*;
use crate::explore::{
    ObservedId,
    ecs::{CarriedBy, Components},
    identity::PersistentId,
    spatial::{clear_segment, within},
    step::Seen,
};
use goccha_items::{Body, Condition, GearStats, Slot};
use std::sync::Arc;

mod armor_drop;
mod blow;
mod data;
mod state;
pub use blow::Tell;
use blow::{Contact, Shape};
pub(in crate::explore) use data::Laws;
pub(in crate::explore) use state::{FighterState, SwingState};
#[cfg(test)]
mod tests;

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum CombatantKind {
    Player,
    /// By the id of its record in `content/enemies/enemies.json`.
    Creature(Arc<str>),
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Phase {
    Idle,
    Move,
    Windup,
    Strike,
    Recover,
    Hurt,
    Fallen,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Cue {
    Windup,
    Swing,
    Hit,
    Miss,
    Block,
    Hurt,
    Fall,
}

/// What one call to [`World::injure`] did to its target.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(in crate::explore) enum Injury {
    /// Health fell and stays above zero.
    Wounded,
    /// Health reached zero on this call; the target stopped and dropped its gear.
    Fell,
    /// No living fighter, or nothing to take.
    Ignored,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct CombatantView {
    pub observed_id: u32,
    /// Current and maximum HP travel together, only for the controlled body.
    pub health: Option<(u16, u16)>,
    pub kind: CombatantKind,
    pub position: Pos,
    pub facing: MoveIntent,
    pub phase: Phase,
    pub phase_start_tick: u64,
    pub phase_end_tick: u64,
    pub weapon: String,
    pub armor: String,
    /// While a creature winds up, the ground its committed blow covers.
    pub tell: Option<Tell>,
}

/// How a creature hunts. The traveller has none of it.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
struct Pursuit {
    sight: i32,
    speed: i32,
    ram: Option<Ram>,
}

/// How large a body is, by what the size is asked for.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
struct Size {
    /// What it needs to walk.
    walk: i32,
    /// What a blow finds of it.
    struck: i32,
    /// Whether the traveller and it stand in each other's way.
    stops_traveller: bool,
}

impl Size {
    const TRAVELLER: Self = Self {
        walk: BODY_RADIUS_UNITS,
        struck: BODY_RADIUS_UNITS,
        stops_traveller: true,
    };
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
struct Ram {
    near: i32,
    far: i32,
    speed_mm_per_second: i64,
    ticks: u64,
}

/// The blow a fighter can deliver now: its innate power plus a usable
/// weapon's attack, and the weapon's reach and timing in place of its own.
/// Fixed when a windup is accepted, so a later change of gear never alters
/// a blow already telegraphed.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(in crate::explore) struct Swing {
    power: u32,
    reach: i32,
    windup: u64,
    recovery: u64,
}

/// All that a definition says of one kind of fighter, shared by everyone of
/// that kind. A fighter holds nothing of it but the kind's own progress, and
/// a save nothing but the kind's id.
#[derive(Debug, PartialEq, Eq)]
pub(in crate::explore) struct Law {
    revision: u16,
    kind: CombatantKind,
    max_hp: u16,
    body: Body,
    size: Size,
    /// The blow without a weapon.
    bare: Swing,
    /// What any blow of it covers along the heading it commits to. None for one that follows
    /// its target.
    contact: Option<Contact>,
    strike: u64,
    hurt: u64,
    divisor: u32,
    pursuit: Option<Pursuit>,
    /// Whether it wears a piece for as long as it lives. Never the traveller,
    /// whose gear is chosen in play.
    armored: bool,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub(in crate::explore) struct Fighter {
    law: Arc<Law>,
    pub(in crate::explore) origin: crate::explore::spatial::Plane,
    /// The middle of a creature's territory.
    home: Option<Pos>,
    hp: u16,
    pub(in crate::explore) armor: Option<PersistentId>,
    phase: Phase,
    start: u64,
    end: u64,
    ready: u64,
    pub(in crate::explore) target: Option<PersistentId>,
    /// The committed blow while `target` is set.
    swing: Option<Swing>,
    aim: MoveIntent,
    ramming: bool,
}

fn direction(from: Pos, to: Pos) -> MoveIntent {
    MoveIntent::new(i64::from(to.x - from.x), i64::from(to.y - from.y))
}

impl Fighter {
    fn new(law: Arc<Law>, origin: crate::explore::spatial::Plane, home: Option<Pos>) -> Self {
        Self {
            hp: law.max_hp,
            law,
            origin,
            home,
            armor: None,
            phase: Phase::Idle,
            start: 0,
            end: 0,
            ready: 0,
            target: None,
            swing: None,
            aim: MoveIntent::STOP,
            ramming: false,
        }
    }

    /// Its blow without a weapon, in a weapon's terms.
    pub(in crate::explore) fn bare_hands(&self) -> GearStats {
        let bare = self.law.bare;
        GearStats::Weapon {
            attack: 0,
            reach: bare.reach,
            windup_ticks: bare.windup as u32,
            recovery_ticks: bare.recovery as u32,
        }
    }

    /// The ground this blow of it covers of a body struck as `radius` wide.
    fn shape(&self, swing: Swing, radius: i32) -> Shape {
        let shape = Shape {
            reach: swing.reach,
            contact: self.law.contact,
        };
        shape.against(radius)
    }

    pub(super) fn walk_radius(&self) -> i32 {
        self.law.size.walk
    }

    /// A cart is as wide as a traveller and may have to stand where its puller stood, so nobody
    /// who fits where it does not can pull one.
    pub(in crate::explore) fn can_draw(&self) -> bool {
        self.alive() && self.law.size.walk >= BODY_RADIUS_UNITS
    }

    /// Whether the two hold each other up: the traveller and a creature that stops them.
    fn bars(&self, other: &Self) -> bool {
        self.is_creature() != other.is_creature()
            && self.law.size.stops_traveller
            && other.law.size.stops_traveller
    }

    pub(in crate::explore) fn alive(&self) -> bool {
        self.hp > 0
    }

    pub(in crate::explore) fn is_creature(&self) -> bool {
        self.law.pursuit.is_some()
    }

    /// Whether it wears the piece it leaves behind. The traveller's gear is no part of this.
    pub(in crate::explore) fn wears_loot(&self) -> bool {
        self.law.armored && self.alive()
    }

    /// The tick at which it fell, while it is down.
    pub(super) fn fell_at(&self) -> Option<u64> {
        (self.hp == 0).then_some(self.start)
    }

    /// Where a creature was placed and how far from there it goes for someone.
    pub(super) fn territory(&self) -> Option<(Pos, i32)> {
        self.home.zip(self.law.pursuit.map(|p| p.sight))
    }

    /// Back on its feet and free to act, with this share of its health.
    pub(super) fn revive(&mut self, hp_permille: u32, tick: u64) {
        self.hp = (u32::from(self.law.max_hp) * hp_permille / 1000).max(1) as u16;
        self.enter(Phase::Idle, tick, 0);
        self.ready = tick;
    }

    fn enter(&mut self, phase: Phase, tick: u64, end: u64) {
        self.phase = phase;
        self.start = tick;
        self.end = end;
    }

    fn wind_up(
        &mut self,
        target: PersistentId,
        aim: MoveIntent,
        tick: u64,
        ramming: bool,
        swing: Swing,
    ) {
        self.ramming = ramming;
        self.target = Some(target);
        self.swing = Some(swing);
        self.aim = aim;
        self.enter(Phase::Windup, tick, tick + swing.windup);
        self.ready = self.end + self.law.strike + swing.recovery;
    }

    /// End a committed blow, including the charge it carried.
    fn stand_down(&mut self) {
        self.target = None;
        self.swing = None;
        self.ramming = false;
    }

    fn track_motion(&mut self, tick: u64, moving: bool) {
        if matches!(self.phase, Phase::Fallen | Phase::Windup) || self.end > tick {
            return;
        }
        let phase = if self.ready > tick {
            Phase::Recover
        } else if moving {
            Phase::Move
        } else {
            Phase::Idle
        };
        if phase != self.phase {
            self.enter(
                phase,
                tick,
                if phase == Phase::Recover {
                    self.ready
                } else {
                    0
                },
            );
        }
    }
}

impl World {
    fn position(&self, id: PersistentId) -> Pos {
        self.individuals.read_character(id, |p, _, _| p)
    }

    fn visible_id(&self, eye: PersistentId, target: PersistentId) -> Option<ObservedId> {
        self.individuals
            .read_observer(eye, |s, _| s?.visible_fighter(target))
    }

    /// How wide a target is to a blow.
    fn struck_radius(&self, id: PersistentId) -> i32 {
        let fighter = self.individuals.fighter(id);
        fighter.map_or(BODY_RADIUS_UNITS, |f| f.law.size.struck)
    }

    /// The ground this blow of `id` covers of `target`.
    fn shape(&self, id: PersistentId, swing: Swing, target: PersistentId) -> Shape {
        let radius = self.struck_radius(target);
        self.individuals.fighter(id).unwrap().shape(swing, radius)
    }

    /// Where `id`, which is `me`, last saw the living it cannot walk through, and how wide each is.
    /// One out of its view never holds it up: the walk would tell
    /// where it is. The fallen and its own kind are no obstacle.
    pub(super) fn opponents_in_view(&self, id: PersistentId, me: &Fighter) -> Vec<(Pos, i32)> {
        self.individuals.read_observer(id, |seen, _| {
            seen.into_iter()
                .flat_map(|s| s.fighters_in_view())
                .filter_map(|(target, at)| {
                    let other = self.individuals.fighter(target)?;
                    (other.alive() && me.bars(&other)).then(|| (at, other.walk_radius()))
                })
                .collect()
        })
    }

    // A successful stair crossing ends both sides of a committed exchange.
    // Never replay its sounds or resolve it on a different floor, even if
    // the player comes straight back before another tick.
    pub(super) fn disengage(&mut self) {
        let actor = self.control.0;
        for id in self.individuals.fighters() {
            let f = self.individuals.fighter_mut(id);
            if f.hp > 0 && (id == actor || f.target == Some(actor)) {
                f.stand_down();
                f.enter(Phase::Idle, self.tick, 0);
                f.track_motion(self.tick, false);
            }
        }
    }

    /// One rule for every fighter. A broken or absent weapon leaves the
    /// unarmed blow from the fighter's own definition.
    fn swing(&self, id: PersistentId) -> Swing {
        let f = self.individuals.fighter(id).unwrap();
        let gear = self.individuals.equipment(id);
        if gear.weapon.is_empty() {
            return f.law.bare;
        }
        Swing {
            power: f.law.bare.power + gear.attack,
            reach: gear.reach,
            windup: u64::from(gear.windup_ticks),
            recovery: u64::from(gear.recovery_ticks),
        }
    }

    pub(super) fn fallen(&self) -> bool {
        self.individuals
            .fighter(self.control.0)
            .is_some_and(|f| f.hp == 0)
    }

    pub(super) fn combatants(&self) -> Vec<CombatantView> {
        let actor = self.control.0;
        let own_size = self.struck_radius(actor);
        let mut views = Vec::new();
        for id in self.individuals.fighters() {
            let observed_id = if id == actor {
                0
            } else if let Some(handle) = self.visible_id(actor, id) {
                handle.0.get()
            } else {
                continue;
            };
            let f = self.individuals.fighter(id).unwrap();
            let (position, facing) = self.individuals.read_character(id, |p, m, _| (p, m.facing));
            // Only the public type of what is worn, never its material.
            let worn = self.individuals.equipment(id);
            views.push(CombatantView {
                observed_id,
                health: (id == actor).then_some((f.hp, f.law.max_hp)),
                kind: f.law.kind.clone(),
                position,
                facing: if matches!(f.phase, Phase::Windup | Phase::Strike) {
                    f.aim
                } else {
                    facing
                },
                phase: f.phase,
                phase_start_tick: f.start,
                phase_end_tick: f.end,
                weapon: worn.weapon,
                armor: worn.armor,
                tell: f
                    .swing
                    .filter(|_| f.phase == Phase::Windup)
                    .and_then(|swing| f.shape(swing, own_size).tell()),
            });
        }
        views.sort_by_key(|v| v.observed_id);
        views
    }

    pub(super) fn attack_plan(&self, handle: ObservedId) -> Result<PersistentId, Rejected> {
        let actor = self.control.0;
        let target = self
            .individuals
            .read_observer(actor, |s, _| {
                let seen = s?.records.get(&handle)?;
                matches!(&seen.state, Seen::Combatant(s) if s.visible).then_some(seen.target)
            })
            .ok_or(Rejected::Unavailable)?;
        let f = self
            .individuals
            .fighter(actor)
            .ok_or(Rejected::Unavailable)?;
        if self.individuals.fighter(target).is_none_or(|t| t.hp == 0) {
            return Err(Rejected::Unavailable);
        }
        if f.ready > self.tick {
            return Err(Rejected::Busy);
        }
        let (from, to) = (self.position(actor), self.position(target));
        let shape = self.shape(actor, self.swing(actor), target);
        if !shape.lands(from, direction(from, to), to) {
            return Err(Rejected::OutOfReach);
        }
        Ok(target)
    }

    pub(super) fn attack(&mut self, handle: ObservedId) -> Result<(), Rejected> {
        let id = self.control.0;
        let target = self.attack_plan(handle)?;
        let aim = direction(self.position(id), self.position(target));
        let swing = self.swing(id);
        self.individuals
            .fighter_mut(id)
            .wind_up(target, aim, self.tick, false, swing);
        let motion = self.individuals.character_mut(id).1;
        motion.travel = None;
        motion.facing = aim;
        Ok(())
    }

    // Steer only from the last completed observation. A lost trail
    // immediately stops pursuit. Collision uses the ordinary walking step.
    pub(super) fn pursue(&mut self) {
        let actor = self.control.0;
        let prey = self.struck_radius(actor);
        for id in self.individuals.fighters() {
            let f = self.individuals.fighter(id).unwrap();
            let (Some(ai), Some(home)) = (f.law.pursuit, f.home) else {
                continue;
            };
            if id == actor || f.hp == 0 {
                continue;
            }
            if self.individuals.plane(id) != self.individuals.plane(actor) {
                let motion = self.individuals.character_mut(id).1;
                motion.steer(MoveIntent::STOP);
                motion.velocity = Velocity::default();
                continue;
            }
            let mut movement = MoveIntent::STOP;
            let mut speed = self.tuning.walk_mm_per_second;
            // Rush along the original bearing, even if the target sidesteps.
            // Use the same swept body and terrain as normal movement.
            let rush = ai
                .ram
                .filter(|ram| f.ramming && f.target.is_some() && f.end - self.tick < ram.ticks);
            if let Some(ram) = rush {
                movement = f.aim;
                speed = ram.speed_mm_per_second;
            } else if f.ready <= self.tick && self.visible_id(id, actor).is_some() && !self.fallen()
            {
                let from = self.position(id);
                let to = self.position(actor);
                if within(home, to, ai.sight)
                    && within(from, to, ai.sight)
                    && !within(from, to, f.shape(self.swing(id), prey).reach)
                {
                    let d = direction(from, to);
                    let scale = |x: i32| i64::from(x * ai.speed / MOVE_FULL);
                    movement = MoveIntent::new(scale(d.x()), scale(d.y()));
                }
            }
            let motion = self.individuals.character_mut(id).1;
            motion.steer(movement);
            self.advance_character(id, None, speed, &mut Vec::new());
        }
    }

    /// Returns the public handle the cue was reported under, if it was seen.
    fn cue(&self, id: PersistentId, cue: Cue, events: &mut Vec<Event>) -> Option<u32> {
        let observed_id = if id == self.control.0 {
            0
        } else {
            self.visible_id(self.control.0, id)?.0.get()
        };
        events.push(Event::Combat {
            tick: self.tick,
            observed_id,
            cue,
        });
        Some(observed_id)
    }

    pub(super) fn resolve_combat(&mut self, events: &mut Vec<Event>) {
        for id in self.individuals.fighters() {
            let moving = self
                .individuals
                .read_character(id, |_, m, _| m.velocity != Velocity::default());
            let f = self.individuals.fighter_mut(id);
            f.track_motion(self.tick, moving);
            if f.hp == 0 {
                continue;
            }
            if let Some(target) = f.target {
                let due = f.end == self.tick;
                if f.start + 1 == self.tick && id == self.control.0 {
                    self.cue(id, Cue::Windup, events);
                }
                if due {
                    self.strike(id, target, events);
                }
                continue;
            }
            let (Some(ai), Some(home)) = (f.law.pursuit, f.home) else {
                continue;
            };
            let actor = self.control.0;
            if id != actor
                && f.ready <= self.tick
                && !self.fallen()
                && self.visible_id(id, actor).is_some()
                && self.visible_id(actor, id).is_some()
                && within(home, self.position(actor), ai.sight)
            {
                // Read only here: looking through what everyone wears is dear, and nothing
                // since this turn began has changed it.
                let swing = self.swing(id);
                let reach = self.shape(id, swing, actor).reach.min(ai.sight);
                let from = self.position(id);
                let to = self.position(actor);
                // A traveller who holds the middle distance can bait a charge.
                // Closing in directly instead leads to a short melee exchange.
                let ram = ai
                    .ram
                    .is_some_and(|ram| !within(from, to, ram.near) && within(from, to, ram.far))
                    && self
                        .individuals
                        .read_character(actor, |_, m, _| m.velocity == Velocity::default());
                if !ram && !within(from, to, reach) {
                    continue;
                }
                let aim = direction(from, to);
                self.individuals.character_mut(id).1.facing = aim;
                self.individuals
                    .fighter_mut(id)
                    .wind_up(actor, aim, self.tick, ram, swing);
                self.cue(id, Cue::Windup, events);
            }
        }
    }

    fn strike(&mut self, id: PersistentId, target: PersistentId, events: &mut Vec<Event>) {
        let f = self.individuals.fighter_mut(id);
        let swing = f.swing.expect("an accepted windup commits its blow");
        f.stand_down();
        f.enter(Phase::Strike, self.tick, self.tick + f.law.strike);
        let (power, divisor, aim) = (swing.power, f.law.divisor, f.aim);
        let shape = self.shape(id, swing, target);
        self.cue(id, Cue::Swing, events);
        if self.visible_id(id, target).is_none()
            || self.visible_id(target, id).is_none()
            || !shape.lands(self.position(id), aim, self.position(target))
            || self.individuals.fighter(target).is_none_or(|t| t.hp == 0)
        {
            self.cue(id, Cue::Miss, events);
            return;
        }
        let absorbed = self.protection(target) / divisor;
        let damage = power.saturating_sub(absorbed);
        if absorbed > 0 {
            self.cue(target, Cue::Block, events);
        }
        self.wear(id, Slot::Hand, events);
        self.wear(target, Slot::Body, events);
        if damage == 0 {
            return;
        }
        self.cue(id, Cue::Hit, events);
        self.cue(target, Cue::Hurt, events);
        match self.injure(target, damage, events) {
            Injury::Wounded => {
                // Only a blow flinches. It cannot reset a committed swing or
                // shorten recovery.
                let t = self.individuals.fighter_mut(target);
                if t.target.is_none() && t.phase != Phase::Strike {
                    t.enter(Phase::Hurt, self.tick, self.tick + t.law.hurt);
                    t.ready = t.ready.max(t.end);
                }
            }
            Injury::Fell => {
                let kind = self.individuals.fighter_mut(id).law.kind.clone();
                self.felled_by(target, FallCause::Blow(kind));
            }
            Injury::Ignored => {}
        }
    }

    /// A blow that reached a body wears what is in the hand as it lands and what it landed on, even
    /// if that took all of it. The blow itself is already settled: the one that breaks a piece
    /// still counts in full.
    fn wear(&mut self, id: PersistentId, slot: Slot, events: &mut Vec<Event>) {
        if let Some((observed_id, condition)) = self.individuals.wear(id, slot)
            && id == self.control.0
            && condition >= Condition::Worn
        {
            events.push(Event::GearWorn {
                tick: self.tick,
                observed_id,
                condition,
            });
        }
    }

    /// Every body, the traveller's or a creature's, adds what it wears on the
    /// body to its own innate protection by the same rule.
    fn protection(&self, id: PersistentId) -> u32 {
        let innate = self
            .individuals
            .fighter(id)
            .unwrap()
            .law
            .body
            .protection(None);
        innate + self.individuals.equipment(id).protection
    }

    /// The one change to a fighter's health from any cause: a blow, hunger,
    /// a fall. Reaching zero stops the body, ends its action and drops what
    /// it wore, once. Callers add their own cues; this adds only `Fall`.
    pub(in crate::explore) fn injure(
        &mut self,
        target: PersistentId,
        amount: u32,
        events: &mut Vec<Event>,
    ) -> Injury {
        if amount == 0 || self.individuals.fighter(target).is_none_or(|t| t.hp == 0) {
            return Injury::Ignored;
        }
        let t = self.individuals.fighter_mut(target);
        t.hp =
            t.hp.saturating_sub(u16::try_from(amount).unwrap_or(u16::MAX));
        if t.hp > 0 {
            return Injury::Wounded;
        }
        t.stand_down();
        t.enter(Phase::Fallen, self.tick, 0);
        let armor = t.armor.take();
        self.individuals.let_go(target);
        let m = self.individuals.character_mut(target).1;
        m.steer(MoveIntent::STOP);
        m.velocity = Velocity::default();
        let source_observed_id = self.cue(target, Cue::Fall, events);
        if let Some(armor) = armor {
            let at = self.armor_landing(target);
            self.individuals.drop_armor(target, armor, at);
        }
        // Whoever stands at the body can now make out what it held.
        self.refresh_objects();
        if let Some(armor) = armor {
            let seen = self
                .individuals
                .read_observer(self.control.0, |s, _| s?.visible_item(armor));
            if let Some(handle) = seen {
                events.push(Event::LootDropped {
                    tick: self.tick,
                    observed_id: handle.0.get(),
                    source_observed_id,
                });
            }
        }
        Injury::Fell
    }
}

impl Individuals {
    // #76 consumes a dose only if this changes a living wearer's HP.
    pub(in crate::explore) fn heal(&mut self, wearer: PersistentId, amount: u32) -> bool {
        let Some(f) = self.fighter(wearer) else {
            return false;
        };
        if amount == 0 || f.hp == 0 || f.hp == f.law.max_hp {
            return false;
        }
        self.fighter_mut(wearer).hp = u32::from(f.hp)
            .saturating_add(amount)
            .min(u32::from(f.law.max_hp)) as u16;
        true
    }
}
