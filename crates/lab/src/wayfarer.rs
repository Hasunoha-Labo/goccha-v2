//! Someone who lives by the whole round of the game: sells what they do not need, buys, looks for
//! a way down, fights or turns back, takes what they find, goes home, sells, changes their gear
//! and goes down again. They have a [`Journey`] in hand and nothing else, so they know what a
//! player knows. They name no land, no place, no creature and no find.
use crate::bot::{Act, Style};
use crate::fight::Draw;
use crate::journey::{Deed, Defect, Journey, Tally};
use crate::sight::Eyes;
use goccha_sim::explore::{
    BagAction, CarriedItem, Cell, Command, EntityId, EntityKind, Event, Feature, GearStats, Ground,
    ItemAction, Leads, LootAction, LootVerb, MAX_TICKS_PER_ADVANCE, MoveIntent, ObservedId, Phase,
    Pos, Query, TICKS_PER_SECOND, TRADE_REACH, TradeAction, TradeRefusal, TradeRow, TradeView,
    UNITS_PER_TILE, VitalsView,
};
use std::collections::{BTreeMap, BTreeSet, VecDeque};

/// What the supplies are for, as a player reads on their cards.
const HEALS: &str = "salve";
const FEEDS: &str = "travel_ration";
const MENDS: &str = "whetstone";
/// How many of each to have when setting out.
const STOCK: [(&str, u32); 3] = [(HEALS, 3), (FEEDS, 2), (MENDS, 1)];

/// How somebody plays, as far as it is a matter of taste or of hand.
#[derive(Clone, Copy, Debug, PartialEq, Eq, serde::Serialize)]
pub struct Manner {
    /// How many of a hundred blows seen coming they step out of the way of. Which, is by chance.
    pub dodges: u8,
    /// From seeing to acting, in ticks.
    pub reaction: u64,
    /// Whether they wear armour if they have any.
    pub armoured: bool,
}

impl Manner {
    /// What they do about a blow they see coming.
    fn answer(self, chance: &mut Draw) -> Style {
        if chance.within((1, 100)) <= self.dodges.into() {
            Style::Sidestep
        } else {
            Style::Stand
        }
    }
}

/// Steps out of the way of every blow, unhurried.
pub const PLAIN: Manner = Manner {
    dodges: 100,
    reaction: 16,
    armoured: true,
};

/// Between two looks around on a quiet walk.
const STRIDE: u64 = 8;
/// Between two looks while standing still.
const WAIT: u64 = MAX_TICKS_PER_ADVANCE;
/// How often to look again for what may never come. A player does not sit for hours before the
/// screen either: it is 36 seconds in all.
const PATIENCE: u32 = 24 * 6;
const NEAR: i32 = UNITS_PER_TILE * 3 / 4;

/// How a stay below ended.
#[derive(Clone, Copy, Debug, PartialEq, Eq, serde::Serialize)]
#[serde(rename_all = "snake_case")]
pub enum Turn {
    /// Nothing was left to see on the floor.
    Explored,
    /// Too badly hurt to go on.
    Hurt,
    Fell,
}

/// What the traveller has on and with them on setting out.
#[derive(Clone, Debug, PartialEq, Eq, serde::Serialize)]
pub struct Outfit {
    pub worn: Vec<String>,
    /// What of all that is carried was bought or found since the last time.
    pub new: Vec<String>,
    pub money: u64,
}

/// One round: from the shop, down, and back to the shop.
#[derive(Clone, Debug, PartialEq, Eq, serde::Serialize)]
pub struct Visit {
    /// The kind of place it led to, if it came that far.
    pub place: Option<String>,
    pub outfit: Outfit,
    pub turn: Turn,
    /// None if the traveller fell on the way there.
    #[serde(skip)]
    pub trip: Option<Trip>,
    pub spent: Spent,
    /// The names of what was bought, by how many. As in the tally, the first round begins before
    /// the traveller first came to the shop.
    pub bought: BTreeMap<String, u32>,
    /// The same of what was taken up.
    pub found: BTreeMap<String, u32>,
    /// The least health the traveller had left at any time.
    pub least_health: u16,
    /// What this round alone brought and cost.
    pub tally: Tally,
}

/// Ticks of a round, by what they went into.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, serde::Serialize)]
pub struct Spent {
    pub walking_above: u64,
    pub walking_below: u64,
    pub fighting: u64,
    /// Of the fighting, with more than one near who means harm.
    pub outnumbered: u64,
    /// Healing, waiting for the shop, lying after a fall.
    pub rest: u64,
    /// From being carried home to waking. It passes at once, so nobody who plays waits for it.
    pub asleep: u64,
}

/// The way to where the traveller went down.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Trip {
    pub from: Cell,
    pub to: Cell,
    /// Ticks on foot, looking for it included, fights left out.
    pub walked: u64,
}

#[derive(Clone, Copy)]
enum Doing {
    Walk,
    Fight,
    Rest,
}

enum Stop {
    Defect(Defect),
    /// The traveller has fallen.
    Fell,
}

impl From<Defect> for Stop {
    fn from(defect: Defect) -> Self {
        Self::Defect(defect)
    }
}

