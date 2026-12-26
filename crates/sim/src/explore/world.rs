mod floors;
mod stairs;
pub use floors::Floor;
pub use stairs::{STAIRS_REACH, Stair};

use super::area::{Area, Cell, EntityId, Pos, Terrain, UNITS_PER_TILE};
use super::chest::Standing;
use super::dungeon::FloorLaws;
use super::ecs::Individuals;
use super::identity::{Control, PersistentId};
use super::knowledge::{BuildingView, EntityView, Knowledge, LandView};
use super::motion::turn::{self, Angle, Heading, Turning};
use super::motion::{
    self, BODY_RADIUS_UNITS, Collision, Exact, MOVE_FULL, MoveIntent, Velocity, WALK_DENOMINATOR,
    shown, whole,
};
use super::spatial::{Plane, within};
use super::surface::{OldBank, RegionError, SurfaceTuning};
use super::time::{self, CalendarTime, Clock, TimeScale};
use super::travel::{PLAN_RADIUS_UNITS, Route, sweep_clear};
use goccha_definitions::{content::Content, resident::Placement};
use std::sync::Arc;

/// Walking speed at full intent.
pub const WALK_MILLIMETRES_PER_SECOND: i64 = SurfaceTuning::STANDARD.walk_mm_per_second;

/// How fast anyone gets past somebody where there is no room beside them, of their own speed.
const SQUEEZE_PERMILLE: i64 = 500;

/// Everything a client can ask of the world. Applied between ticks.
/// Aimed throws will join as a further variant.
///
/// A held direction and a destination never both steer: `MoveTo` drops the
/// held direction, a non-zero `SetMove` drops the destination, a zero
/// `SetMove` leaves a destination alone, and `Stop` drops both.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Command {
    Attack(super::ObservedId),
    UseStairs,
    PickUp(super::ObservedId),
    /// Into that cell of the bag (column, row) or onto the stack there, and
    /// nowhere else.
    PickUpTo(super::ObservedId, u8, u8),
    /// A closed chest within reach. It stays open.
    Open(super::ObservedId),
    SetMove(MoveIntent),
    /// Travel to a point, planning over what the character knows: unknown
    /// land is taken as walkable and the plan changes as land is seen.
    /// Known obstructions and outside clicks select the nearest reachable
    /// known centre. New discoveries can improve this stop or spoil a route.
    /// On static land each tile is discovered once, so an uninterrupted
    /// order uses at most one plan per tile plus the initial plan.
    MoveTo(Pos),
    Stop,
    /// Goes low, slow and so quiet, until told to stand up. Nothing else changes it but a fall.
    Crouch(bool),
    SetPaused(bool),
    /// Simulated per real time as num/den; see [`TimeScale::new`].
    SetTimeScale {
        num: u32,
        den: u32,
    },
}

/// Why a command was refused. A refused command changes nothing.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Rejected {
    Fallen,
    Busy,
    Unavailable,
    OutOfReach,
    NoStairs,
    Pickup(super::PickupRefusal),
    TimeScaleOutOfRange,
    /// What the character knows already shows no way there.
    Unreachable,
}

/// Something the character perceived happening during a tick.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Event {
    Combat {
        tick: u64,
        observed_id: u32,
        cue: super::Cue,
        /// The look of the weapon a swing was made with, empty for a bare or broken one: the blow
        /// may break it, and then no row tells of it any more. None with every other cue.
        weapon: Option<String>,
        /// How much of the blow came through to the body, in hundredths of it: 0 where it was
        /// stopped whole. None with every cue but a block.
        through: Option<u8>,
        /// With a block the outermost thing that the blow met, and with a hurt the outside of the
        /// body it came through to. None with every other cue.
        outside: Option<super::Outside>,
    },
    /// Something a creature wore fell where the observer sees it, once, at
    /// the moment it dropped. Never repeated on return, rebuild or reload.
    /// `observed_id` is the item's floor row. `source_observed_id` is the
    /// combatant row it fell from, only if the observer saw that body fall.
    LootDropped {
        tick: u64,
        observed_id: u32,
        source_observed_id: Option<u32>,
    },
    /// The character stepped onto the cell of a noticed place.
    Arrived { entity: EntityId, tick: u64 },
    /// The character stopped at the end of a `MoveTo`.
    Reached { position: Pos, tick: u64 },
    /// What the character learned shows no way to the destination; the
    /// destination is dropped.
    Unreachable { tick: u64 },
    /// A blow left something the traveller has on worn, or broken: once each time it comes to
    /// that, never on reload. `observed_id` is its row in the bag, which tells the rest.
    GearWorn {
        tick: u64,
        observed_id: super::ObservedId,
        condition: super::Condition,
    },
    /// The traveller's own hunger tier changed during this tick, by time
    /// or by walking. Once per change, from the body itself, so a rebuild
    /// or reload never repeats it. A change by eating shows in the next
    /// snapshot and the bag action's result.
    HungerTier {
        tick: u64,
        tier: goccha_vitals::Tier,
    },
    /// The controlled character walked across a stepped passage onto another floor.
    FloorChanged {
        tick: u64,
        from: Cell,
        to: Cell,
        towards: (i32, i32),
        shift: i32,
        down: bool,
    },
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PlayerView {
    pub position: Pos,
    /// Net motion after collision and travel over the last completed tick
    /// only. A partial final step counts, including on arrival. Between
    /// ticks the sample holds. Zero until the first tick after creation,
    /// and for as long as a pause lasts.
    pub velocity: Velocity,
    /// The motion it carries on with once told to stop, in a pause as well.
    pub momentum: Velocity,
    pub cell: Cell,
    /// Ground height under the player in 1/ELEVATION_UNITS_PER_STEP steps.
    pub elevation: i32,
    /// The way the body points.
    pub facing: MoveIntent,
    /// The way it was last sent or aimed a blow, and is turning to.
    pub bound: MoveIntent,
    /// The held direction from `SetMove`.
    pub intent: MoveIntent,
    pub crouched: bool,
    /// Original click of the active order, even when outside the area.
    pub requested_destination: Option<Pos>,
    /// Where the body will stop according to current knowledge.
    pub destination: Option<Pos>,
}

/// What the player character knows right now, apart from land, which is
/// read separately with [`World::land_since`]. Unknown entities are absent.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Observation {
    pub tick: u64,
    pub paused: bool,
    pub time_scale: TimeScale,
    pub player: PlayerView,
    /// Changes whenever any known land entry changes.
    pub land_revision: u64,
    /// Noticed entities ordered by id.
    pub entities: Vec<EntityView>,
}

/// How fast a crouched body goes, of what it does upright: as far as a careful step takes it 105
/// times a minute, which is how the owner would have it (#120). v1 went at 650 (`SNEAK_SPEED`).
const CROUCHED_PERMILLE: i64 = 200;

#[derive(Clone, Debug, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub(super) struct Motion {
    /// The exact position's part below one unit, in 1/WALK_DENOMINATOR
    /// units, each in 0..WALK_DENOMINATOR. Only changing planes resets it, so
    /// no order or stop can move the body.
    fraction: (i64, i64),
    /// What the body did in the last tick.
    pub(super) velocity: Velocity,
    /// What it set out to do in it: the same, unless something was in its way. Nothing once it
    /// has arrived.
    pub(super) pace: Velocity,
    intent: MoveIntent,
    /// The way it was last sent, or aimed a blow. It turns there, and goes on turning once it
    /// has no order.
    toward: MoveIntent,
    heading: Heading,
    /// How it carries itself, standing or going.
    pub(super) crouched: bool,
    travel: Option<Travel>,
}

