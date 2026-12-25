//! A world that runs before its traveller arrives. Every journey of the game begins here, also one
//! whose traveller is there from the first tick on.
use super::combat::data::{Encounter, unread};
use super::first_visit::Unvisited;
use super::vitals::{self, Metabolism};
use super::*;
use crate::explore::RegionInput;
use crate::explore::appraisal::AppraisalRules;
use crate::explore::dungeon::{self, Dungeons, FloorLaws};
use crate::explore::edited_map::Homeland;
use crate::explore::knowledge::objects::Sightings;
use crate::explore::motion::sweep_clear;
use crate::explore::spatial::within;
use crate::explore::surface::{LANDS, complete_land, mouths};
use crate::explore::time::{Start, TICKS_PER_GAME_MINUTE};
use goccha_definitions::ability::TRAVELLER;
use goccha_definitions::content::Content;
use goccha_definitions::{Fault, Refusal};
use std::collections::{BTreeSet, VecDeque};

#[cfg(test)]
mod tests;

/// What a journey begins with, whatever its land.
#[derive(Clone, Copy)]
pub struct Given<'a> {
    pub content: &'a Content,
    pub appraisal: &'a str,
    pub combat: &'a str,
    pub vitals: &'a str,
    pub dungeons: Dungeons<'a>,
    pub start: Start,
}

impl<'a> Given<'a> {
    /// Without the text of a start: at midnight, in a world that begins with its traveller.
    pub fn at_midnight(
        content: &'a Content,
        appraisal: &'a str,
        combat: &'a str,
        vitals: &'a str,
        dungeons: Dungeons<'a>,
    ) -> Self {
        Self {
            content,
            appraisal,
            combat,
            vitals,
            dungeons,
            start: Start::default(),
        }
    }
}

/// The world without its traveller. It can only run on and be arrived in: nothing in it can be
/// looked at, ordered or saved, so what happens is the same however the run is cut into calls.
///
/// The traveller is an individual from the first tick on, but has no body, no hunger and no eyes:
/// nobody meets or sees them, and they notice nothing.
pub struct UnderWay {
    world: World,
    /// Ticks until the traveller arrives.
    left: u64,
    encounter: Encounter,
    metabolism: Metabolism,
}

impl UnderWay {
    pub fn on_region(seed: u64, region: &RegionInput, given: &Given) -> Result<Self, Refusal> {
        Self::begin(seed, region.into(), given)
    }

    /// [`UnderWay::on_region`] on the first land from the one of `seed` on that has every kind of
    /// dungeon. [`World::seed`] tells which one, and naming that seed begins the same journey. The
    /// lands passed over never run.
    pub fn with_every_dungeon(
        seed: u64,
        tuning: SurfaceTuning,
        given: &Given,
    ) -> Result<Self, Refusal> {
        let guard = Encounter::new(given.combat, given.content)?.guard();
        let laws = FloorLaws::new(given.dungeons, Some(guard))?;
        let (seed, area) = complete_land(seed, tuning, LANDS, &laws)?;
        Self::begin(seed, Homeland::Laid(area.into(), tuning), given)
    }

    /// Whatever is wrong with the texts given, or with the land for them, is refused here, before
    /// anything runs.
    pub(in crate::explore) fn begin(
        seed: u64,
        home: Homeland,
        given: &Given,
    ) -> Result<Self, Refusal> {
        let content = given.content;
        let encounter = Encounter::new(given.combat, content)?;
        encounter.beatable()?;
        let laws = FloorLaws::new(given.dungeons, Some(encounter.guard()))?;
        let rules = AppraisalRules::parse(given.appraisal);
        let rules = rules.map_err(|_| unread("content/knowledge/appraisal.tsv"))?;
        let metabolism = vitals::born(given.vitals);
        let metabolism = metabolism.ok_or_else(|| unread("content/vitals/metabolism.tsv"))?;
        let (area, tuning) = home.surface(seed)?;
        let spacing = given.start.cave_spacing;
        if spacing.is_some() && !laws.waits(mouths::KIND) {
            let reason = "the caves of a land open after the others are dug, and wait for entry";
            return Err(Fault::new(".", reason).in_file("content/dungeons/layouts.tsv"));
        }
        let mut world = World::above_ground(area, seed, tuning, &laws, spacing, Some(content));
        world.individuals.close_eyes(world.control.0);
        world.start_minute = given.start.first_minute();
        let unvisited = Unvisited::of_new_journey(&laws, content, encounter.beasts().clone());
        world.unvisited = Some(unvisited.into());
        let mut world = world
            .with_appraisal(rules)
            .map_err(|_| unread("content/knowledge/appraisal.tsv"))?;
        world.post_above(&encounter)?;
        let world = world.with_shop(content);
        // No run decides whether a floor has room for who lives there, so nobody waits in vain.
        world.clone().fill_below(&encounter)?;
        Ok(Self {
            world,
            left: u64::from(given.start.minutes_before) * TICKS_PER_GAME_MINUTE,
            encounter,
            metabolism,
        })
    }