type Step<T> = Result<T, Stop>;

struct Wayfarer<'j, 'a> {
    journey: &'j mut Journey<'a>,
    manner: Manner,
    /// Which blows they step out of the way of.
    chance: Draw,
    goal: String,
    /// Who has threatened or struck the traveller.
    hostile: BTreeSet<u32>,
    /// Places gone to, and dungeons seen through.
    been: BTreeSet<(EntityId, EntityKind)>,
    /// What was looked into, or could not be taken.
    done: BTreeSet<ObservedId>,
    tried: BTreeSet<Cell>,
    /// Came into the bag on the way, not with the departure.
    gained: BTreeSet<ObservedId>,
    spent: Spent,
    bought: BTreeMap<String, u32>,
    found: BTreeMap<String, u32>,
    least_health: u16,
}

pub(crate) fn apart(a: Pos, b: Pos) -> i64 {
    let (x, y) = (i64::from(a.x - b.x), i64::from(a.y - b.y));
    (x * x + y * y).isqrt()
}

/// What a wearer makes of the numbers on the card of a piece.
fn worth(row: &CarriedItem) -> u32 {
    match row.gear_stats {
        Some(GearStats::Weapon {
            force, hardness, ..
        }) => force * u32::from(hardness),
        Some(GearStats::Armor {
            thickness,
            hardness,
        }) => thickness * u32::from(hardness),
        None => 0,
    }
}

fn neighbours(c: Cell) -> [Cell; 4] {
    [(-1, 0), (1, 0), (0, -1), (0, 1)].map(|(x, y)| Cell::new(c.x + x, c.y + y))
}

/// Goes on from below to the next floor down, looking for the way there. False if there is none, or
/// the traveller fell on the way.
pub fn descend(journey: &mut Journey) -> Result<bool, Defect> {
    let mut one = Wayfarer::new(journey, PLAIN);
    match one.further_down() {
        Ok(down) => Ok(down),
        Err(Stop::Fell) => Ok(false),
        Err(Stop::Defect(defect)) => Err(format!("{}: {defect}", one.goal)),
    }
}

/// Lives through `visits` rounds. An error names the goal at which the game broke a promise, or
/// at which the traveller was stuck.
pub fn live(journey: &mut Journey, manner: Manner, visits: usize) -> Result<Vec<Visit>, Defect> {
    let mut one = Wayfarer::new(journey, manner);
    let mut told = Vec::new();
    let done = one.rounds(visits, &mut told);
    done.map_err(|e| format!("{}: {e}", one.goal))?;
    Ok(told)
}

impl<'j, 'a> Wayfarer<'j, 'a> {
    fn new(journey: &'j mut Journey<'a>, manner: Manner) -> Self {
        let chance = Draw(journey.seed());
        Self {
            journey,
            manner,
            chance,
            goal: String::new(),
            hostile: BTreeSet::new(),
            been: BTreeSet::new(),
            done: BTreeSet::new(),
            tried: BTreeSet::new(),
            gained: BTreeSet::new(),
            spent: Spent::default(),
            bought: BTreeMap::new(),
            found: BTreeMap::new(),
            least_health: u16::MAX,
        }
    }

    fn rounds(&mut self, visits: usize, told: &mut Vec<Visit>) -> Result<(), Defect> {
        let (mut begun, mut before) = (self.tick(), self.journey.tally.clone());
        self.again(|one| one.set_out())?;
        self.again(|one| one.shop())?;
        for _ in 0..visits {
            let outfit = self.outfit();
            let (from, on_foot) = (self.here().cell(), self.spent.walking_above);
            let down = self.go_down();
            let trip = down.as_ref().ok().map(|&to| Trip {
                from,
                to,
                walked: self.spent.walking_above - on_foot,
            });
            let place = self.journey.below().map(|kind| format!("{kind:?}"));
            let turn = match down.and_then(|_| self.look_below()) {
                Ok(turn) => match self.come_up() {
                    Ok(()) => turn,
                    Err(stop) => self.fallen(stop)?,
                },
                Err(stop) => self.fallen(stop)?,
            };
            self.again(|one| one.rest())?;
            self.again(|one| one.shop())?;
            let mut spent = std::mem::take(&mut self.spent);
            let known = spent.walking_above + spent.walking_below + spent.fighting + spent.asleep;
            spent.rest = self.tick() - begun - known;
            told.push(Visit {
                place,
                outfit,
                turn,
                trip,
                spent,
                bought: std::mem::take(&mut self.bought),
                found: std::mem::take(&mut self.found),
                least_health: std::mem::replace(&mut self.least_health, u16::MAX),
                tally: self.journey.tally.since(&before),
            });
            (begun, before) = (self.tick(), self.journey.tally.clone());
        }
        Ok(())
    }

    /// Does it, and once more from the town after each fall.
    fn again(&mut self, act: impl Fn(&mut Self) -> Step<()>) -> Result<(), Defect> {
        for _ in 0..3 {
            match act(self) {
                Ok(()) => return Ok(()),
                Err(stop) => self.fallen(stop)?,
            };
        }
        Err("fell three times on the way".into())
    }