impl Motion {
    /// In another place, at rest, and as low as it went there.
    pub(super) fn reset(&mut self) {
        *self = Self {
            crouched: self.crouched,
            ..Self::new(self.facing())
        };
    }

    /// Of the speed it would go at upright.
    fn slowed(&self, speed: i64) -> i64 {
        if self.crouched {
            speed * CROUCHED_PERMILLE / 1000
        } else {
            speed
        }
    }

    pub(super) fn has_travel(&self) -> bool {
        self.travel.is_some()
    }

    pub(super) fn clear_travel(&mut self) {
        self.travel = None;
    }

    /// Where a body now at `at` was before the last tick moved it.
    pub(super) fn before(&self, at: Pos) -> Pos {
        let (x, y) = whole(at);
        let x = x + self.fraction.0 - self.velocity.x;
        shown((x, y + self.fraction.1 - self.velocity.y))
    }

    /// Go this way, or stand still. A body has a direction or a route, never both: these two
    /// are the only ones that give it either.
    pub(in crate::explore) fn steer(&mut self, intent: MoveIntent) {
        self.travel = None;
        self.intent = intent;
    }

    /// The way it points.
    pub(super) fn facing(&self) -> MoveIntent {
        if self.heading.yaw == self.aim() {
            self.toward
        } else {
            self.heading.yaw.intent()
        }
    }

    fn aim(&self) -> Angle {
        Angle::of((self.toward.x().into(), self.toward.y().into())).unwrap_or(self.heading.yaw)
    }

    /// Points this way from now on, for one who is put somewhere.
    pub(super) fn face(&mut self, way: MoveIntent) {
        self.toward = way;
        self.heading = Heading::at_rest(self.aim());
    }

    /// Turns this way from now on, at once if it has no turning of its own.
    pub(super) fn turn_to(&mut self, way: MoveIntent, turning: Option<Turning>) {
        self.toward = way;
        if turning.is_none() {
            self.face(way);
        }
    }

    /// In how many ticks it points where it was last sent.
    pub(super) fn ticks_to_turn(&self, turning: Option<Turning>) -> u64 {
        self.heading.ticks_to(self.aim(), turning)
    }

    fn follow(&mut self, travel: Option<Travel>) {
        self.intent = MoveIntent::STOP;
        self.travel = travel;
    }

    pub(super) fn new(facing: MoveIntent) -> Self {
        let mut motion = Self {
            fraction: (0, 0),
            velocity: Velocity::default(),
            pace: Velocity::default(),
            intent: MoveIntent::STOP,
            toward: facing,
            heading: Heading::default(),
            crouched: false,
            travel: None,
        };
        motion.face(facing);
        motion
    }

    fn gone(&self) -> motion::Gone {
        if self.pace == Velocity::default() {
            return motion::Gone::default();
        }
        motion::Gone::new(
            (self.pace.x, self.pace.y),
            (self.velocity.x, self.velocity.y),
        )
    }

    /// With no order to go. Whom something moves for a tick at a time has none left after it.
    pub(super) fn unled(&self) -> bool {
        self.intent == MoveIntent::STOP && self.travel.is_none()
    }

    /// Nothing of how it went carries it on from here.
    pub(super) fn halt(&mut self) {
        self.pace = Velocity::default();
    }

    /// Stands still at once, unless it is told to go. Whether it was moving.
    pub(super) fn plant(&mut self) -> bool {
        let moving = self.velocity != Velocity::default();
        if self.unled() {
            self.velocity = Velocity::default();
            self.pace = Velocity::default();
        }
        moving && self.unled()
    }

    pub(super) fn exact(&self, at: Pos) -> Exact {
        let (x, y) = whole(at);
        (x + self.fraction.0, y + self.fraction.1)
    }

    pub(super) fn place(&mut self, at: Exact) -> Pos {
        self.fraction = (
            at.0.rem_euclid(WALK_DENOMINATOR),
            at.1.rem_euclid(WALK_DENOMINATOR),
        );
        shown(at)
    }
}

/// Borrow only the controlled character and the inputs needed for one tick.
/// The movement and routing rules never see the storage or its handles.
struct Step<'a> {
    position: &'a mut Pos,
    motion: &'a mut Motion,
    knowledge: &'a mut Knowledge,
    area: &'a Area,
    /// Its own, and with where each of the others is, theirs.
    radius: i32,
    others: &'a combat::Others,
    chests: &'a Standing,
    haunt: Option<Haunt>,
    walk_numerator: i64,
    /// By how much its speed changes in a tick, in subunits. `None` for a body that sets out,
    /// turns and stops at once, however fast it goes.
    rate: Option<u128>,
    /// `None` for a body that points at once where it wants to go.
    turning: Option<Turning>,
    /// Whether it turns to where it goes. In a blow of its own it does not.
    turns: bool,
    /// Whether it goes after somebody.
    pursues: bool,
    tick: u64,
    #[cfg(test)]
    plans: &'a mut u64,
}

impl Step<'_> {
    fn exact(&self) -> Exact {
        let (x, y) = whole(*self.position);
        (x + self.motion.fraction.0, y + self.motion.fraction.1)
    }

    fn place(&mut self, at: Exact) {
        *self.position = shown(at);
        self.motion.fraction = (
            at.0.rem_euclid(WALK_DENOMINATOR),
            at.1.rem_euclid(WALK_DENOMINATOR),
        );
    }
}

#[derive(Clone, Debug, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
struct Travel {
    destination: Pos,
    route: Route,
    /// It still runs the other way. It comes to rest first and plans anew from there.
    turning: bool,
}

/// How one tick of travel went.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Progress {
    Going,
    Reached,
    /// A step did not fit.
    Stalled,
    /// Going round somebody took it off the way it had planned.
    Strayed,
}

#[derive(Clone, PartialEq, Eq)]
pub struct World {
    seed: u64,
    tuning: SurfaceTuning,
    area: Area,
    clock: Clock,
    tick: u64,
    /// The minute of day 1 at tick 0, below 0 where the world began on the day before its
    /// traveller came. Only the caravan goes by the time of day it gives: the
    /// other rules count ticks.
    start_minute: i32,
    /// The tick at which the traveller came.
    arrived: u64,
    individuals: Individuals,
    control: Control,
    /// None for a world that is no journey.
    unvisited: Option<Arc<first_visit::Unvisited>>,
    /// How many times a route was planned.
    #[cfg(test)]
    pub(crate) plans: u64,
}

// World is public. Keep runtime diagnostics independent of hidden individuals,
// their IDs and the selected character. Clients observe through observe().
impl std::fmt::Debug for World {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("World")
            .field("seed", &self.seed)
            .field("tick", &self.tick)
            .field("clock", &self.clock)
            .finish_non_exhaustive()
    }
}

impl World {
    /// `seed` is kept for rules that will draw randomness; the current
    /// rules are fully determined by the area and the inputs.
    pub fn new(area: Area, seed: u64) -> Self {
        Self::from_surface(area, seed, SurfaceTuning::STANDARD)
    }

    /// Use the same walking and perception rules on a supplied area.
    pub fn with_tuning(area: Area, seed: u64, tuning: SurfaceTuning) -> Result<Self, RegionError> {
        tuning.validate_motion()?;
        Ok(Self::from_surface(area, seed, tuning))
    }

