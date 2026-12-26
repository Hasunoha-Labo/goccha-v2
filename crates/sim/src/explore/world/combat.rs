//! Movement first, then perception, then all blows due in the tick together,
//! and only after them new windups. A command locks a target, never a hit or a
//! future position.
use super::rescue::FallCause;
use super::*;
use crate::explore::{
    ObservedId,
    ecs::{CarriedBy, Components},
    identity::PersistentId,
    spatial::{clear_segment, within},
    step::Seen,
};
use goccha_items::{
    Condition, Durability, GearStats, Harm, Item, Layer, Scar, Slot, Striker, points,
};
use std::sync::Arc;

mod armor_drop;
mod attention;
mod blow;
pub(super) mod data;
mod drive;
mod state;
pub(in crate::explore) use attention::{Attention, Dwells, Seat};
pub use blow::Outside;
pub use blow::Tell;
use blow::{Contact, Due, Shape};
pub(in crate::explore) use data::Laws;
pub(super) use drive::Chase;
use drive::Ram;
pub(in crate::explore) use drive::{Drive, Hunt, Want};
pub(in crate::explore) use state::{FighterState, SwingState};
#[cfg(test)]
mod tests;

#[derive(Clone, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub enum CombatantKind {
    Player,
    /// By the id of the record in `content/people/people.json`.
    Person(Arc<str>),
    /// By the id of its record in `content/enemies/enemies.json`.
    Creature(Arc<str>),
    /// By the id of its record in `content/animals/animals.json`.
    Animal(Arc<str>),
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
    /// Ground-plane displacement in the last tick (subunits/tick).
    pub velocity: Velocity,
    /// The way its body points.
    pub facing: MoveIntent,
    /// Idle wildlife posture (`feeding`, `looking`, or `none`).
    pub act: super::animal::AnimalAct,
    pub phase: Phase,
    pub phase_start_tick: u64,
    pub phase_end_tick: u64,
    pub weapon: String,
    pub armor: String,
    /// While a creature winds up, the ground its committed blow covers.
    pub tell: Option<Tell>,
    /// The way that blow goes, with the same tell. The body may still be turning there.
    pub aim: Option<MoveIntent>,
}

/// How a person in view holds themselves.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Pose {
    pub facing: MoveIntent,
    pub phase: Phase,
    pub phase_start_tick: u64,
    pub phase_end_tick: u64,
}

/// How large a body is, by what the size is asked for.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
struct Size {
    /// What it needs to walk.
    walk: i32,
    /// What a blow finds of it.
    struck: i32,
    /// Standing height, by which animals notice it from afar.
    height: i32,
    /// The longest side of it as it is drawn, by which it is noticed from afar.
    longest: i32,
    /// Whether it and other solid bodies stand in each other's way.
    solid: bool,
}

/// How far off somebody may stand to matter to a step, a charge or a way round.
const NEAR: i32 = 3 * UNITS_PER_TILE;

/// Who stands in someone's way: where each is and how wide.
#[derive(Default)]
pub(super) struct Others {
    /// Those it cannot get past but along them. Who is also in the crowd it goes round, but
    /// waits behind them where there is no room.
    pub(super) held: Vec<(Pos, i32)>,
    /// Those it goes round, and past them closely where there is no room.
    pub(super) crowd: Vec<(Pos, i32)>,
}

impl Size {
    const TRAVELLER: Self = Self {
        walk: BODY_RADIUS_UNITS,
        struck: BODY_RADIUS_UNITS,
        height: crate::explore::noticing::PERSON,
        longest: crate::explore::noticing::PERSON,
        solid: true,
    };
}

