mod stairs;

use super::area::{Area, Cell, EntityId, Pos, Terrain, UNITS_PER_TILE};
use super::chest::Standing;
use super::dungeon::FloorLaws;
use super::ecs::Individuals;
use super::identity::Control;
use super::knowledge::{EntityView, Knowledge, LandView};
use super::motion::{
    self, BODY_RADIUS_UNITS, Collision, Exact, MOVE_FULL, MoveIntent, Velocity, WALK_DENOMINATOR,
    shown, whole,
};
use super::spatial::Plane;
use super::surface::{RegionError, SurfaceTuning};
use super::time::{self, CalendarTime, Clock, StartError, TimeScale};
use super::travel::Route;
use goccha_definitions::resident::{Placement, Resident};

/// Walking speed at full intent.
pub const WALK_MILLIMETRES_PER_SECOND: i64 = SurfaceTuning::STANDARD.walk_mm_per_second;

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
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Event {
    Combat {
        tick: u64,
        observed_id: u32,
        cue: super::Cue,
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
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PlayerView {
    pub position: Pos,
    /// Net motion after collision and travel over the last completed tick
    /// only. A partial final step counts, including on arrival. Between
    /// ticks the sample holds, except that pausing clears it. Zero until
    /// the first tick after creation or resume.
    pub velocity: Velocity,
    pub cell: Cell,
    /// Ground height under the player in 1/ELEVATION_UNITS_PER_STEP steps.
    pub elevation: i32,
    /// Last non-zero movement intent.
    pub facing: MoveIntent,
    /// The held direction from `SetMove`.
    pub intent: MoveIntent,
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

#[derive(Clone, Debug, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub(super) struct Motion {
    /// The exact position's part below one unit, in 1/WALK_DENOMINATOR
    /// units, each in 0..WALK_DENOMINATOR. Only changing planes resets it, so
    /// no order or stop can move the body.
    fraction: (i64, i64),
    pub(super) velocity: Velocity,
    intent: MoveIntent,
    facing: MoveIntent,
    travel: Option<Travel>,
}

impl Motion {
    pub(super) fn reset(&mut self) {
        *self = Self::new(self.facing);
    }

    /// Where a body now at `at` was before the last tick moved it.
    pub(super) fn before(&self, at: Pos) -> Pos {
        let (x, y) = whole(at);
        let x = x + self.fraction.0 - self.velocity.x;
        shown((x, y + self.fraction.1 - self.velocity.y))
    }

    /// Go this way, or stand still. A body has a direction or a route, never both: these two
    /// are the only ones that give it either.
    fn steer(&mut self, intent: MoveIntent) {
        self.travel = None;
        self.intent = intent;
        if intent != MoveIntent::STOP {
            self.facing = intent;
        }
    }

    fn follow(&mut self, travel: Option<Travel>) {
        self.intent = MoveIntent::STOP;
        self.travel = travel;
    }

    pub(super) fn new(facing: MoveIntent) -> Self {
        Self {
            fraction: (0, 0),
            velocity: Velocity::default(),
            intent: MoveIntent::STOP,
            facing,
            travel: None,
        }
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
    bodies: &'a [(Pos, i32)],
    chests: &'a Standing,
    walk_numerator: i64,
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
}

/// How one tick of travel went.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Progress {
    Going,
    Reached,
    /// A step did not fit.
    Stalled,
}

#[derive(Clone, PartialEq, Eq)]
pub struct World {
    seed: u64,
    tuning: SurfaceTuning,
    area: Area,
    clock: Clock,
    tick: u64,
    /// The minute of day 1 at tick 0, once a new journey was given it. None
    /// reads as midnight. Only the caravan goes by the time of day it gives: the
    /// other rules count ticks.
    start_minute: Option<u16>,
    individuals: Individuals,
    control: Control,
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

    pub(super) fn from_surface(area: Area, seed: u64, tuning: SurfaceTuning) -> Self {
        Self::with_floors(area, seed, tuning, &FloorLaws::built_in(), None)
    }

    /// A new world on a generated surface, its floors dug by `laws`.
    pub(super) fn with_floors(
        area: Area,
        seed: u64,
        tuning: SurfaceTuning,
        laws: &FloorLaws,
        shopkeeper: Option<&Resident>,
    ) -> Self {
        let mut world = Self::empty_surface(area, seed, tuning, laws);
        super::step::populate(
            &mut world.individuals,
            &world.area,
            tuning,
            super::items::initial(&world.area, seed),
            shopkeeper.map_or_else(Default::default, |who| {
                super::residents::settle(&world.area, who)
            }),
        );
        super::dungeon::populate(&mut world.individuals, &world.area);
        world.refresh_objects();
        world
    }

    fn empty_surface(mut area: Area, seed: u64, tuning: SurfaceTuning, laws: &FloorLaws) -> Self {
        super::dungeon::excavate(&mut area, seed, laws);
        let mut knowledge = Knowledge::new(&area, tuning);
        knowledge.perceive(&area, area.start(), 0);
        let mut individuals = Individuals::default();
        let motion = Motion::new(MoveIntent::new(
            i64::from(area.facing.0 * MOVE_FULL),
            i64::from(area.facing.1 * MOVE_FULL),
        ));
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
            start_minute: None,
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
        let mut world = Self::empty_surface(area, seed, tuning, &FloorLaws::built_in());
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
            super::Query::Open(id) => self.individuals.openable(self.control.0, id).map(|_| ()),
        }
    }

    /// Gives a new journey the time of day it begins at, from the text of
    /// `content/journey/start.json`. Only once and before the first tick: a
    /// journey on its way, or restored, keeps the time it has.
    pub fn begin_at(&mut self, text: &str) -> Result<(), StartError> {
        if self.tick != 0 || self.start_minute.is_some() {
            return Err(StartError::Begun);
        }
        self.start_minute = Some(time::start_minute(text)?);
        Ok(())
    }

    /// The date and time of day now, shared by every floor.
    pub fn calendar(&self) -> CalendarTime {
        CalendarTime::at(self.start_minute.unwrap_or(0), self.tick)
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
                self.disengage();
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
                motion.follow(Some(Travel { destination, route }));
            }
            Command::Stop => motion.steer(MoveIntent::STOP),
            Command::SetPaused(paused) => {
                self.clock.paused = paused;
                if paused {
                    motion.velocity = Velocity::default();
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

    /// One tick for everyone.
    fn elapse(&mut self, events: &mut Vec<Event>) {
        self.tick += 1;
        let tier = self.own_hunger_tier();
        self.pursue();
        self.advance_character(self.control.0, None, self.tuning.walk_mm_per_second, events);
        self.advance_residents();
        self.individuals.draw_carts(&self.area);
        // Before anyone looks: a save is made of what was seen last.
        self.receive_caravan();
        let known = self.individuals.standing(self.control.0).known;
        self.refresh_objects();
        self.avoid_found(&known, events);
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

    fn advance_residents(&mut self) {
        for id in self.individuals.residents() {
            if id == self.control.0 {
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
                self.tuning.walk_mm_per_second,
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

    fn advance_character(
        &mut self,
        id: super::identity::PersistentId,
        destination: Option<Pos>,
        speed_mm_per_second: i64,
        events: &mut Vec<Event>,
    ) {
        let speed_mm_per_second = self.individuals.speed_drawing(id, speed_mm_per_second);
        let fighter = self.individuals.fighter(id);
        let radius = fighter
            .as_ref()
            .map_or(BODY_RADIUS_UNITS, |f| f.walk_radius());
        let bodies = fighter.map_or(Vec::new(), |me| self.opponents_in_view(id, &me));
        let chests = self.individuals.standing(id);
        let area = self
            .individuals
            .plane(id)
            .area(&self.area)
            .expect("live plane");
        self.individuals
            .move_character(id, |position, motion, knowledge| {
                if let Some(goal) = destination {
                    let route = plan(area, *position, knowledge, &chests, goal);
                    motion.follow(route.map(|route| Travel {
                        destination: goal,
                        route,
                    }));
                }
                Step {
                    position,
                    motion,
                    knowledge,
                    area,
                    radius,
                    bodies: &bodies,
                    chests: &chests,
                    walk_numerator: speed_mm_per_second * i64::from(UNITS_PER_TILE),
                    tick: self.tick,
                    #[cfg(test)]
                    plans: &mut self.plans,
                }
                .run(events);
            });
        self.meter_walk(id);
    }

    /// A chest seen for the first time may stand on the way of the order. Land
    /// is discovered while walking; objects are only seen once all have moved.
    fn avoid_found(&mut self, known: &[Cell], events: &mut Vec<Event>) {
        let chests = self.individuals.standing(self.control.0);
        let mut found = chests.known.iter().filter(|cell| !known.contains(cell));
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

    fn refresh_objects(&mut self) {
        self.individuals.perceive_objects(&self.area, self.tick);
    }

    fn commit_pickup(&mut self, transfer: super::step::PickupPlan) {
        self.individuals.commit(transfer);
        self.refresh_objects();
    }

    /// Observer-local dynamic objects and inventory at the current tick.
    pub fn objects(&self) -> super::Objects {
        let mut objects = super::step::observe(&self.individuals, self.control.0, self.tick);
        objects.combatants = self.combatants();
        objects
    }

    pub fn observe(&self) -> Observation {
        self.individuals
            .read_character(self.control.0, |position, motion, knowledge| Observation {
                tick: self.tick,
                paused: self.clock.paused,
                time_scale: self.clock.scale(),
                player: PlayerView {
                    position,
                    velocity: motion.velocity,
                    cell: position.cell(),
                    elevation: self
                        .current_area()
                        .elevation(position)
                        .expect("the player stays inside the area"),
                    facing: motion.facing,
                    intent: motion.intent,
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
        let area = self.current_area();
        let terrain = area.terrain(origin, size)?;
        let id = self.control.0;
        if self.individuals.plane(id) == Plane::default() {
            return Some(terrain);
        }
        Some(self.individuals.read_character(id, |_, _, knowledge| {
            terrain.remembered(|cell| knowledge.known(area, cell))
        }))
    }

    /// The controlled character's last observation of one cell, if ever seen.
    pub fn land_at(&self, cell: Cell) -> Option<LandView> {
        self.individuals
            .read_character(self.control.0, |_, _, knowledge| knowledge.land_at(cell))
    }

    /// Known land entries that changed after land revision `since`; pass 0
    /// for everything known.
    pub fn land_since(&self, since: u64) -> Vec<LandView> {
        self.individuals
            .read_character(self.control.0, |_, _, knowledge| {
                knowledge.land_since(since)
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

    #[cfg(test)]
    pub(super) fn seed_walk(&mut self, cells: impl Iterator<Item = Cell>) {
        self.individuals
            .character_mut(self.control.0)
            .2
            .seed_walk(&self.area, cells);
    }

    #[cfg(test)]
    pub(crate) fn area_mut(&mut self) -> &mut Area {
        self.individuals
            .character_mut(self.control.0)
            .2
            .invalidate_sight();
        &mut self.area
    }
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

impl Step<'_> {
    /// Whether it may plan to walk there.
    fn passable(&self, cell: Cell) -> bool {
        self.knowledge.walkable(self.area, cell) && !self.chests.known.contains(&cell)
    }

    fn collision(&self) -> Collision<impl Fn(Cell) -> bool + '_> {
        Collision {
            radius: self.radius,
            walkable: |cell| self.area.walkable(cell) && !self.chests.solid.contains(&cell),
        }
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
        match plan(
            self.area,
            *self.position,
            self.knowledge,
            self.chests,
            travel.destination,
        ) {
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
        let progress = if self.motion.travel.is_some() {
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
        if spoiled || improve {
            if !self.replan() {
                events.push(Event::Unreachable { tick: self.tick });
                return;
            }
        } else if progress == Progress::Stalled {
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
            events.push(Event::Reached {
                position,
                tick: self.tick,
            });
        }
    }

    /// One tick of held movement: `MOVE_FULL` intent covers walking speed.
    fn walk(&mut self) {
        let by = (
            i64::from(self.motion.intent.x()) * self.walk_numerator,
            i64::from(self.motion.intent.y()) * self.walk_numerator,
        );
        let from = self.exact();
        let to = self.collision().walk(from, by);
        let to = self.collision().past(self.bodies, from, to);
        self.place(to);
    }

    /// One tick of travel along the route: walking speed, straight from
    /// point to point, as many points as the tick's distance reaches.
    fn follow_route(&mut self) -> Progress {
        let Some(mut travel) = self.motion.travel.take() else {
            return Progress::Going;
        };
        let progress = self.travel_by(
            &mut travel,
            (i64::from(MOVE_FULL) * self.walk_numerator) as u128,
        );
        self.motion.travel = Some(travel);
        progress
    }

    /// Moves the body `distance` (in 1/WALK_DENOMINATOR units, the length
    /// rounded up of each straight piece) along the route.
    fn travel_by(&mut self, travel: &mut Travel, mut distance: u128) -> Progress {
        loop {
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
            self.motion.facing = MoveIntent::new(gap.0, gap.1);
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
            let kept = self.collision().past(self.bodies, from, to);
            self.place(kept);
            if kept != to {
                return if shown(kept) == shown(from) {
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

#[path = "knowledge/appraisal/api.rs"]
mod appraisal;
#[cfg(any(test, feature = "audit"))]
pub(super) mod audit;
#[path = "items/commands.rs"]
mod bag_commands;
pub(super) mod combat;
mod persistence;
pub(super) mod rescue;
mod state;
#[path = "trade/commands.rs"]
mod trade_commands;
pub(super) mod vitals;
pub use persistence::{
    CameraView, Definitions, JourneyView, QuickSlot, QuickSlots, SAVE_VERSION, SaveError, Shortcut,
};

#[cfg(test)]
mod components;
#[cfg(test)]
mod perception;
#[cfg(test)]
mod reconstruction;
#[cfg(test)]
mod routine;

#[cfg(test)]
#[path = "items/expedition_tests.rs"]
mod expedition_tests;

#[cfg(test)]
#[path = "dungeon/expedition_tests.rs"]
mod dungeon_expedition;