    /// The same with a traveller who sets out, turns and stops at once, as everyone else does:
    /// for what is not about that.
    #[cfg(test)]
    pub(super) fn at_once(mut self) -> Self {
        self.tuning.ramp_milliseconds = 0;
        self
    }

    /// The same with a traveller who notices nothing from further off than everyone else: for what
    /// is about the loss of sight and not about how far it goes.
    #[cfg(test)]
    pub(super) fn near_sighted(mut self) -> Self {
        let (me, area, tick) = (self.control.0, &self.area, self.tick);
        let mut knowledge = Knowledge::new(area, self.tuning);
        self.individuals.move_character(me, |at, _, known| {
            knowledge.perceive(area, at.cell(), tick);
            *known = knowledge;
        });
        self.individuals.remember(me, Default::default());
        self.refresh_objects();
        self
    }

    pub(super) fn from_surface(area: Area, seed: u64, tuning: SurfaceTuning) -> Self {
        Self::with_floors(area, seed, tuning, &FloorLaws::built_in(), None)
    }

    /// A new world on a generated surface, its floors dug by `laws`. Without `content` nobody
    /// lives there and nothing lies about.
    pub(super) fn with_floors(
        area: Area,
        seed: u64,
        tuning: SurfaceTuning,
        laws: &FloorLaws,
        content: Option<&Content>,
    ) -> Self {
        let mut world = Self::above_ground(area, seed, tuning, laws, None, content);
        if let Some(content) = content {
            let catalog = super::content::catalog(content);
            super::dungeon::populate(&mut world.individuals, &world.area, &catalog);
        }
        world.refresh_objects();
        world
    }

    /// The same without what lies on those floors, and with caves about as far apart as `spacing`.
    fn above_ground(
        area: Area,
        seed: u64,
        tuning: SurfaceTuning,
        laws: &FloorLaws,
        spacing: Option<i32>,
        content: Option<&Content>,
    ) -> Self {
        let mut world = Self::empty_surface(area, seed, tuning, laws, spacing);
        if let Some(content) = content {
            let (locals, ties): (std::collections::BTreeMap<_, _>, Vec<_>) =
                super::residents::settle(&world.area, content.shopkeeper())
                    .into_iter()
                    .map(|(k, (at, r, t))| ((k, (at, r)), t))
                    .unzip();
            super::step::populate(
                &mut world.individuals,
                &world.area,
                tuning,
                super::items::initial(&world.area, &super::content::catalog(content)),
                locals,
            );
            for (id, t) in world.individuals.residents().into_iter().zip(ties) {
                world.individuals.set_ties(id, t);
            }
        }
        world
    }

    fn empty_surface(
        mut area: Area,
        seed: u64,
        tuning: SurfaceTuning,
        laws: &FloorLaws,
        spacing: Option<i32>,
    ) -> Self {
        super::dungeon::excavate(&mut area, seed, laws);
        area.trace();
        if let Some(spacing) = spacing {
            // Last, for the caves keep off everything else and nothing asks where they are.
            super::surface::mouths::open(&mut area, seed, spacing);
        }
        let mut knowledge = Knowledge::of_traveller(&area, tuning);
        knowledge.perceive(&area, area.start(), 0);
        let mut individuals = Individuals::default();
        let motion = first_motion(&area);
        let [((), id)] =
            individuals.spawn_characters([((), area.start().center(), motion, knowledge)]);
        Self {
            seed,
            tuning,
            individuals,
            control: Control(id),
            area,
            clock: Clock::new(),
            tick: 0,
            start_minute: 0,
            arrived: 0,
            unvisited: None,
            #[cfg(test)]
            plans: 0,
        }
    }

    /// Create a hand-made world. Each TSV row of `items` contains a domain-local
    /// u32 key, x and y in Pos units, name and weight in grams. Empty inputs
    /// preserve the original world.
    pub fn from_definitions(
        area: Area,
        seed: u64,
        items: &str,
        residents: &[Placement],
    ) -> Result<Self, super::DefinitionError> {
        Self::from_definitions_with_tuning(area, seed, SurfaceTuning::STANDARD, items, residents)
    }

    pub(crate) fn from_definitions_with_tuning(
        area: Area,
        seed: u64,
        tuning: SurfaceTuning,
        items: &str,
        residents: &[Placement],
    ) -> Result<Self, super::DefinitionError> {
        let mut world = Self::empty_surface(area, seed, tuning, &FloorLaws::built_in(), None);
        super::step::definitions(
            &mut world.individuals,
            &world.area,
            tuning,
            items,
            residents,
        )?;
        world.refresh_objects();
        Ok(world)
    }

    fn pickup_plan(
        &self,
        id: super::ObservedId,
        at: Option<(u8, u8)>,
    ) -> Result<super::step::PickupPlan, super::PickupRefusal> {
        super::step::pickup(
            &self.individuals,
            self.control.0,
            id,
            at,
            goccha_items::plan,
        )
    }

    pub fn query(&self, query: super::Query) -> Result<(), Rejected> {
        if self.fallen() {
            return Err(Rejected::Fallen);
        }
        match query {
            super::Query::Attack(id) => self.attack_plan(id).map(|_| ()),
            super::Query::UseStairs => self.passage().map(|_| ()),
            super::Query::PickUp(id) => self
                .pickup_plan(id, None)
                .map(|_| ())
                .map_err(Rejected::Pickup),
            super::Query::Carry(id) => {
                super::step::carries(&self.individuals, self.control.0, id, goccha_items::plan)
                    .map_err(Rejected::Pickup)
            }
            super::Query::Open(id) => self.individuals.openable(self.control.0, id).map(|_| ()),
        }
    }

    /// A hand-made world whose first tick is at this time of day.
    #[cfg(test)]
    pub(super) fn opening_at(mut self, hour: u8, minute: u8) -> Self {
        self.start_minute = i32::from(hour) * 60 + i32::from(minute);
        self
    }

    /// The date and time of day now, shared by every floor.
    pub fn calendar(&self) -> CalendarTime {
        CalendarTime::at(self.start_minute, self.tick)
    }

    pub fn seed(&self) -> u64 {
        self.seed
    }

    /// Applies a command between ticks. A rejected command changes neither
    /// the world nor its time.
    pub fn apply(&mut self, command: Command) -> Result<(), Rejected> {
        if !matches!(
            command,
            Command::SetPaused(_) | Command::SetTimeScale { .. }
        ) && self.fallen()
        {
            return Err(Rejected::Fallen);
        }
        let chests = self.individuals.standing(self.control.0);
        let area = self
            .individuals
            .plane(self.control.0)
            .area(&self.area)
            .expect("live plane");
        let (position, motion, knowledge) = self.individuals.character_mut(self.control.0);
        match command {
            Command::Attack(id) => self.attack(id)?,
            Command::UseStairs => {
                self.use_stairs()?;
                self.disengage(self.control.0);
            }
            Command::PickUp(id) => {
                let transfer = self.pickup_plan(id, None).map_err(Rejected::Pickup)?;
                self.commit_pickup(transfer);
            }
            Command::PickUpTo(id, x, y) => {
                let transfer = self.pickup_plan(id, Some((x, y)));
                self.commit_pickup(transfer.map_err(Rejected::Pickup)?);
            }
            Command::Open(id) => {
                let chest = self.individuals.openable(self.control.0, id)?;
                self.individuals.open(chest);
                self.refresh_objects();
            }
            Command::SetMove(intent) => {
                // Letting go of the keys does not end a walk to a place.
                if intent != MoveIntent::STOP || motion.travel.is_none() {
                    motion.steer(intent);
                }
            }
            Command::MoveTo(destination) => {
                let route = plan(area, *position, knowledge, &chests, destination)
                    .ok_or(Rejected::Unreachable)?;
                #[cfg(test)]
                {
                    self.plans += 1;
                }
                let (from, to) = (motion::whole(*position), motion::whole(route.heading()));
                let way = (to.0 - from.0, to.1 - from.1);
                motion.follow(Some(Travel {
                    destination,
                    route,
                    turning: motion::turn(motion.gone().momentum(), way).0 < 0,
                }));
            }
            Command::Stop => motion.steer(MoveIntent::STOP),
            Command::Crouch(low) => motion.crouched = low,
            Command::SetPaused(paused) => {
                self.clock.paused = paused;
                if paused {
                    self.refresh_objects();
                }
            }
            Command::SetTimeScale { num, den } => {
                let scale = TimeScale::new(num, den).ok_or(Rejected::TimeScaleOutOfRange)?;
                self.clock.set_scale(scale);
            }
        }
        Ok(())
    }