    /// Runs at most `ticks` ticks more and tells how many are left. Counted in ticks alone, so the
    /// speed of the machine changes nothing.
    pub fn advance(&mut self, ticks: u64) -> u64 {
        for _ in 0..ticks.min(self.left) {
            self.world.elapse(&mut Vec::new());
            self.left -= 1;
        }
        self.left
    }

    /// Runs what is left, then the traveller is there. Whoever and whatever is underground is put
    /// there only now: nobody goes down meanwhile, and they would only cost time.
    pub fn arrive(mut self) -> Result<World, Refusal> {
        self.advance(self.left);
        let Self {
            mut world,
            encounter,
            metabolism,
            ..
        } = self;
        world.arrived = world.tick;
        world.fill_below(&encounter)?;

        let traveller = world.control.0;
        let at = world.free_place();
        let (area, tuning, tick) = (&world.area, world.tuning, world.tick);
        world
            .individuals
            .change_plane(traveller, Plane::default(), at, |_, knowledge| {
                *knowledge = Knowledge::of_traveller(area, tuning);
                knowledge.perceive(area, at.cell(), tick);
            });
        *world.individuals.character_mut(traveller).1 = first_motion(area);
        let (body, tread) = encounter.traveller();
        world.individuals.make_fighter(traveller, body);
        world.individuals.make_tread(traveller, tread);
        world
            .individuals
            .able_as(traveller, TRAVELLER, encounter.content());
        world.individuals.make_metabolism(traveller, metabolism);
        world.individuals.open_eyes(traveller, Sightings::default());
        world.lay_out(encounter.content(), at);
        world.refresh_objects();
        Ok(world)
    }
}

impl World {
    /// Whoever and whatever is underground.
    fn fill_below(&mut self, encounter: &Encounter) -> Result<(), Refusal> {
        dungeon::populate(&mut self.individuals, &self.area, encounter.catalog());
        self.people_below(encounter)
    }

    /// Where the traveller stands on arrival: on the start, or as few steps from it as there is
    /// room beside everybody and every cart that stands there.
    fn free_place(&self) -> Pos {
        let start = self.area.start();
        let mut queue = VecDeque::from([start]);
        let mut met = BTreeSet::from([start]);
        while let Some(cell) = queue.pop_front() {
            if self.has_room(cell.center()) {
                return cell.center();
            }
            for (x, y) in [(0, -1), (1, 0), (0, 1), (-1, 0)] {
                let next = Cell::new(cell.x + x, cell.y + y);
                if self.area.walkable(next) && met.insert(next) {
                    queue.push_back(next);
                }
            }
        }
        start.center()
    }

    fn has_room(&self, at: Pos) -> bool {
        let people = &self.individuals;
        let residents = people.residents();
        let wide = |id| match people.fighter(id) {
            Some(fighter) => fighter.alive().then(|| fighter.walk_radius()),
            None => (residents.contains(&id) || people.is_cart(id)).then_some(BODY_RADIUS_UNITS),
        };
        let near = people.placed_near(Plane::default(), at, 2 * UNITS_PER_TILE);
        let free = |(id, other)| {
            let apart = wide(id).map(|radius| radius + BODY_RADIUS_UNITS);
            apart.is_none_or(|apart| !within(at, other, apart))
        };
        sweep_clear(|c| self.area.walkable(c), BODY_RADIUS_UNITS, at, at)
            && near.into_iter().all(free)
    }
}