/// The blow a fighter can deliver now: a usable weapon with its own force behind it, or else what
/// its body strikes with, and the reach and timing of that one.
/// Fixed when a windup is accepted, so a later change of gear never alters
/// a blow already telegraphed.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(in crate::explore) struct Swing {
    striker: Striker,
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
    /// What a blow on it has to go through under what it wears, from the outside in.
    layers: Vec<Layer>,
    /// The id of what the outermost of them is made of, which everybody sees.
    outside: Box<str>,
    size: Size,
    /// The blow without a weapon.
    bare: Swing,
    /// What any blow of it covers along the heading it commits to. None for one that follows
    /// its target.
    contact: Option<Contact>,
    strike: u64,
    hurt: u64,
    /// Whether it wears a piece for as long as it lives. Never the traveller,
    /// whose gear is chosen in play.
    armored: bool,
    /// None for a body that points at once where it goes or strikes. How the traveller turns is
    /// where the rest of their walk is.
    turning: Option<Turning>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub(in crate::explore) struct Fighter {
    law: Arc<Law>,
    pub(in crate::explore) origin: crate::explore::spatial::Plane,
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
    pub(super) fn new(law: Arc<Law>, origin: crate::explore::spatial::Plane) -> Self {
        Self {
            hp: law.max_hp,
            law,
            origin,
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
        let (windup, recovery) = (bare.windup as u32, bare.recovery as u32);
        GearStats::weapon(bare.striker, bare.reach, windup, recovery)
    }

    /// The ground this blow of it covers of a body struck as `radius` wide.
    fn shape(&self, swing: Swing, radius: i32) -> Shape {
        let shape = Shape {
            reach: swing.reach,
            contact: self.law.contact,
        };
        shape.against(radius)
    }

    pub(super) fn charges(&self) -> bool {
        self.ramming
    }

    pub(super) fn turning(&self) -> Option<Turning> {
        self.law.turning
    }

    pub(super) fn walk_radius(&self) -> i32 {
        self.law.size.walk
    }

    pub(super) fn height(&self) -> i32 {
        self.law.size.height
    }

    pub(super) fn solid(&self) -> bool {
        self.law.size.solid
    }

    pub(super) fn hp(&self) -> u16 {
        self.hp
    }

    pub(in crate::explore) fn kind(&self) -> &CombatantKind {
        &self.law.kind
    }

    pub(super) fn bare_striker(&self) -> Striker {
        self.law.bare.striker
    }

    pub(super) fn layers(&self) -> &[Layer] {
        &self.law.layers
    }

    pub(in crate::explore) fn longest(&self) -> i32 {
        self.law.size.longest
    }

    /// A cart is as wide as a traveller and may have to stand where its puller stood, so nobody
    /// who fits where it does not can pull one.
    pub(in crate::explore) fn can_draw(&self) -> bool {
        self.alive() && self.law.size.walk >= BODY_RADIUS_UNITS
    }

    pub(in crate::explore) fn alive(&self) -> bool {
        self.hp > 0
    }

    /// Whether this fighter is a person (the traveller or a resident).
    pub(in crate::explore) fn is_person(&self) -> bool {
        matches!(
            self.law.kind,
            CombatantKind::Player | CombatantKind::Person(_)
        )
    }

    /// What kind of body it is, whatever it does.
    #[cfg(test)]
    pub(in crate::explore) fn is_creature(&self) -> bool {
        matches!(self.law.kind, CombatantKind::Creature(_))
    }

    pub(in crate::explore) fn is_animal(&self) -> bool {
        matches!(self.law.kind, CombatantKind::Animal(_))
    }

    /// Whether it is of a kind that wears a piece for others to find.
    pub(in crate::explore) fn armored(&self) -> bool {
        self.law.armored
    }

    /// Whether it wears the piece it leaves behind. The traveller's gear is no part of this.
    pub(in crate::explore) fn wears_loot(&self) -> bool {
        self.armored() && self.alive()
    }

    /// In a blow of its own, which goes the way it was aimed.
    pub(super) fn strikes(&self) -> bool {
        matches!(self.phase, Phase::Windup | Phase::Strike)
    }

    /// How it holds itself, for a body that points to `facing`.
    pub(in crate::explore) fn pose(&self, facing: MoveIntent) -> Pose {
        Pose {
            facing,
            phase: self.phase,
            phase_start_tick: self.start,
            phase_end_tick: self.end,
        }
    }

    /// The tick at which it fell, while it is down.
    pub(super) fn fell_at(&self) -> Option<u64> {
        (self.hp == 0).then_some(self.start)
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

    /// Nobody strikes with their back: the blow waits for a body that needs `turned` ticks to
    /// point along it, if that is longer than its windup.
    fn wind_up(
        &mut self,
        target: PersistentId,
        aim: MoveIntent,
        turned: u64,
        tick: u64,
        ramming: bool,
        swing: Swing,
    ) {
        self.ramming = ramming;
        self.target = Some(target);
        let windup = swing.windup.max(turned);
        let swing = Swing { windup, ..swing };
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

    pub(in crate::explore) fn track_motion(&mut self, tick: u64, moving: bool) {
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

    pub(in crate::explore) fn ready_blow(&self, tick: u64) -> Option<PersistentId> {
        let target = self.target?;
        (self.end == tick).then_some(target)
    }

    pub(in crate::explore) fn started_windup(&self, tick: u64) -> bool {
        self.target.is_some() && self.start + 1 == tick
    }

    pub(in crate::explore) fn can_wind_up(&self, tick: u64) -> bool {
        self.hp > 0 && self.target.is_none() && self.ready <= tick
    }
}

impl World {
    pub(super) fn position(&self, id: PersistentId) -> Pos {
        self.individuals.read_body(id, |p, _| p)
    }

    fn visible_id(&self, eye: PersistentId, target: PersistentId) -> Option<ObservedId> {
        self.individuals
            .read_observer(eye, |s, _| s?.visible_body(target))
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

    /// The living and solid near `id`, which is `me`, by where it saw them last.
    /// One out of its view never holds it up: the walk would tell
    /// where it is. The fallen are no obstacle, and nobody is to who strikes.
    pub(super) fn others_near(&self, id: PersistentId, me: &Fighter, chase: &Chase) -> Others {
        let mut others = Others::default();
        if !me.law.size.solid {
            return others;
        }
        let from = self.position(id);
        self.individuals.read_observer(id, |seen, _| {
            for (target, at) in seen.into_iter().flat_map(|s| s.bodies_in_view()) {
                if (at.x - from.x).abs().max((at.y - from.y).abs()) > NEAR {
                    continue;
                }
                let Some(other) = self.individuals.fighter(target) else {
                    continue;
                };
                if !other.alive() || !other.law.size.solid {
                    continue;
                }
                let body = (at, other.walk_radius());
                if self.at_odds((id, me), (target, &other)) {
                    others.held.push(body);
                } else if !me.strikes() {
                    others.crowd.push(body);
                    // Pushing on, all who come for the same one would end in one spot.
                    if chase.leads((target, at), (id, from)) || self.looks_after(id, target) {
                        others.held.push(body);
                    }
                }
            }
        });
        others
    }

    /// Whether one of the two is out for the other, wherever they stand, or still in a blow at
    /// them. They hold their ground; all others give way to each other.
    fn at_odds(&self, a: (PersistentId, &Fighter), b: (PersistentId, &Fighter)) -> bool {
        let after = |(id, me): (PersistentId, &Fighter), (other, f): (PersistentId, &Fighter)| {
            me.target == Some(other) || self.individuals.wants(id, f)
        };
        after(a, b) || after(b, a)
    }

    // A successful stair crossing of `actor` ends both sides of a committed exchange.
    // Never replay its sounds or resolve it on a different floor, even if
    // they come straight back before another tick.
    pub(super) fn disengage(&mut self, actor: PersistentId) {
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
        let bare = f.law.bare;
        let Some(strike) = self.individuals.equipment(id).strike else {
            return bare;
        };
        Swing {
            striker: strike.wielded(bare.striker.force),
            reach: strike.reach,
            windup: u64::from(strike.windup),
            recovery: u64::from(strike.recovery),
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
            // Other people are told of by name, as [`ResidentView`](crate::explore::ResidentView).
            if id != actor && f.is_person() {
                continue;
            }
            let (position, velocity, facing) = self
                .individuals
                .read_body(id, |p, m| (p, m.velocity, m.facing()));
            let act = self.animal_act(id);
            // Only the public type of what is worn, never its material.
            let worn = self.individuals.equipment(id);
            let rush_ticks = if f.ramming {
                self.individuals
                    .drive(id)
                    .and_then(|d| d.hunt.ram)
                    .map_or(0, |ram| ram.ticks)
            } else {
                0
            };
            let tell = f
                .swing
                .filter(|_| f.phase == Phase::Windup)
                .and_then(|swing| f.shape(swing, own_size).tell(rush_ticks));
            views.push(CombatantView {
                observed_id,
                health: (id == actor).then_some((f.hp, f.law.max_hp)),
                kind: f.law.kind.clone(),
                position,
                velocity,
                facing,
                act,
                phase: f.phase,
                phase_start_tick: f.start,
                phase_end_tick: f.end,
                weapon: worn.weapon,
                armor: worn.armor,
                tell,
                aim: tell.map(|_| f.aim),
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
        let turning = self.turning(id);
        let motion = self.individuals.character_mut(id).1;
        motion.travel = None;
        motion.turn_to(aim, turning);
        let turned = motion.ticks_to_turn(turning);
        self.individuals
            .fighter_mut(id)
            .wind_up(target, aim, turned, self.tick, false, swing);
        self.plant(id);
        Ok(())
    }

    /// Stands still at once, unless told to go, once everybody has looked in this tick: whoever
    /// sees them sees them stand.
    fn plant(&mut self, id: PersistentId) {
        if self.individuals.body_mut(id).1.plant() {
            self.refresh_objects();
        }
    }

    /// Returns the public handle the cue was reported under, if it was seen.
    fn cue(&self, id: PersistentId, cue: Cue, events: &mut Vec<Event>) -> Option<u32> {
        self.cue_with(id, cue, None, None, None, events)
    }

    fn cue_with(
        &self,
        id: PersistentId,
        cue: Cue,
        weapon: Option<String>,
        through: Option<u8>,
        outside: Option<Outside>,
        events: &mut Vec<Event>,
    ) -> Option<u32> {
        let observed_id = if id == self.control.0 {
            0
        } else {
            self.visible_id(self.control.0, id)?.0.get()
        };
        events.push(Event::Combat {
            tick: self.tick,
            observed_id,
            cue,
            weapon,
            through,
            outside,
        });
        Some(observed_id)
    }

    /// The blows of one tick fall together: whoever was on their feet as it began deals theirs and
    /// can be struck. Only then does anybody wind up for another.
    pub(super) fn resolve_combat(&mut self, events: &mut Vec<Event>) {
        self.land_blows(events);
        self.wind_up(events);
    }

    fn land_blows(&mut self, events: &mut Vec<Event>) {
        let (hero_windup, ready) = self
            .individuals
            .advance_fighters_for_blows(self.tick, self.control.0);
        if hero_windup {
            self.cue(self.control.0, Cue::Windup, events);
        }
        if ready.is_empty() {
            return;
        }
        let due = ready
            .into_iter()
            .map(|(id, target)| Due {
                blow: self.blow(id, target),
                id,
                target,
            })
            .collect();
        self.land_together(due, events);
    }

    /// Blows that fall together, each worked out before any takes effect. Everybody struck is hurt
    /// once, by all of theirs, and told of the hardest last (ties by attacker kind, then
    /// persistent ID).
    fn land_together(&mut self, mut due: Vec<Due>, events: &mut Vec<Event>) {
        for Due { id, .. } in &due {
            let f = self.individuals.fighter_mut(*id);
            let charged = f.charges();
            f.stand_down();
            f.enter(Phase::Strike, self.tick, self.tick + f.law.strike);
            if charged {
                // Nor does its charge carry it on.
                self.individuals.character_mut(*id).1.halt();
            }
        }
        // Two who fall side by side choose in this order where their gear comes to lie.
        due.sort_by_cached_key(|Due { blow, id, target }| {
            let at = self.position(*target);
            let kind = self.individuals.fighter(*id).unwrap().law.kind.clone();
            let place = (self.individuals.plane(*target), at.y, at.x, *target);
            (place, blow.harm.as_ref().map_or(0, Harm::pain), kind, *id)
        });
        let pains: Vec<_> = due.iter().map(|one| self.strike(one, events)).collect();
        let mut pains = pains.into_iter();
        for blows in due.chunk_by(|a, b| a.target == b.target) {
            let scars: Vec<_> = blows.iter().filter_map(|one| one.blow.plate).collect();
            if !scars.is_empty() {
                let target = blows[0].target;
                self.wear(target, Slot::Body, |armor| armor.hits(&scars), events);
            }
            let pain = pains.by_ref().take(blows.len()).sum();
            self.suffer(blows.last().expect("not empty"), pain, events);
        }
    }

    fn wind_up(&mut self, events: &mut Vec<Event>) {
        let ready = self
            .individuals
            .ready_windup_drivers(self.tick, self.control.0);
        if ready.is_empty() {
            return;
        }
        let quarry = self.quarry();
        for (id, drive) in ready {
            let Some(mark) = self.mark(id, &drive, &quarry) else {
                continue;
            };
            // Read only here: looking through what everyone wears is dear, and nothing
            // since this turn began has changed it.
            let swing = self.swing(id);
            let reach = self.shape(id, swing, mark.id).reach.min(drive.hunt.sight);
            let (from, to) = (self.position(id), mark.at);
            // Someone who holds the middle distance can bait a charge.
            // Closing in directly instead leads to a short melee exchange.
            // The traveller holds it from letting go, though still running on.
            let me = mark.id == self.control.0;
            let ram = drive
                .hunt
                .ram
                .is_some_and(|ram| !within(from, to, ram.near) && within(from, to, ram.far))
                && self.individuals.read_character(mark.id, |_, m, _| {
                    m.velocity == Velocity::default() || me && m.unled()
                });
            if !ram && !within(from, to, reach) {
                continue;
            }
            let aim = direction(from, to);
            let turning = self.turning(id);
            let motion = self.individuals.character_mut(id).1;
            motion.turn_to(aim, turning);
            let turned = motion.ticks_to_turn(turning);
            self.individuals
                .fighter_mut(id)
                .wind_up(mark.id, aim, turned, self.tick, ram, swing);
            // Its walk does not carry it on.
            self.individuals.character_mut(id).1.halt();
            self.cue(id, Cue::Windup, events);
        }
    }

    /// Tells of a blow and wears what it was struck with. Returns the pain it gives.
    fn strike(&mut self, due: &Due, events: &mut Vec<Event>) -> u32 {
        let (blow, id, target) = (&due.blow, due.id, due.target);
        self.cue_with(
            id,
            Cue::Swing,
            Some(blow.weapon.clone()),
            None,
            None,
            events,
        );
        let Some(harm) = &blow.harm else {
            self.cue(id, Cue::Miss, events);
            return 0;
        };
        let dealt = harm.pain();
        if points(harm.kept) > 0 || dealt == 0 {
            let through = if dealt == 0 { 0 } else { harm.through() };
            let met = blow.met.clone();
            self.cue_with(target, Cue::Block, None, Some(through), met, events);
        }
        self.wear(id, Slot::Hand, |weapon| weapon.struck(harm.wear), events);
        if dealt > 0 {
            self.cue(id, Cue::Hit, events);
            // Under what is worn, which gave way, and never a layer further in.
            let bare = Some(self.skin(target));
            self.cue_with(target, Cue::Hurt, None, None, bare, events);
        }
        dealt
    }

    /// What all the blows of a tick do to the one they met, of whom this was the hardest.
    fn suffer(&mut self, hardest: &Due, pain: u32, events: &mut Vec<Event>) {
        let &Due { id, target, .. } = hardest;
        let seen = self.visible_id(target, id).is_some();
        match self.injure(target, pain, events) {
            Injury::Wounded => {
                self.plant(target);
                // Only a blow flinches. It cannot reset a committed swing or
                // shorten recovery.
                let t = self.individuals.fighter_mut(target);
                if t.target.is_none() && t.phase != Phase::Strike {
                    t.enter(Phase::Hurt, self.tick, self.tick + t.law.hurt);
                    t.ready = t.ready.max(t.end);
                }
            }
            Injury::Fell => {
                let cause = if seen {
                    FallCause::Blow(self.individuals.fighter_mut(id).law.kind.clone())
                } else {
                    FallCause::UnseenBlow
                };
                self.felled_by(target, cause);
            }
            Injury::Ignored => {}
        }
    }

    /// A blow that reached a body wears what is in the hand as it lands and what it landed on, even
    /// if that took all of it.
    fn wear(
        &mut self,
        id: PersistentId,
        slot: Slot,
        blow: impl FnOnce(&mut Item) -> Option<Durability>,
        events: &mut Vec<Event>,
    ) {
        if let Some((observed_id, condition)) = self.individuals.wear(id, slot, blow)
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
        if let Some(shop) = self.individuals.kept_shop(target) {
            self.individuals.note_vacant(shop, self.tick);
        }
        if let Some(mut animal) = self.individuals.animal(target) {
            animal.fall();
            self.individuals.set_animal(target, animal);
        }
        self.individuals.let_go(target);
        let m = self.individuals.body_mut(target).1;
        m.steer(MoveIntent::STOP);
        m.plant();
        // It comes round no further.
        m.face(m.facing());
        let source_observed_id = self.cue(target, Cue::Fall, events);
        let dropped = armor.map(|armor| {
            let at = self.armor_landing(target);
            self.individuals.drop_armor(target, armor, at);
            (armor, at)
        });
        // Whoever stands at the body can now make out what it held.
        self.refresh_objects();
        if let Some((armor, at)) = dropped {
            // Only near: further off a piece has its turn to be noticed, and is told by lying there.
            let me = self.control.0;
            let near = within(self.position(me), at, self.near_sight());
            let seen = self
                .individuals
                .read_observer(me, |s, _| s?.visible_item(armor));
            if let Some(handle) = seen.filter(|_| near) {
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