    /// Feeds real elapsed time and runs the ticks it completes, at most
    /// `MAX_TICKS_PER_ADVANCE`. While paused this changes nothing, nor once a
    /// fallen traveller has come to lie: only [`World::rescue`] goes on from there.
    pub fn advance(&mut self, real_micros: u64) -> Vec<Event> {
        let mut events = Vec::new();
        for _ in 0..self.clock.advance(real_micros) {
            if self.at_rest() {
                break;
            }
            self.elapse(&mut events);
        }
        events
    }

    /// One tick for everyone. A body has one turn: whom the traveller controls has theirs, whoever
    /// has a day of their own has it with the residents, and the rest go where their drive sends
    /// them.
    fn elapse(&mut self, events: &mut Vec<Event>) {
        self.tick += 1;
        let tier = self.own_hunger_tier();
        let chase = self.chase();
        self.pursue(&chase);
        let walk = self.tuning.walk_mm_per_second;
        let (before, had_travel) = self
            .individuals
            .read_character(self.control.0, |at, m, _| (at, m.has_travel()));
        self.advance_character(self.control.0, None, None, walk, &chase, events);
        let after = self
            .individuals
            .read_character(self.control.0, |at, _, _| at);
        self.step_across_passage(before, after, had_travel, events);
        // Before residents walk or anyone looks: pass on any duty vacant long enough.
        self.individuals.advance_duties(self.control.0, self.tick);
        self.advance_residents(&chase);
        self.advance_animals();
        self.individuals.draw_carts(&self.area);
        // Before anyone looks: a successor who has reached the shop dresses for it, and
        // caravans deliver; a save is made of what was seen last.
        self.individuals.dress_keepers();
        self.receive_caravan();
        let known = self.individuals.standing(self.control.0).known;
        let taken = self.refresh_objects();
        self.avoid_found(&known, &taken, events);
        self.resolve_combat(events);
        self.metabolise(events);
        if let Some(now) = self.own_hunger_tier()
            && tier != Some(now)
        {
            events.push(Event::HungerTier {
                tick: self.tick,
                tier: now,
            });
        }
    }

    fn advance_residents(&mut self, chase: &combat::Chase) {
        for id in self.individuals.residents() {
            let fallen = |f: combat::Fighter| !f.alive();
            if id == self.control.0
                || self.individuals.fighter(id).is_some_and(fallen)
                || self.pursued(id, chase)
            {
                continue;
            }
            // While something else sends them somewhere, their day has to wait.
            let sent = self
                .individuals
                .read_character(id, |_, motion, _| motion.intent != MoveIntent::STOP);
            let destination = if sent {
                self.individuals.resident_mut(id).1.interrupt();
                None
            } else {
                super::step::turn(&mut self.individuals, id, self.tick)
            };
            // A resident's arrivals and navigation failures are private.
            self.advance_character(
                id,
                destination,
                None,
                self.tuning.walk_mm_per_second,
                chase,
                &mut Vec::new(),
            );
        }
    }

    /// The caravan comes on the first tick of its hours, wherever the traveller is, and asleep
    /// or not.
    fn receive_caravan(&mut self) {
        if !self.tick.is_multiple_of(time::TICKS_PER_GAME_MINUTE) {
            return;
        }
        let now = self.calendar();
        if now.minute == 0 {
            self.individuals
                .receive_caravan(self.control.0, now.hour, self.tick);
        }
    }

    /// One turn of a body. A new `destination` is planned to over what it has seen, or over its
    /// haunt if it keeps to one.
    fn advance_character(
        &mut self,
        id: PersistentId,
        destination: Option<Pos>,
        haunt: Option<Haunt>,
        speed_mm_per_second: i64,
        chase: &combat::Chase,
        events: &mut Vec<Event>,
    ) {
        let mut speed_mm_per_second = self.individuals.speed_drawing(id, speed_mm_per_second);
        let fighter = self.individuals.fighter(id);
        let radius = fighter
            .as_ref()
            .map_or(BODY_RADIUS_UNITS, |f| f.walk_radius());
        // One who charges is at its full speed at once.
        let charges = fighter.as_ref().is_some_and(|f| f.charges());
        let turns = !fighter.as_ref().is_some_and(|f| f.strikes());
        let turning = self.turning(id);
        // Nobody is in the way of who stays where they are.
        let stirs = destination.is_some()
            || self.individuals.read_character(id, |_, motion, _| {
                motion.intent != MoveIntent::STOP
                    || motion.travel.is_some()
                    || motion.pace != Velocity::default()
            });
        let others = fighter
            .filter(|_| stirs)
            .map_or_else(Default::default, |me| self.others_near(id, &me, chase));
        let chests = self.individuals.standing(id);
        let area = self
            .individuals
            .plane(id)
            .area(&self.area)
            .expect("live plane");
        let full = speed_mm_per_second.unsigned_abs() * UNITS_PER_TILE as u64;
        let full = u128::from(full) * MOVE_FULL as u128;
        // The weight of a body is felt where it takes time to turn it too.
        let ramp = self.tuning.ramp_milliseconds as u128 * u128::from(time::TICKS_PER_SECOND);
        let rate = turning.filter(|_| !charges).map(|_| full * 1000 / ramp);
        let at = self.individuals.read_character(id, |at, _, _| at);
        if motion::squeezes(radius, at, &others.crowd) {
            speed_mm_per_second = speed_mm_per_second * SQUEEZE_PERMILLE / 1000;
        }
        let walk_numerator = speed_mm_per_second * i64::from(UNITS_PER_TILE);
        let mut moved = false;
        self.individuals
            .move_character(id, |position, motion, knowledge| {
                if let Some(goal) = destination {
                    let route = match haunt {
                        Some(haunt) => haunt.plan(area, *position, &chests, goal),
                        None => plan(area, *position, knowledge, &chests, goal),
                    };
                    motion.follow(route.map(|route| Travel {
                        destination: goal,
                        route,
                        turning: false,
                    }));
                }
                let walk_numerator = motion.slowed(walk_numerator);
                Step {
                    position,
                    motion,
                    knowledge,
                    area,
                    radius,
                    others: &others,
                    chests: &chests,
                    haunt,
                    walk_numerator,
                    rate,
                    turning,
                    turns,
                    pursues: chase.pursues(id),
                    tick: self.tick,
                    #[cfg(test)]
                    plans: &mut self.plans,
                }
                .run(events);
                moved = motion.velocity != Velocity::default();
            });
        self.meter_walk(id);
        if moved {
            self.tread(id);
        }
    }