    /// Lies until carried to the town, and wakes there.
    fn fallen(&mut self, stop: Stop) -> Result<Turn, Defect> {
        if let Stop::Defect(defect) = stop {
            return Err(defect);
        }
        while !self.journey.at_rest() {
            self.journey.wait(STRIDE)?;
        }
        let fell = self.tick();
        let answer = self.journey.act(Deed::Rescue)?;
        self.spent.asleep += self.tick() - fell;
        answer.map_err(|why| format!("nobody carries the fallen home: {why}"))?;
        self.hostile.clear();
        // What was left behind lies in a sack now.
        self.tried.clear();
        Ok(Turn::Fell)
    }

    fn outfit(&mut self) -> Outfit {
        let gained = std::mem::take(&mut self.gained);
        let bag = self.journey.bag().iter();
        let names = |rows: &mut dyn Iterator<Item = &CarriedItem>| {
            rows.map(|row| row.name.clone()).collect()
        };
        Outfit {
            worn: names(&mut bag.clone().filter(|row| row.equipped)),
            new: names(&mut bag.filter(|row| gained.contains(&row.observed_id))),
            money: self.journey.money(),
        }
    }

    fn tick(&self) -> u64 {
        self.journey.seen().tick()
    }

    fn here(&self) -> Pos {
        self.journey.seen().character.player.position
    }

    fn stuck<T>(&self, how: &str) -> Step<T> {
        Err(Stop::Defect(format!(
            "stuck at {:?}, tick {}: {how}",
            self.here().cell(),
            self.tick()
        )))
    }

    /// Turns to another goal. The game may be left and taken up again at any of them.
    fn aim(&mut self, goal: &str) -> Step<()> {
        self.goal = goal.into();
        Ok(self.journey.close()?)
    }

    /// An order that the game may refuse. True if it was taken.
    fn try_to(&mut self, deed: Deed) -> Step<bool> {
        let held = |one: &Self| -> BTreeMap<ObservedId, u32> {
            let rows = one.journey.bag().iter();
            rows.map(|row| (row.observed_id, row.count)).collect()
        };
        let before = held(self);
        let takes = matches!(deed, Deed::Loot(..) | Deed::Command(Command::PickUp(_)));
        let taken = self.journey.act(deed)?.is_ok();
        for row in self.journey.bag() {
            let more = row.count
                - row
                    .count
                    .min(before.get(&row.observed_id).map_or(0, |n| *n));
            if more > 0 {
                self.gained.insert(row.observed_id);
            }
            if more > 0 && takes {
                *self.found.entry(row.name.clone()).or_insert(0) += more;
            }
        }
        Ok(taken)
    }

    fn order(&mut self, command: Command) -> Step<bool> {
        self.try_to(Deed::Command(command))
    }

    /// Lets time pass and sees to whatever comes up: a fight, hunger, a fall.
    fn pass(&mut self, doing: Doing, ticks: u64) -> Step<()> {
        self.journey.wait(ticks)?;
        match doing {
            Doing::Walk if self.journey.below().is_some() => self.spent.walking_below += ticks,
            Doing::Walk => self.spent.walking_above += ticks,
            Doing::Fight => self.spent.fighting += ticks,
            Doing::Rest => {}
        }
        self.least_health = self.least_health.min(self.journey.health().0);
        if self.journey.health().0 == 0 {
            return Err(Stop::Fell);
        }
        Ok(())
    }

    // ---- the bag

    fn first(&self, appearance: &str) -> Option<ObservedId> {
        let mut rows = self.journey.bag().iter();
        rows.find(|row| row.appearance == appearance && row.actions.contains(&ItemAction::Use))
            .map(|row| row.observed_id)
    }

    fn count(&self, appearance: &str) -> u32 {
        let rows = self.journey.bag().iter();
        rows.filter(|row| row.appearance == appearance)
            .map(|row| row.count)
            .sum()
    }

    fn use_one(&mut self, appearance: &str) -> Step<bool> {
        match self.first(appearance) {
            Some(id) => self.try_to(Deed::Bag(BagAction::Use(id))),
            None => Ok(false),
        }
    }

    /// Eats, heals and mends as far as there is need.
    fn tend(&mut self) -> Step<()> {
        let hungry = |v: VitalsView| v.needs_food && v.hunger * 2 < v.max_hunger;
        while self.journey.vitals().is_some_and(hungry) && self.use_one(FEEDS)? {}
        while self.hurt(600) && self.use_one(HEALS)? {}
        let blunt = |row: &CarriedItem| {
            let left = row.durability.map(|d| d.left * 4 < d.whole * 3);
            row.equipped && row.slot == "hand" && left == Some(true)
        };
        while self.journey.bag().iter().any(blunt) && self.use_one(MENDS)? {}
        Ok(())
    }

    /// Whether less than so many thousandths of the health is left.
    fn hurt(&self, permille: u32) -> bool {
        let (left, most) = self.journey.health();
        u32::from(left) * 1000 < u32::from(most) * permille
    }

    /// More than one hostile creature within fighting distance.
    fn outnumbered(&self) -> bool {
        self.foes()
            .filter(|c| self.hostile.contains(&c.observed_id))
            .count()
            > 1
    }