    /// How a body turns, `None` for one that does it at once, as all do in a world without ramp.
    fn turning(&self, id: PersistentId) -> Option<Turning> {
        let own = if id == self.control.0 {
            Some(self.tuning.turning())
        } else {
            self.individuals.fighter(id)?.turning()
        };
        own.filter(|_| self.tuning.ramp_milliseconds > 0)
    }

    /// A chest or a thing seen for the first time may stand on the way of the order. Land
    /// is discovered while walking; objects are only seen once all have moved.
    fn avoid_found(
        &mut self,
        known: &[Cell],
        taken: &[(PersistentId, Cell)],
        events: &mut Vec<Event>,
    ) {
        let chests = self.individuals.standing(self.control.0);
        let things = taken.iter().filter(|(id, _)| *id == self.control.0);
        let found = chests.known.iter().filter(|cell| !known.contains(cell));
        let mut found = found.chain(things.map(|(_, cell)| cell));
        let plane = self.individuals.plane(self.control.0);
        let area = plane.area(&self.area).expect("live plane");
        let (&position, motion, knowledge) = self.individuals.character_mut(self.control.0);
        let Some(travel) = &mut motion.travel else {
            return;
        };
        if !found.any(|&cell| travel.route.spoiled_by(position, cell)) {
            return;
        }
        #[cfg(test)]
        {
            self.plans += 1;
        }
        match plan(area, position, knowledge, &chests, travel.destination) {
            Some(route) => travel.route = route,
            None => {
                motion.travel = None;
                events.push(Event::Unreachable { tick: self.tick });
            }
        }
    }

    fn refresh_objects(&mut self) -> Vec<(PersistentId, Cell)> {
        self.individuals.perceive_objects(&self.area, self.tick)
    }

    fn commit_pickup(&mut self, transfer: super::step::PickupPlan) {
        self.individuals.commit(transfer);
        self.refresh_objects();
    }

    /// Observer-local dynamic objects and inventory at the current tick.
    pub fn objects(&self) -> super::Objects {
        let mut objects =
            super::step::observe(&self.individuals, self.control.0, self.tick, self.seed);
        objects.combatants = self.combatants();
        objects
    }

    /// As near as everything is noticed, whatever its size, and told in full, as a position length.
    /// Further off a sighting is of a body alone: it has no name.
    pub fn near_sight(&self) -> i32 {
        self.individuals
            .read_character(self.control.0, |_, _, knowledge| knowledge.sight_units())
    }

    /// The things that stay which the character has found on this floor, in the order they were
    /// found, but for those up to `last`.
    pub fn things_after(&self, last: Option<super::ObservedId>) -> Vec<super::ThingView> {
        self.individuals.things_found(self.control.0, last)
    }

    pub fn observe(&self) -> Observation {
        self.individuals
            .read_character(self.control.0, |position, motion, knowledge| Observation {
                tick: self.tick,
                paused: self.clock.paused,
                time_scale: self.clock.scale(),
                player: PlayerView {
                    position,
                    velocity: if self.clock.paused {
                        Velocity::default()
                    } else {
                        motion.velocity
                    },
                    momentum: {
                        let (x, y) = motion.gone().momentum();
                        Velocity { x, y }
                    },
                    cell: position.cell(),
                    elevation: self
                        .current_area()
                        .elevation(position)
                        .expect("the player stays inside the area"),
                    facing: motion.facing(),
                    bound: motion.toward,
                    intent: motion.intent,
                    crouched: motion.crouched,
                    requested_destination: motion.travel.as_ref().map(|t| t.destination),
                    destination: motion.travel.as_ref().map(|t| t.route.goal),
                },
                land_revision: knowledge.revision(),
                entities: knowledge.entities(),
            })
    }

    /// Width and height in cells.
    pub fn area_size(&self) -> Cell {
        let area = self.current_area();
        Cell::new(area.width(), area.height())
    }

    /// Public terrain clipped to the area. Empty intersections and requests
    /// with either side outside 1..=[`Terrain::MAX_SIDE`] return `None`. The
    /// surface lies open to view; any other floor tells only what
    /// [`Self::land_since`] has told, as v1's unexplored tiles did.
    pub fn terrain(&self, origin: Cell, size: Cell) -> Option<Terrain> {
        self.floor_terrain(self.floor(), origin, size)
    }

    /// The banks of old roads and houses whose shadows the controlled character sees now, where
    /// they stand. Out of sight, below ground and once the sun is up there are none: nobody
    /// remembers what they saw of them.
    pub fn old_ground(&self) -> Vec<OldBank> {
        let id = self.control.0;
        if self.individuals.plane(id) != Plane::default() {
            return Vec::new();
        }
        let eye = self.individuals.read_character(id, |at, _, _| at.cell());
        self.area.old().seen(&self.area, eye, self.calendar())
    }

    /// The controlled character's last observation of one cell, if ever seen.
    pub fn land_at(&self, cell: Cell) -> Option<LandView> {
        self.individuals
            .read_character(self.control.0, |_, _, knowledge| knowledge.land_at(cell))
    }

    /// Whether the controlled character has ever seen `cell` close by, not only from afar.
    pub fn land_is_near(&self, cell: Cell) -> bool {
        self.individuals
            .read_character(self.control.0, |_, _, knowledge| {
                knowledge.land_is_near(cell)
            })
    }

    /// Known cells of this floor only ever noticed from afar, in row-major order.
    pub fn land_afar(&self) -> Vec<Cell> {
        self.individuals
            .read_character(self.control.0, |_, _, knowledge| knowledge.land_afar())
    }

    /// Known land entries that changed after land revision `since`; pass 0
    /// for everything known.
    pub fn land_since(&self, since: u64) -> Vec<LandView> {
        self.individuals
            .read_character(self.control.0, |_, _, knowledge| {
                knowledge.land_since(since)
            })
    }

    /// The buildings seen that are new to whoever asks, or not as they were, since land revision
    /// `since`; pass 0 for all of them.
    pub fn buildings_since(&self, since: u64) -> Vec<BuildingView> {
        let area = self.current_area();
        self.individuals
            .read_character(self.control.0, |_, _, knowledge| {
                knowledge.buildings_since(area, since)
            })
    }

    // Route order is not exposed to clients. Only equivalence tests need
    // the actual cell sequence selected by a successful MoveTo.
    #[cfg(test)]
    pub(super) fn planned_cells(&self) -> Vec<Cell> {
        self.individuals.read_character(self.control.0, |_, m, _| {
            m.travel.as_ref().expect("active order").route.cells.clone()
        })
    }

    /// The traveller stands there and has looked round.
    #[cfg(test)]
    pub(super) fn set_down(&mut self, at: Pos) {
        let (area, tick) = (&self.area, self.tick);
        self.individuals.move_character(self.control.0, |p, _, k| {
            *p = at;
            k.perceive(area, at.cell(), tick);
        });
        self.refresh_objects();
    }

    #[cfg(test)]
    pub(super) fn seed_walk(&mut self, cells: impl Iterator<Item = Cell>) {
        self.individuals
            .character_mut(self.control.0)
            .2
            .seed_walk(&self.area, cells);
    }

    #[cfg(test)]
    pub(crate) fn area(&self) -> &Area {
        &self.area
    }

    #[cfg(test)]
    pub(crate) fn surface_placed_cells(&self) -> Vec<Cell> {
        self.individuals.surface_placed_cells()
    }

    #[cfg(test)]
    pub(crate) fn area_mut(&mut self) -> &mut Area {
        self.individuals
            .character_mut(self.control.0)
            .2
            .invalidate_sight();
        self.individuals.alter();
        &mut self.area
    }
}

/// Standing, turned the way the start faces.
fn first_motion(area: &Area) -> Motion {
    Motion::new(MoveIntent::new(
        i64::from(area.facing.0 * MOVE_FULL),
        i64::from(area.facing.1 * MOVE_FULL),
    ))
}

/// Plans a route over what the character knows, chests it has not seen left out.
fn plan(
    area: &Area,
    position: Pos,
    knowledge: &Knowledge,
    chests: &Standing,
    destination: Pos,
) -> Option<Route> {
    let free = |cell: &Cell| !chests.known.contains(cell);
    Route::plan(
        knowledge.search_bounds(area),
        knowledge.stops().filter(free),
        |cell| free(&cell) && knowledge.walkable(area, cell),
        |cell| knowledge.known(area, cell),
        position,
        destination,
    )
}

/// The ground that somebody may look for a way over. They know all of it, chests and all, however
/// little of it they have looked at, and go nowhere else of their own accord.
#[derive(Clone, Copy, Debug)]
struct Haunt {
    /// The middle of it and how far it goes. None for all the ground there is.
    bound: Option<(Pos, i32)>,
    /// Where they stand, which counts even beyond the bound.
    stand: Cell,
}

impl Haunt {
    /// What they live on, for ways they choose to go.
    fn around(home: Pos, radius: i32, here: Pos) -> Self {
        Self {
            bound: Some((home, radius)),
            stand: here.cell(),
        }
    }

    /// For the way back, from wherever they got to on foot. A bound would cut off some of those
    /// places, and whoever stood there would never come home.
    fn homeward(here: Pos) -> Self {
        Self {
            bound: None,
            stand: here.cell(),
        }
    }

    fn open(&self, area: &Area, chests: &Standing, cell: Cell) -> bool {
        let inside = |(home, radius)| within(home, cell.center(), radius);
        (cell == self.stand || self.bound.is_none_or(inside))
            && area.walkable(cell)
            && !chests.stops(cell)
    }

    /// To the very spot, or not at all.
    fn plan(
        &self,
        area: &Area,
        position: Pos,
        chests: &Standing,
        destination: Pos,
    ) -> Option<Route> {
        let last = Cell::new(area.width() - 1, area.height() - 1);
        let bounds = match self.bound {
            Some((home, radius)) => {
                let (home, here, far) = (home.cell(), self.stand, radius / UNITS_PER_TILE + 1);
                let low = |home: i32, here: i32| (home - far).min(here).max(0);
                let high = |home: i32, here: i32, last: i32| (home + far).max(here).min(last);
                (
                    Cell::new(low(home.x, here.x), low(home.y, here.y)),
                    Cell::new(high(home.x, here.x, last.x), high(home.y, here.y, last.y)),
                )
            }
            None => (Cell::new(0, 0), last),
        };
        let open = |cell| self.open(area, chests, cell);
        let known = |cell| area.contains(cell);
        let route = Route::plan(
            bounds,
            std::iter::empty(),
            open,
            known,
            position,
            destination,
        );
        route.filter(|route| route.goal == destination)
    }
}