    /// Too badly hurt below ground with nothing left to heal with. When outnumbered, leave room
    /// for a second blow landing while a swing recovers.
    fn should_turn_back(&self) -> bool {
        self.first(HEALS).is_none() && (self.hurt(400) || (self.outnumbered() && self.hurt(500)))
    }

    fn slots(&self) -> &'static [&'static str] {
        let both = &["hand", "body"];
        if self.manner.armoured {
            both
        } else {
            &both[..1]
        }
    }

    /// Learns what can be learnt, and puts on the best piece for each slot.
    fn dress(&mut self) -> Step<()> {
        for action in [ItemAction::Identify, ItemAction::IdentifyScroll] {
            loop {
                let rows = self.journey.bag().iter();
                let mut rows = rows.filter(|row| row.actions.contains(&action));
                let Some(id) = rows.next().map(|row| row.observed_id) else {
                    break;
                };
                let deed = match action {
                    ItemAction::Identify => BagAction::Identify(id),
                    _ => BagAction::IdentifyScroll(id),
                };
                self.try_to(Deed::Bag(deed))?;
            }
        }
        for &slot in self.slots() {
            let bag = self.journey.bag();
            let worn = bag.iter().find(|row| row.equipped && row.slot == slot);
            let least = worn.map_or(0, worth);
            let spare = bag.iter().filter(|row| !row.equipped && row.slot == slot);
            let spare =
                spare.filter(|row| row.identified && row.actions.contains(&ItemAction::Equip));
            let best = spare.max_by_key(|row| (worth(row), row.observed_id));
            if let Some(id) = best
                .filter(|row| worth(row) > least)
                .map(|row| row.observed_id)
            {
                self.try_to(Deed::Bag(BagAction::Equip(id)))?;
            }
        }
        Ok(())
    }

    // ---- walking and fighting

    /// Walks to within `near` of `to`, as far as known ways lead there. False if they do not.
    /// It gives up once the body stands still under an order, or has gone a long way without
    /// getting nearer or seeing anything new, however long either took.
    fn walk(&mut self, to: Pos, near: i32) -> Step<bool> {
        self.walk_on(to, near, false)
    }

    /// Like [`Self::walk`], but stops at once when `turn_back` is set and the traveller is too
    /// badly hurt to go on looking round below.
    fn walk_on(&mut self, to: Pos, near: i32, turn_back: bool) -> Step<bool> {
        const DETOUR: i64 = 400 * UNITS_PER_TILE as i64;
        let (mut best, mut known) = (i64::MAX, 0);
        let (mut gone, mut still, mut asked) = (0, 0, 0);
        loop {
            self.tend()?;
            if self.fight()? {
                asked = 0;
            }
            if turn_back && self.should_turn_back() {
                self.order(Command::Stop)?;
                return Ok(false);
            }
            let here = self.here();
            let left = apart(here, to);
            if left <= i64::from(near) {
                self.order(Command::Stop)?;
                return Ok(true);
            }
            let revision = self.journey.seen().character.land_revision;
            if left < best - i64::from(NEAR) || revision != known {
                (best, known) = (best.min(left), revision);
                gone = 0;
            }
            if gone > DETOUR || still > 3 {
                self.order(Command::Stop)?;
                return Ok(false);
            }
            if self.journey.seen().character.player.destination.is_none() {
                // The order has ended short of it. Asked twice from one place, it leads nowhere.
                if asked > 1 || !self.order(Command::MoveTo(to))? {
                    return Ok(false);
                }
                asked += 1;
            }
            self.pass(Doing::Walk, STRIDE)?;
            let went = apart(here, self.here());
            (gone, still) = (gone + went, if went == 0 { still + 1 } else { 0 });
            if went > 0 {
                asked = asked.min(1);
            }
        }
    }

    fn foes(&self) -> impl Iterator<Item = &goccha_sim::explore::CombatantView> {
        let here = self.here();
        let rows = self.journey.seen().objects.combatants.iter();
        rows.filter(move |c| {
            let close = apart(here, c.position) < i64::from(8 * UNITS_PER_TILE);
            c.observed_id != 0 && c.phase != Phase::Fallen && close
        })
    }

    /// Notes who winds up a blow or has just dealt one.
    fn beware(&mut self) {
        let here = self.here();
        let struck = self.journey.take_events().iter().any(|event| {
            use goccha_sim::explore::Cue::Hurt;
            matches!(
                event,
                Event::Combat {
                    observed_id: 0,
                    cue: Hurt,
                    ..
                }
            )
        });
        let nearest = self.foes().min_by_key(|c| apart(here, c.position));
        let nearest = nearest.filter(|_| struck).map(|c| c.observed_id);
        let winding = self
            .foes()
            .filter(|c| c.tell.is_some())
            .map(|c| c.observed_id);
        let new: Vec<u32> = winding.chain(nearest).collect();
        self.hostile.extend(new);
    }

    /// Fights whoever threatens until nobody does, the traveller is badly hurt, or neither has
    /// hurt the other for long. True if there was a fight.
    fn fight(&mut self) -> Step<bool> {
        self.beware();
        let mut eyes = Eyes::new(self.manner.reaction);
        let (mut fought, mut struck) = (false, false);
        let (mut facing, mut idle) = (None, 0);
        // What they do about the blow that is coming, until it has come.
        let mut minded = None;
        let mut dodge = None;
        let mut score = None;
        loop {
            let here = self.here();
            let foes = self
                .foes()
                .filter(|c| self.hostile.contains(&c.observed_id));
            let foe = foes.min_by_key(|c| (apart(here, c.position), c.observed_id));
            let Some(foe) = foe.map(|c| c.observed_id) else {
                break;
            };
            self.tend()?;
            if self.hurt(350) || self.should_turn_back() || idle > 20 * TICKS_PER_SECOND {
                break;
            }
            if !fought {
                self.order(Command::Stop)?;
            }
            fought = true;
            if facing != Some(foe) {
                (facing, eyes) = (Some(foe), Eyes::new(self.manner.reaction));
                minded = None;
                dodge = None;
            }
            let (sight, handle) = self.journey.look_at(foe, &mut eyes);
            let style = match (sight.warning(), minded) {
                (None, _) => {
                    dodge = None;
                    None
                }
                (Some(_), Some(style)) => Some(style),
                (Some(_), None) => Some(self.manner.answer(&mut self.chance)),
            };
            minded = style;
            let mut act = style.unwrap_or(Style::Stand).act(&sight);
            if style == Some(Style::Sidestep)
                && let Act::Walk(intent) = act
                && sight.warning().is_some()
            {
                let picked = *dodge.get_or_insert_with(|| self.clear_step(intent, &sight));
                act = match picked {
                    Some(dir) => Act::Walk(dir),
                    None if sight.can_strike() => Act::Strike,
                    None => Act::Walk(intent),
                };
            }
            let walk = match act {
                Act::Walk(intent) => intent,
                _ => MoveIntent::STOP,
            };
            self.order(Command::SetMove(walk))?;
            if let (Act::Strike, Some(id)) = (act, handle)
                && self.order(Command::Attack(id))?
                && !std::mem::replace(&mut struck, true)
            {
                // In the middle of a blow too.
                self.journey.close()?;
            }
            self.spent.outnumbered += u64::from(self.outnumbered());
            self.pass(Doing::Fight, 1)?;
            self.beware();
            let tally = &self.journey.tally;
            let now = Some((tally.blows_landed, tally.hits_taken));
            idle = if now == score { idle + 1 } else { 0 };
            score = now;
        }
        if fought {
            self.order(Command::SetMove(MoveIntent::STOP))?;
        }
        Ok(fought)
    }

    /// How far from `here` one can walk in `dir` before reaching rock or unseen ground, using only
    /// what the traveller has already seen of the floor.
    fn clearance(&self, dir: MoveIntent) -> i32 {
        let land = self.journey.land();
        let here = self.here();
        let long = apart(
            Pos {
                x: dir.x(),
                y: dir.y(),
            },
            Pos { x: 0, y: 0 },
        )
        .max(1);
        let walkable = |x: i32, y: i32| {
            land.get(&Pos { x, y }.cell())
                .is_some_and(|l| l.tile.walkable(l.corners))
        };
        const RADIUS: i32 = UNITS_PER_TILE / 3;
        const STEP: i32 = UNITS_PER_TILE / 8;
        const MOST: i32 = UNITS_PER_TILE;
        let (ux, uy) = (i64::from(dir.x()), i64::from(dir.y()));
        let mut clear = 0;
        for d in (STEP..=MOST).step_by(STEP as usize) {
            let cx = here.x + (ux * i64::from(d) / long) as i32;
            let cy = here.y + (uy * i64::from(d) / long) as i32;
            let fits = [
                (
                    cx + (ux * i64::from(RADIUS) / long) as i32,
                    cy + (uy * i64::from(RADIUS) / long) as i32,
                ),
                (
                    cx - (uy * i64::from(RADIUS) / long) as i32,
                    cy + (ux * i64::from(RADIUS) / long) as i32,
                ),
                (
                    cx + (uy * i64::from(RADIUS) / long) as i32,
                    cy - (ux * i64::from(RADIUS) / long) as i32,
                ),
            ]
            .into_iter()
            .all(|(x, y)| walkable(x, y));
            if !fits {
                break;
            }
            clear = d;
        }
        clear
    }

    /// Picks one escape direction for a warned blow where there is room to move, trying the other
    /// side or backing away when a wall stands on the nearer one. None when boxed in on every side.
    fn clear_step(&self, aside: MoveIntent, sight: &crate::sight::Sight) -> Option<MoveIntent> {
        let own = self.clearance(aside);
        if own >= UNITS_PER_TILE / 2 {
            return Some(aside);
        }
        let other = MoveIntent::new(-i64::from(aside.x()), -i64::from(aside.y()));
        let mut best = (own, aside);
        let alt = self.clearance(other);
        if alt > best.0 {
            best = (alt, other);
        }
        if best.0 < UNITS_PER_TILE / 2
            && let Some(off) = sight.offset()
        {
            let back = MoveIntent::new(i64::from(off.x), i64::from(off.y));
            let away = self.clearance(back);
            if away > best.0 {
                best = (away, back);
            }
        }
        (best.0 >= 3 * UNITS_PER_TILE / 8).then_some(best.1)
    }

    // ---- finding

    /// Takes whatever lies about, in the open, on the fallen, in chests and in sacks.
    fn gather(&mut self) -> Step<bool> {
        let mut found = false;
        loop {
            if self.should_turn_back() {
                return Ok(found);
            }
            let here = self.here();
            let objects = &self.journey.seen().objects;
            let lying = objects
                .items
                .iter()
                .filter(|i| i.visible)
                .map(|i| (i.observed_id, i.position));
            let bodies = objects
                .combatants
                .iter()
                .filter(|c| c.phase == Phase::Fallen);
            let bodies = bodies
                .filter_map(|c| Some((ObservedId(c.observed_id.try_into().ok()?), c.position)));
            let chests = objects.chests.iter().map(|c| (c.observed_id, c.position));
            let sacks = objects.sacks.iter().map(|s| (s.observed_id, s.position));
            let all = lying.chain(bodies).chain(chests).chain(sacks);
            let left = all.filter(|(id, _)| !self.done.contains(id));
            let next = left.min_by_key(|&(id, at)| (apart(here, at), id));
            let Some((id, at)) = next else {
                return Ok(found);
            };
            self.done.insert(id);
            found = true;
            if !self.walk_on(at, UNITS_PER_TILE * 9 / 10, true)? && self.should_turn_back() {
                return Ok(found);
            }
            if self.journey.query(Query::PickUp(id)).is_ok() {
                self.order(Command::PickUp(id))?;
                continue;
            }
            if self.journey.query(Query::Open(id)).is_ok() {
                self.order(Command::Open(id))?;
            }
            self.empty(id)?;
        }
    }

    /// Takes row by row all that there is room for.
    fn empty(&mut self, from: ObservedId) -> Step<()> {
        let mut left = BTreeSet::new();
        while let Ok(view) = self.journey.loot_view(from)? {
            let rows = view
                .items
                .iter()
                .filter(|row| row.actions.contains(&LootVerb::Take));
            let next = rows
                .map(|row| row.item.observed_id)
                .find(|id| !left.contains(id));
            let Some(id) = next else {
                break;
            };
            left.insert(id);
            self.try_to(Deed::Loot(from, LootAction::Row(id, LootVerb::Take)))?;
        }
        Ok(())
    }

    /// The nearest known spot from which more of the land is to be seen: above ground by the
    /// roads as long as there are any, or a round would take up to thirty times as long.
    fn edge(&self) -> Option<Cell> {
        let land = self.journey.land();
        let below = self.journey.below().is_some();
        let (xs, ys) = (land.keys().map(|c| c.x), land.keys().map(|c| c.y));
        let (left, top) = (xs.clone().min()? - 1, ys.clone().min()? - 1);
        let (wide, high) = (xs.max()? - left + 2, ys.max()? - top + 2);
        // The known cells in a frame of unknown ones. A map of cells takes many times as long.
        let mut known = vec![None; (wide * high) as usize];
        let index = |c: Cell| ((c.y - top) * wide + c.x - left) as usize;
        for (&c, l) in land {
            let road =
                l.tile.ground.is_road() || matches!(l.tile.ground, Ground::Footway | Ground::Dirt);
            known[index(c)] = Some((l.tile.walkable(l.corners), road));
        }
        let mut met = vec![false; known.len()];
        let here = self.here().cell();
        met[index(here)] = true;
        let mut queue = VecDeque::from([here]);
        let mut wild = None;
        while let Some(c) = queue.pop_front() {
            let open = neighbours(c).iter().any(|n| known[index(*n)].is_none());
            if open && !self.tried.contains(&c) {
                if below || known[index(c)].is_some_and(|(_, road)| road) {
                    return Some(c);
                }
                wild.get_or_insert(c);
            }
            for n in neighbours(c) {
                let i = index(n);
                if known[i].is_some_and(|(walkable, _)| walkable) && !met[i] {
                    met[i] = true;
                    queue.push_back(n);
                }
            }
        }
        wild
    }

    /// Sees a little more of the floor. False if there is no more to see.
    fn explore(&mut self) -> Step<bool> {
        self.explore_on(false)
    }

    fn explore_on(&mut self, turn_back: bool) -> Step<bool> {
        let Some(cell) = self.edge() else {
            return Ok(false);
        };
        self.tried.insert(cell);
        self.walk_on(cell.center(), NEAR, turn_back)?;
        Ok(true)
    }

    // ---- the goals

    /// Takes up and puts on what the departure left at the traveller's feet.
    fn set_out(&mut self) -> Step<()> {
        self.aim("taking up the departure's things")?;
        let near = |at: Pos, here: Pos| apart(at, here) < i64::from(4 * UNITS_PER_TILE);
        let here = self.here();
        let items = self.journey.seen().objects.items.iter();
        let kit: Vec<_> = items
            .filter(|i| near(i.position, here))
            .map(|i| (i.observed_id, i.position))
            .collect();
        for (id, at) in kit {
            self.walk(at, NEAR)?;
            self.order(Command::PickUp(id))?;
        }
        self.dress()?;
        self.gained.clear();
        self.found.clear();
        Ok(())
    }

    /// Goes from house to house until somebody met on the way trades, and stands before them.
    fn find_trader(&mut self) -> Step<ObservedId> {
        self.aim("looking for someone who trades")?;
        // They may be on their way or out of sight, so all doors are tried again.
        for _ in 0..PATIENCE {
            let mut asked: BTreeSet<Cell> = BTreeSet::new();
            loop {
                if let Some(id) = self.ask_around()? {
                    return Ok(id);
                }
                // A house is told from a tent by its walls, not by what it is for.
                let land = self.journey.land().values();
                let houses = land.filter(|l| l.tile.feature == Some(Feature::House));
                let new = houses.map(|l| l.cell).filter(|c| {
                    asked
                        .iter()
                        .all(|a| apart(a.center(), c.center()) > 4 * i64::from(UNITS_PER_TILE))
                });
                let here = self.here();
                let Some(house) = new.min_by_key(|c| (apart(c.center(), here), *c)) else {
                    break;
                };
                asked.insert(house);
                self.walk(house.center(), 2 * UNITS_PER_TILE)?;
            }
            self.pass(Doing::Rest, WAIT)?;
        }
        self.stuck("nobody trades")
    }

    /// Whoever in sight trades, once stood before.
    fn ask_around(&mut self) -> Step<Option<ObservedId>> {
        let people = self.journey.seen().objects.residents.iter();
        let near = people.filter(|p| p.visible);
        for (id, at, afar) in near
            .map(|p| (p.observed_id, p.position, p.name.is_empty()))
            .collect::<Vec<_>>()
        {
            if afar || matches!(self.journey.trade_view(id)?, Err(TradeRefusal::OutOfReach)) {
                self.walk(at, TRADE_REACH * 9 / 10)?;
            }
            if self.journey.trade_view(id)?.is_ok() {
                self.order(Command::Stop)?;
                return Ok(Some(id));
            }
        }
        Ok(None)
    }

    fn view(&self, with: ObservedId) -> Step<TradeView> {
        let view = self.journey.trade_view(with)?;
        view.map_err(|why| Stop::Defect(format!("the shop closed: {}", why.code())))
    }

    /// Fills up the supplies, sells what is spare, and gets what is better than what is worn.
    fn shop(&mut self) -> Step<()> {
        let with = self.find_trader()?;
        self.aim("trading")?;
        self.dress()?;
        self.stock_up(with)?;
        self.sell(with)?;
        self.better(with)?;
        self.stock_up(with)?;
        self.sell(with)
    }

    /// What the shop would take of all that is neither worn nor in stock.
    fn spare(&self, view: &TradeView) -> Vec<ObservedId> {
        let rows = view.bag.iter().filter(|row| row.refusal.is_none());
        let rows = rows.filter(|row| {
            let kept = STOCK.iter().find(|(kind, _)| *kind == row.item.appearance);
            kept.is_none_or(|&(kind, most)| self.count(kind) > most)
        });
        rows.map(|row| row.item.observed_id).collect()
    }

    fn sell(&mut self, with: ObservedId) -> Step<()> {
        while let Some(&id) = self.spare(&self.view(with)?).first() {
            self.try_to(Deed::Trade(with, TradeAction::Sell(id)))?;
        }
        Ok(())
    }

    /// Gets one piece of the shop for something spare, or else for money.
    fn get(&mut self, with: ObservedId, view: &TradeView, row: &TradeRow) -> Step<bool> {
        let id = row.item.observed_id;
        let agreed = |piece: &ObservedId| self.journey.terms(with, *piece, &[id]).is_ok();
        if let Some(piece) = self.spare(view).into_iter().find(agreed) {
            return self.buy(row, Deed::Exchange(with, piece, vec![id]));
        }
        Ok(row.refusal.is_none() && self.buy(row, Deed::Trade(with, TradeAction::Buy(id)))?)
    }

    fn buy(&mut self, row: &TradeRow, deed: Deed) -> Step<bool> {
        let bought = self.try_to(deed)?;
        *self.bought.entry(row.item.name.clone()).or_insert(0) += u32::from(bought);
        Ok(bought)
    }

    fn stock_up(&mut self, with: ObservedId) -> Step<()> {
        for (want, most) in STOCK {
            while self.count(want) < most {
                let view = self.view(with)?;
                let row = view.shop.iter().find(|r| r.item.appearance == want);
                let Some(row) = row else {
                    break;
                };
                if !self.get(with, &view, row)? {
                    break;
                }
            }
        }
        Ok(())
    }

    /// Gets the best piece there is money for, giving the worn one in part payment if need be,
    /// and puts it on.
    fn better(&mut self, with: ObservedId) -> Step<()> {
        for &slot in self.slots() {
            let mut bag = self.journey.bag().iter();
            let worn = bag.find(|row| row.equipped && row.slot == slot);
            let (old, least) = (worn.map(|row| row.observed_id), worn.map_or(0, worth));
            let view = self.view(with)?;
            let rows = view.shop.iter().filter(|r| r.item.slot == slot);
            let mut rows: Vec<_> = rows.filter(|r| worth(&r.item) > least).collect();
            rows.sort_by_key(|r| std::cmp::Reverse((worth(&r.item), r.item.observed_id)));
            for row in rows {
                if self.get(with, &view, row)? {
                    break;
                }
                // Worn gear comes off before it can be given for anything.
                let goods = vec![row.item.observed_id];
                if let Some(old) = old
                    && self.try_to(Deed::Bag(BagAction::Unequip(old)))?
                    && self.journey.terms(with, old, &goods).is_ok()
                {
                    self.buy(row, Deed::Exchange(with, old, goods))?;
                    break;
                }
                self.dress()?;
            }
            self.dress()?;
        }
        Ok(())
    }

    /// Uses the salves and catches their breath. Wounds close by themselves within hours, which is
    /// not waited for: the next round begins with what the salves left.
    fn rest(&mut self) -> Step<()> {
        self.aim("resting")?;
        for _ in 0..PATIENCE {
            if !self.hurt(900) {
                break;
            }
            self.pass(Doing::Rest, WAIT)?;
            self.tend()?;
        }
        Ok(())
    }

    /// Finds a way down to where they have not been yet, and takes it. Whether a place seen from
    /// afar is one shows from close by.
    fn go_down(&mut self) -> Step<Cell> {
        self.aim("looking for a way down")?;
        loop {
            let here = self.here();
            let land = self.journey.land();
            let known = self.journey.seen().character.entities.iter();
            let new = known.filter(|e| {
                let place = matches!(e.kind, EntityKind::DungeonEntrance | EntityKind::Landmark);
                let shaft = land
                    .get(&e.position.cell())
                    .is_some_and(|l| l.tile.feature == Some(Feature::Shaft));
                place && !shaft && !self.been.contains(&(e.id, e.kind))
            });
            let next = new.min_by_key(|e| (apart(here, e.position), e.id));
            let Some((id, kind, at)) = next.map(|e| (e.id, e.kind, e.position)) else {
                if self.explore()? {
                    continue;
                }
                return self.stuck("no way down anywhere");
            };
            self.been.insert((id, kind));
            let there = self.walk(at, NEAR)? && kind == EntityKind::DungeonEntrance;
            let shaft = self
                .journey
                .land()
                .get(&at.cell())
                .is_some_and(|l| l.tile.feature == Some(Feature::Shaft));
            let mouth = self.here().cell();
            if there && !shaft && self.order(Command::UseStairs)? {
                self.tried.clear();
                // Land remembered from before: another way into a place they have been to.
                if self.journey.land().values().all(|l| l.visible) {
                    return Ok(mouth);
                }
                self.come_up()?;
                self.aim("looking for another way down")?;
            }
        }
    }

    /// Goes through the floor, until all is seen or it gets too dangerous.
    fn look_below(&mut self) -> Step<Turn> {
        self.aim("looking round below")?;
        let entered = self.here().cell();
        let mut left = false;
        loop {
            left |= self.here().cell() != entered;
            if self.should_turn_back() {
                return Ok(Turn::Hurt);
            }
            if self.gather()? {
                continue;
            }
            if !self.explore_on(true)? {
                if !left && !self.tried.is_empty() {
                    return self.stuck("not a step leads on");
                }
                return Ok(Turn::Explored);
            }
        }
    }

    fn further_down(&mut self) -> Step<bool> {
        self.goal = "looking for the next floor down".into();
        loop {
            let mut ways = self.journey.stairs().iter();
            if let Some(at) = ways.find(|s| s.leads == Leads::Down).map(|s| s.at) {
                return Ok(self.walk(at, NEAR)? && self.order(Command::UseStairs)?);
            }
            if !self.explore()? {
                return Ok(false);
            }
        }
    }

    fn come_up(&mut self) -> Step<()> {
        self.aim("coming back up")?;
        for _ in 0..20 {
            if self.journey.below().is_none() {
                self.tried.clear();
                return Ok(());
            }
            let at = loop {
                let ways = self.journey.stairs().iter();
                if let Some(at) = ways
                    .filter(|s| s.leads != Leads::Down)
                    .max_by_key(|s| s.outside)
                    .map(|s| s.at)
                {
                    break at;
                }
                if !self.explore()? {
                    return self.stuck("no way up");
                }
            };
            self.walk(at, NEAR)?;
            self.order(Command::UseStairs)?;
        }
        self.stuck("the way up is not to be reached")
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Of a hundred blows seen coming they step out of the way of as many as asked for.
    #[test]
    fn as_many_blows_are_stepped_aside_from_as_asked_for() {
        const BLOWS: u32 = 20_000;
        for dodges in [0, 1, 30, 75, 100] {
            let manner = Manner { dodges, ..PLAIN };
            let mut chance = Draw(7);
            let answers = (0..BLOWS).map(|_| manner.answer(&mut chance));
            let steps = answers.filter(|&own| own == Style::Sidestep).count() as u32;
            let due = BLOWS * u32::from(dodges) / 100;
            let most_off = if [0, 100].contains(&dodges) {
                0
            } else {
                BLOWS / 100
            };
            assert!(
                steps.abs_diff(due) <= most_off,
                "{dodges}: {steps} of {BLOWS}"
            );
        }
    }
}