impl Step<'_> {
    /// Whether it may plan to walk there.
    fn passable(&self, cell: Cell) -> bool {
        if let Some(haunt) = self.haunt {
            return haunt.open(self.area, self.chests, cell);
        }
        self.knowledge.walkable(self.area, cell) && !self.chests.known.contains(&cell)
    }

    fn collision(&self) -> Collision<impl Fn(Cell) -> bool + '_> {
        Collision {
            radius: self.radius,
            walkable: |cell| self.area.walkable(cell) && !self.chests.stops(cell),
        }
    }

    /// The way to go instead of `way` for not walking into those it gives way to, over ground it
    /// may plan on. `goal` is where `way` ends, if it does.
    fn beside(&self, way: Exact, goal: Option<Pos>) -> Option<Exact> {
        if self.others.crowd.is_empty() || way == (0, 0) {
            return None;
        }
        let ground = Collision {
            radius: PLAN_RADIUS_UNITS,
            walkable: |cell| self.passable(cell),
        };
        ground.beside(self.radius, &self.others.crowd, *self.position, way, goal)
    }

    /// Plans the current travel anew. When no route remains the travel
    /// ends and this returns false.
    fn replan(&mut self) -> bool {
        #[cfg(test)]
        {
            *self.plans += 1;
        }
        let Some(travel) = &self.motion.travel else {
            return false;
        };
        let (at, to) = (*self.position, travel.destination);
        let route = match self.haunt {
            Some(haunt) => haunt.plan(self.area, at, self.chests, to),
            None => plan(self.area, at, self.knowledge, self.chests, to),
        };
        match route {
            Some(route) => {
                if let Some(travel) = &mut self.motion.travel {
                    travel.route = route;
                }
                true
            }
            None => {
                self.motion.travel = None;
                false
            }
        }
    }

    fn run(&mut self, events: &mut Vec<Event>) {
        let before = *self.position;
        let from = self.exact();
        let progress = if self.motion.travel.as_ref().is_some_and(|t| !t.turning) {
            self.follow_route()
        } else {
            self.walk();
            Progress::Going
        };

        let to = self.exact();
        self.motion.velocity = Velocity {
            x: to.0 - from.0,
            y: to.1 - from.1,
        };

        let here = self.position.cell();
        let changes = self.knowledge.perceive(self.area, here, self.tick);
        if here != before.cell() {
            events.extend(
                self.knowledge
                    .entities()
                    .iter()
                    .filter(|e| e.visible && e.cell == here)
                    .map(|e| Event::Arrived {
                        entity: e.id,
                        tick: self.tick,
                    }),
            );
        }
        if let Some(travel) = &mut self.motion.travel
            && travel.turning
        {
            travel.turning = self.motion.velocity != Velocity::default();
            if !travel.turning && !self.replan() {
                events.push(Event::Unreachable { tick: self.tick });
            }
            return;
        }
        let Some(travel) = &self.motion.travel else {
            return;
        };
        let position = *self.position;
        let spoiled = changes
            .blocked
            .iter()
            .any(|&cell| travel.route.spoiled_by(position, cell));
        let improve = (changes.reopened && travel.route.goal != travel.destination)
            || changes.discovered_open.iter().any(|&cell| {
                travel
                    .route
                    .reconsider(travel.destination, cell, |c| self.passable(c))
            });
        // Perception precedes arrival: a tree removed on the last step
        // may restore the click instead of ending at the old replacement.
        // Nothing it sees of its haunt is new to its owner.
        if self.haunt.is_none() && (spoiled || improve) {
            if !self.replan() {
                events.push(Event::Unreachable { tick: self.tick });
                return;
            }
        } else if progress == Progress::Stalled || progress == Progress::Strayed && !self.replan() {
            self.motion.travel = None;
            events.push(Event::Unreachable { tick: self.tick });
            return;
        }
        if progress == Progress::Reached
            && self
                .motion
                .travel
                .as_ref()
                .is_some_and(|t| t.route.goal == position)
        {
            self.motion.travel = None;
            // The goal ends the motion as well, however short the way to it was.
            self.motion.pace = Velocity::default();
            events.push(Event::Reached {
                position,
                tick: self.tick,
            });
        }
    }

    fn full(&self) -> u128 {
        (i64::from(MOVE_FULL) * self.walk_numerator) as u128
    }

    /// One tick of turning to where it was sent. How far that still is from where it points: none
    /// for one in a blow, who does not turn to where it goes.
    fn turn(&mut self) -> i64 {
        let aim = self.motion.aim();
        self.motion.heading = self.motion.heading.turned(aim, self.turning);
        if self.turns {
            self.motion.heading.yaw.to(aim)
        } else {
            0
        }
    }

    /// One tick of held movement, or of coming to rest: `MOVE_FULL` intent
    /// covers walking speed, for a body that points where it goes.
    fn walk(&mut self) {
        let wanted = (
            i64::from(self.motion.intent.x()) * self.walk_numerator,
            i64::from(self.motion.intent.y()) * self.walk_numerator,
        );
        let beside = self.beside(wanted, None);
        let wanted = beside.map_or(wanted, |way| {
            motion::towards((0, 0), way, motion::length_up(wanted.0, wanted.1)).0
        });
        let way = match (&self.motion.travel, beside) {
            // On its way to rest it already turns to the route it takes from there.
            (Some(travel), _) => {
                let (from, next) = (*self.position, travel.route.heading());
                MoveIntent::new((next.x - from.x).into(), (next.y - from.y).into())
            }
            // Only one that takes its time to turn has to come round to the way round somebody. Any
            // other looks where it wants to go, as that way comes and goes from tick to tick, and
            // whoever is after somebody keeps their eyes on them.
            (None, Some(way)) if self.turning.is_some() && !self.pursues => {
                MoveIntent::new(way.0, way.1)
            }
            (None, _) => self.motion.intent,
        };
        if self.turns && way != MoveIntent::STOP {
            self.motion.turn_to(way, self.turning);
        }
        let off = self.turn();
        let wanted = if off == 0 {
            wanted
        } else {
            let part = turn::share(motion::length_up(wanted.0, wanted.1), off);
            motion::towards((0, 0), wanted, part).0
        };
        let by = self
            .rate
            .map_or(wanted, |rate| self.motion.gone().steered(wanted, rate));
        self.motion.pace = Velocity { x: by.0, y: by.1 };
        let from = self.exact();
        let to = self.collision().walk(from, by);
        let to = self.collision().past(&self.others.held, from, to);
        self.place(to);
    }

    /// One tick of travel along the route: up to walking speed, straight from
    /// point to point, as many points as the tick's distance reaches. What is
    /// left beyond the next point is taken as the crow flies.
    fn follow_route(&mut self) -> Progress {
        let Some(mut travel) = self.motion.travel.take() else {
            return Progress::Going;
        };
        let heading = travel.route.heading();
        let (from, next) = (self.exact(), whole(heading));
        let way = (next.0 - from.0, next.1 - from.1);
        let detour = self.beside(way, Some(heading)).filter(|&side| {
            let aim = Angle::of(side).unwrap_or(self.motion.heading.yaw);
            let off = if self.turns {
                self.motion.heading.turned(aim, self.turning).yaw.to(aim)
            } else {
                0
            };
            let step = self.route_step(&travel, way, side, off);
            let to = motion::towards(from, side, step).0;
            self.collision().clear(from, to)
        });
        let ahead = detour.unwrap_or(way);
        // Sent back the way it came, whether by a new order or round somebody, it comes to rest
        // first.
        if self.rate.is_some() && motion::turn(self.motion.gone().momentum(), ahead).0 < 0 {
            travel.turning = true;
            self.motion.travel = Some(travel);
            self.walk();
            return Progress::Going;
        }
        if self.turns && ahead != (0, 0) {
            self.motion
                .turn_to(MoveIntent::new(ahead.0, ahead.1), self.turning);
        }
        let off = self.turn();
        let step = self.route_step(&travel, way, ahead, off);
        let least = self.rate.map(|rate| {
            let (x, y) = self.motion.gone().momentum();
            motion::length_up(x, y).saturating_sub(rate)
        });
        let first = (way != (0, 0)).then_some(detour);
        let progress = self.travel_by(&mut travel, step, least, first);
        self.motion.travel = Some(travel);
        progress
    }

    fn route_step(&self, travel: &Travel, way: Exact, ahead: Exact, off: i64) -> u128 {
        self.rate.map_or(self.full(), |rate| {
            let gone = self.motion.gone();
            let goal = whole(travel.route.goal);
            let next = whole(travel.route.heading());
            let left = motion::length_up(way.0, way.1)
                + motion::length_up(goal.0 - next.0, goal.1 - next.1);
            let step = gone.braked(ahead, left, rate);
            // Sent another way as it runs, it slows down no harder than it can.
            let (x, y) = gone.momentum();
            let least = motion::length_up(x, y).saturating_sub(rate);
            let step = step.min(turn::share(self.full(), off).max(least));
            match self.slowed_at(&travel.route, way, rate) {
                Some(left) => step.min(gone.braked(ahead, left, rate)),
                None => step,
            }
        })
    }

    /// How far off it would come to rest if it slowed down from now on so as to pass the next
    /// corner of the route, `way` from here, no faster than it can go on from there: it points
    /// along this leg as it comes to the next one. None where that is no concern yet.
    fn slowed_at(&self, route: &Route, way: Exact, rate: u128) -> Option<u128> {
        let far = motion::length_up(way.0, way.1);
        let to_rest = |speed: u128| speed * speed / (2 * rate);
        if route.at_goal() || far > to_rest(self.full()) + self.full() {
            return None;
        }
        let (corner, next) = (route.heading(), route.after(|cell| self.passable(cell)));
        let on = (i64::from(next.x - corner.x), i64::from(next.y - corner.y));
        let off = Angle::of(way)?.to(Angle::of(on)?);
        Some(far + to_rest(turn::share(self.full(), off)))
    }

    /// Moves the body `distance` (in 1/WALK_DENOMINATOR units, the length
    /// rounded up of each straight piece) along the route.
    fn travel_by(
        &mut self,
        travel: &mut Travel,
        mut distance: u128,
        least: Option<u128>,
        mut first: Option<Option<Exact>>,
    ) -> Progress {
        let start = self.exact();
        loop {
            let done = self.exact();
            self.motion.pace = Velocity {
                x: done.0 - start.0,
                y: done.1 - start.1,
            };
            let heading = travel.route.heading();
            let from = self.exact();
            let (x, y) = whole(heading);
            let gap = (x - from.0, y - from.1);
            if gap == (0, 0) {
                if travel.route.at_goal() {
                    return Progress::Reached;
                }
                travel
                    .route
                    .advance(|cell| self.passable(cell), *self.position);
                continue;
            }
            if distance == 0 {
                return Progress::Going;
            }
            let round = match first.take() {
                Some(side) => side.map(|way| (way, motion::towards(from, way, distance).0)),
                None => self.beside(gap, Some(heading)).and_then(|way| {
                    let to = motion::towards(from, way, distance).0;
                    self.collision().clear(from, to).then_some((way, to))
                }),
            };
            if let Some((way, mut to)) = round {
                if self.turns {
                    self.motion
                        .turn_to(MoveIntent::new(way.0, way.1), self.turning);
                    if let Some(least) = least {
                        let off = self.motion.heading.yaw.to(self.motion.aim());
                        let limit = turn::share(self.full(), off).max(least);
                        let used = motion::length_up(from.0 - start.0, from.1 - start.1);
                        let left = limit.saturating_sub(used);
                        if left < distance {
                            to = motion::towards(from, way, left).0;
                        }
                    }
                }
                let kept = self.collision().past(&self.others.held, from, to);
                self.place(kept);
                self.motion.pace = Velocity {
                    x: to.0 - start.0,
                    y: to.1 - start.1,
                };
                let passable = |cell| self.passable(cell);
                let on = sweep_clear(passable, PLAN_RADIUS_UNITS, *self.position, heading);
                return if on {
                    Progress::Going
                } else {
                    Progress::Strayed
                };
            }
            if self.turns {
                self.motion
                    .turn_to(MoveIntent::new(gap.0, gap.1), self.turning);
            }
            let (to, used) = motion::towards(from, gap, distance);
            if !self.collision().clear(from, to) {
                // Legs are planned clear on knowledge, which is true
                // wherever the body can reach this tick, so this only
                // happens if a tile changed since it was last seen, or at
                // a chest that nothing has shown yet. The
                // body stays put; the tick then plans anew or ends the order.
                return Progress::Stalled;
            }
            // Somebody in the way is not on the map a route is planned over.
            // Going round keeps the order; a stand against a body ends it.
            let kept = self.collision().past(&self.others.held, from, to);
            self.place(kept);
            if kept != to {
                let tried = (to.0 - from.0, to.1 - from.1);
                self.motion.pace = Velocity {
                    x: tried.0,
                    y: tried.1,
                };
                let gained = motion::length_up(kept.0 - from.0, kept.1 - from.1);
                return if gained * 32 < used {
                    Progress::Stalled
                } else {
                    Progress::Going
                };
            }
            distance -= used;
        }
    }
}

#[cfg(test)]
mod control_tests {
    use super::*;
    use crate::explore::{TICK_MICROS, fixture};

    fn two_characters(reverse_requests: bool, other_key: u8) -> (World, Control) {
        let mut world = World::new(fixture::frontier(), 7);
        let other = Cell::new(36, 5);
        let mut memory = Knowledge::new(&world.area, SurfaceTuning::STANDARD);
        memory.perceive(&world.area, other, 0);
        let walker = world
            .individuals
            .read_character(world.control.0, |pos, m, k| (1, pos, m.clone(), k.clone()));
        let mut requests = [
            walker,
            (
                other_key,
                other.center(),
                Motion::new(MoveIntent::STOP),
                memory,
            ),
        ];
        if reverse_requests {
            requests.reverse();
        }
        world.individuals = Individuals::default();
        let ids = world.individuals.spawn_characters(requests);
        let control = |key| Control(ids.iter().find(|pair| pair.0 == key).unwrap().1);
        world.control = control(1);
        (world, control(other_key))
    }

    #[test]
    fn creation_request_order_does_not_assign_identity() {
        let (a, other_a) = two_characters(false, 0);
        let (b, other_b) = two_characters(true, 0);
        assert_eq!(a.control, b.control);
        assert_eq!(other_a, other_b);
        assert!(other_a.0 < a.control.0);
        assert_eq!(a, b);
    }

    #[test]
    fn one_cell_matches_only_the_controlled_characters_memory() {
        let (mut world, other) = two_characters(false, 0);
        for control in [world.control, other] {
            world.control = control;
            let memory = world.land_since(0);
            let size = world.area_size();
            for y in -1..=size.y {
                for x in -1..=size.x {
                    let cell = Cell::new(x, y);
                    assert_eq!(
                        world.land_at(cell),
                        memory.iter().find(|entry| entry.cell == cell).copied(),
                        "{cell:?}"
                    );
                }
            }
        }
    }

    #[test]
    fn control_selects_position_order_and_memory_together() {
        let (mut world, other) = two_characters(false, 0);
        let walker = world.control;
        world
            .apply(Command::MoveTo(Cell::new(10, 34).center()))
            .unwrap();
        world.advance(TICK_MICROS * 7);
        let mut uninterrupted = world.clone();
        let view = world.observe();
        let memory = world.land_since(0);
        world.control = other;
        assert_eq!(world.observe().player.cell, Cell::new(36, 5));
        assert_ne!(world.land_since(0), memory);
        world.apply(Command::Stop).unwrap();
        world.control = walker;
        assert_eq!(world.observe(), view);
        assert_eq!(world.land_since(0), memory);
        assert_eq!(world, uninterrupted);
        for _ in 0..200 {
            assert_eq!(
                world.advance(TICK_MICROS),
                uninterrupted.advance(TICK_MICROS)
            );
            assert_eq!(world.observe(), uninterrupted.observe());
        }
        assert_eq!(world.observe().player.position, Cell::new(10, 34).center());
    }

    #[test]
    fn hidden_individuals_and_internal_ids_do_not_change_public_results() {
        let (mut a, _) = two_characters(false, 0);
        let (mut b, _) = two_characters(true, 2);
        assert_ne!(a.control, b.control);
        let mut solo = World::new(fixture::frontier(), 7);
        let mut reached = false;
        let mut refused = false;
        let mut revision = 0;
        for (command, ticks) in [
            (Command::SetTimeScale { num: 2, den: 1 }, 1),
            (Command::SetMove(MoveIntent::new(781, 3)), 128),
            (Command::MoveTo(Cell::new(8, 5).center()), 4800),
            (Command::Stop, 1),
        ] {
            let result = solo.apply(command);
            refused |= result.is_err();
            for w in [&mut a, &mut b] {
                assert_eq!(w.apply(command), result);
                assert_eq!(format!("{w:?}"), format!("{solo:?}"));
                assert_eq!(w.observe(), solo.observe());
                assert_eq!(w.land_since(0), solo.land_since(0));
            }
            for _ in 0..ticks {
                let events = solo.advance(TICK_MICROS);
                reached |= events.iter().any(|e| matches!(e, Event::Reached { .. }));
                let view = solo.observe();
                let here = view.player.cell;
                for w in [&mut a, &mut b] {
                    assert_eq!(w.advance(TICK_MICROS), events);
                    assert_eq!(w.observe(), view);
                    assert_eq!(w.land_since(revision), solo.land_since(revision));
                    assert_eq!(
                        w.terrain(here, Cell::new(2, 2)),
                        solo.terrain(here, Cell::new(2, 2))
                    );
                }
                revision = view.land_revision;
            }
        }
        assert!(refused && reached);
        assert!(solo.observe().entities.len() >= 2);
    }
}

pub(super) mod animal;
#[path = "knowledge/appraisal/api.rs"]
mod appraisal;
#[cfg(any(test, feature = "audit"))]
pub(super) mod audit;
#[path = "items/commands.rs"]
mod bag_commands;
pub(super) mod combat;
mod first_visit;
mod persistence;
pub(super) mod person;
pub(super) mod rescue;
pub(super) mod sound;
mod state;
#[path = "trade/commands.rs"]
mod trade_commands;
pub(super) mod under_way;
pub(super) mod vitals;
pub use persistence::{
    CameraView, Definitions, JourneyView, QuickSlot, QuickSlots, SaveError, Shortcut,
};

#[cfg(test)]
mod components;
#[cfg(test)]
mod noticing;
#[cfg(test)]
mod perception;
#[cfg(test)]
mod reconstruction;
#[cfg(test)]
mod routine;
#[cfg(test)]
mod twins;

#[cfg(test)]
#[path = "ability/tests.rs"]
mod ability_tests;

#[cfg(test)]
#[path = "items/expedition_tests.rs"]
mod expedition_tests;

#[cfg(test)]
#[path = "items/cells_tests.rs"]
mod cells_tests;

#[cfg(test)]
#[path = "dungeon/expedition_tests.rs"]
mod dungeon_expedition;

#[cfg(test)]
#[path = "thing/tests.rs"]
mod things;
