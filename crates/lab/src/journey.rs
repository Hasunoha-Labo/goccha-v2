//! A journey in someone's hands. They hear what a client is told and give the orders a client
//! gives. The world stays in here, where every order is held against what must always be true:
//! what the screen offers is taken, a refusal changes nothing, and nothing and no money is lost,
//! doubled, mended or merged on the way. With a second world that is saved and loaded now and
//! then, and never hears of an order that was refused, both have to go on alike.
use crate::play::{Ask, Seen};
use crate::sight::{Eyes, Sight};
use goccha_sim::explore::definitions::content::Rules;
use goccha_sim::explore::{
    Audit, BagAction, BagRefusal, CalendarTime, CarriedItem, Cell, CombatantKind, Command, Cue,
    Defeat, EntranceKind, Event, ItemAction, LandView, Lifecycle, LootAction, LootRefusal,
    LootVerb, LootView, MAX_TICKS_PER_ADVANCE, ObservedId, Permit, Query, SourceView, Stair,
    TICK_MICROS, TradeAction, TradeRefusal, TradeRow, TradeView, VitalsView, World,
};
use std::collections::{BTreeMap, BTreeSet};

/// Whatever a player can tell the game to do.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Deed {
    Command(Command),
    Bag(BagAction),
    Loot(ObservedId, LootAction),
    Trade(ObservedId, TradeAction),
    /// One piece of a row of the bag for these rows of the shop.
    Exchange(ObservedId, ObservedId, Vec<ObservedId>),
    Rescue,
}

/// The game broke one of its own promises.
pub type Defect = String;
/// What the game answered. A refusal always has a reason, as the screen words it.
pub type Answer = Result<(), String>;
/// Saves a world and loads it again. Also gives what was written.
pub type Reopen<'a> = &'a dyn Fn(&World) -> Result<(World, Vec<u8>), String>;
/// Is shown the journey after every order that was taken and whenever time has passed.
pub type Watch<'a> = &'a dyn Fn(&Journey) -> Result<(), Defect>;

/// All a client is told at one instant, but the land.
#[derive(Clone, Debug, PartialEq)]
struct Told {
    seen: Seen,
    vitals: Option<VitalsView>,
    money: Option<u64>,
    stairs: Vec<Stair>,
    below: Option<EntranceKind>,
    calendar: CalendarTime,
    sources: Vec<SourceView>,
    ground: Result<LootView, LootRefusal>,
}

fn told(world: &World) -> Told {
    Told {
        seen: Seen {
            character: world.observe(),
            objects: world.objects(),
        },
        vitals: world.vitals(),
        money: world.money(),
        stairs: world.stairs(),
        below: world.place_below(),
        calendar: world.calendar(),
        sources: world.query_sources(),
        ground: world.query_ground(),
    }
}

/// All that a bag row tells of one piece, whichever stack it is in.
type Piece<'a> = (&'a str, &'a str, bool, Option<(u32, u32)>, Option<&'a str>);

/// How many of each there are in the bag.
fn carried(told: &Told) -> BTreeMap<Piece<'_>, u32> {
    let mut pieces = BTreeMap::new();
    for row in &told.seen.objects.bag.items {
        let made_of = row.material.as_deref();
        let piece = (
            &*row.name,
            &*row.appearance,
            row.identified,
            row.durability.map(|d| (d.left, d.whole)),
            made_of,
        );
        *pieces.entry(piece).or_insert(0) += row.count;
    }
    pieces
}

fn lying(told: &Told) -> BTreeSet<ObservedId> {
    let items = told.seen.objects.items.iter();
    items.map(|item| item.observed_id).collect()
}

/// Counted from what the traveller is told alone.
#[derive(Clone, Debug, Default, PartialEq, Eq, serde::Serialize)]
pub struct Tally {
    pub blows_landed: u32,
    pub hits_taken: u32,
    pub health_lost: u32,
    pub felled: u32,
    pub coins_earned: u64,
    pub coins_spent: u64,
    pub coins_for_rescue: u64,
    /// Durability lost by worn gear, in hundredths of a point.
    pub wear: u32,
    pub supplies_used: u32,
    /// Of the blows and the felled, by the id of the kind of creature.
    pub versus: BTreeMap<String, Versus>,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, serde::Serialize)]
pub struct Versus {
    pub blows_landed: u32,
    pub hits_taken: u32,
    pub felled: u32,
}

impl Tally {
    /// Adds the blows and the felled of one stretch. `kind` names the kind of a creature, and gives
    /// None for anybody else. A blow between two others is none of the traveller's, though they see
    /// it: whoever hits tells so just before whoever is hurt.
    fn count(&mut self, events: &[Event], kind: impl Fn(u32) -> Option<String>) {
        let cues = events.iter().map(|event| match event {
            Event::Combat {
                observed_id, cue, ..
            } => Some((*observed_id, *cue)),
            _ => None,
        });
        let cues: Vec<_> = cues.collect();
        let mut versus = |id, of: fn(&mut Versus) -> &mut u32| {
            let row = kind(id).map(|kind| self.versus.entry(kind).or_default());
            row.map(|row| *of(row) += 1).is_some()
        };
        for (n, cue) in cues.iter().enumerate() {
            match (cue, cues.get(n + 1).copied().flatten()) {
                (Some((0, Cue::Hit)), next) => {
                    self.blows_landed += 1;
                    if let Some((foe, Cue::Hurt)) = next {
                        versus(foe, |v| &mut v.blows_landed);
                    }
                }
                (Some((0, Cue::Hurt)), _) => self.hits_taken += 1,
                (Some((foe, Cue::Hit)), Some((0, Cue::Hurt))) => {
                    versus(*foe, |v| &mut v.hits_taken);
                }
                (Some((id @ 1.., Cue::Fall)), _) => {
                    self.felled += u32::from(versus(*id, |v| &mut v.felled));
                }
                _ => {}
            }
        }
    }

    /// What was added to `before`.
    pub fn since(&self, before: &Self) -> Self {
        let versus = self.versus.iter().map(|(kind, now)| {
            let was = before.versus.get(kind).copied().unwrap_or_default();
            let since = Versus {
                blows_landed: now.blows_landed - was.blows_landed,
                hits_taken: now.hits_taken - was.hits_taken,
                felled: now.felled - was.felled,
            };
            (kind.clone(), since)
        });
        Self {
            versus: versus.collect(),
            blows_landed: self.blows_landed - before.blows_landed,
            hits_taken: self.hits_taken - before.hits_taken,
            health_lost: self.health_lost - before.health_lost,
            felled: self.felled - before.felled,
            coins_earned: self.coins_earned - before.coins_earned,
            coins_spent: self.coins_spent - before.coins_spent,
            coins_for_rescue: self.coins_for_rescue - before.coins_for_rescue,
            wear: self.wear - before.wear,
            supplies_used: self.supplies_used - before.supplies_used,
        }
    }
}

pub struct Journey<'a> {
    world: World,
    rules: &'a Rules,
    /// The same journey, closed and opened again at every [`Journey::close`], and spared every
    /// order that is refused. There is none before the first of either: it would be no other.
    twin: Option<World>,
    reopen: Option<Reopen<'a>>,
    audit: Audit,
    now: Told,
    land: BTreeMap<Cell, LandView>,
    revision: u64,
    events: Vec<Event>,
    /// The bag's offers have not been tried since it changed.
    untried: bool,
    watch: Option<Watch<'a>>,
    /// What the traveller put down and has not taken up again, and how often they had changed
    /// floors by then.
    put_down: BTreeMap<ObservedId, u32>,
    moves: u32,
    pub tally: Tally,
}

fn carry_out(world: &mut World, deed: &Deed, rules: &Rules) -> Answer {
    fn code<T, E>(answer: Result<T, E>, code: impl Fn(E) -> String) -> Answer {
        answer.map(|_| ()).map_err(code)
    }
    match deed {
        Deed::Command(it) => code(world.apply(*it), |e| format!("{e:?}")),
        Deed::Bag(it) => code(world.bag_action(*it), |e| e.code().into()),
        Deed::Loot(from, it) => code(world.loot_action(*from, *it), |e| e.code().into()),
        Deed::Trade(with, it) => code(world.trade(*with, *it), |e| e.code().into()),
        Deed::Exchange(with, piece, goods) => {
            code(world.exchange(*with, *piece, goods), |e| e.code().into())
        }
        Deed::Rescue => code(world.rescue(rules), |e| e.code().into()),
    }
}

/// What tells one piece from another: its name, which has the material of a known piece in it,
/// its look and its wear.
type Kind = (String, String, Option<(u32, u32)>);

fn kind(item: &CarriedItem) -> Kind {
    let left = item.durability.map(|d| (d.left, d.whole));
    (item.name.clone(), item.appearance.clone(), left)
}

/// How many pieces of each kind there are.
fn pieces(rows: &[TradeRow]) -> BTreeMap<Kind, i64> {
    let mut pieces = BTreeMap::new();
    for TradeRow { item, .. } in rows {
        *pieces.entry(kind(item)).or_insert(0) += i64::from(item.count);
    }
    pieces
}

fn grams(view: &TradeView) -> u64 {
    let rows = view.shop.iter().chain(&view.bag);
    rows.map(|row| u64::from(row.item.weight_g)).sum()
}

/// How many more of each kind there are in `is` than in `was`, where it is not the same.
fn change(was: &[TradeRow], is: &[TradeRow]) -> BTreeMap<Kind, i64> {
    let (was, mut change) = (pieces(was), pieces(is));
    for (kind, count) in was {
        *change.entry(kind).or_insert(0) -= count;
    }
    change.retain(|_, by| *by != 0);
    change
}

/// A deal with the shop as it was shown beforehand.
struct Deal {
    with: ObservedId,
    was: TradeView,
    /// One piece of each of these rows of the bag goes, and one of each of these of the shop
    /// comes.
    gives: Vec<ObservedId>,
    gets: Vec<ObservedId>,
    /// What the traveller pays, and is paid.
    out: u64,
    back: u64,
}

impl<'a> Journey<'a> {
    pub fn new(world: World, rules: &'a Rules, reopen: Option<Reopen<'a>>) -> Result<Self, Defect> {
        let audit = world.audit().map_err(|e| format!("conservation: {e}"))?;
        let mut journey = Self {
            twin: None,
            reopen,
            now: told(&world),
            audit,
            rules,
            land: BTreeMap::new(),
            revision: 0,
            events: Vec::new(),
            untried: true,
            watch: None,
            put_down: BTreeMap::new(),
            moves: 0,
            tally: Tally::default(),
            world,
        };
        journey.learn();
        Ok(journey)
    }

    pub fn watched(mut self, watch: Watch<'a>) -> Self {
        self.watch = Some(watch);
        self
    }

    /// The same journey from here on, for trying what this one shall not do. Nobody watches it,
    /// and with `reopen` it can be closed.
    pub fn fork<'b>(&self, reopen: Option<Reopen<'b>>) -> Journey<'b>
    where
        'a: 'b,
    {
        Journey {
            world: self.world.clone(),
            rules: self.rules,
            twin: None,
            reopen,
            audit: self.audit.clone(),
            now: self.now.clone(),
            land: self.land.clone(),
            revision: self.revision,
            events: Vec::new(),
            untried: self.untried,
            watch: None,
            put_down: self.put_down.clone(),
            moves: self.moves,
            tally: self.tally.clone(),
        }
    }

    /// Whether the game would take this order now.
    pub fn would(&self, deed: &Deed) -> bool {
        // It takes hours of the game to try, and a glance to know.
        if *deed == Deed::Rescue {
            return self.defeat().is_some();
        }
        carry_out(&mut self.world.clone(), deed, self.rules).is_ok()
    }

    /// What can be looked into from here, or could from nearer by.
    pub fn sources(&self) -> &[SourceView] {
        &self.now.sources
    }

    /// The rows of [`Journey::loot_view`], without trying what they offer.
    pub fn look_into(&self, from: ObservedId) -> Option<LootView> {
        self.world.query_loot(from).ok()
    }

    /// The rows of [`Journey::trade_view`], without trying what they offer.
    pub fn offers(&self, with: ObservedId) -> Option<TradeView> {
        self.world.query_trade(with).ok()
    }

    /// What the traveller put down and has not taken up again, and whether they have been on this
    /// floor ever since.
    pub fn put_down(&self) -> Vec<(ObservedId, bool)> {
        let all = self.put_down.iter();
        all.map(|(&id, &moves)| (id, moves == self.moves)).collect()
    }

    pub fn seen(&self) -> &Seen {
        &self.now.seen
    }

    pub fn bag(&self) -> &[CarriedItem] {
        &self.now.seen.objects.bag.items
    }

    pub fn vitals(&self) -> Option<VitalsView> {
        self.now.vitals
    }

    pub fn money(&self) -> u64 {
        self.now.money.unwrap_or(0)
    }

    pub fn stairs(&self) -> &[Stair] {
        &self.now.stairs
    }

    /// The kind of place the traveller is below, or None above ground.
    pub fn below(&self) -> Option<EntranceKind> {
        self.now.below
    }

    /// The own health and the most of it. Without a body nothing can be hurt.
    pub fn health(&self) -> (u16, u16) {
        let mut rows = self.now.seen.objects.combatants.iter();
        let me = rows.find(|c| c.observed_id == 0);
        me.and_then(|c| c.health).unwrap_or((1, 1))
    }

    /// What the world was made from. No player learns it.
    pub(crate) fn seed(&self) -> u64 {
        self.world.seed()
    }

    /// All the traveller knows of this floor.
    pub fn land(&self) -> &BTreeMap<Cell, LandView> {
        &self.land
    }

    pub fn query(&self, query: Query) -> Answer {
        self.world.query(query).map_err(|e| format!("{e:?}"))
    }

    /// What the shop would answer to this piece for these goods.
    pub fn terms(&self, with: ObservedId, piece: ObservedId, goods: &[ObservedId]) -> Answer {
        let terms = self.world.query_exchange(with, piece, goods);
        let refusal = terms.map_or_else(Some, |terms| terms.refusal);
        refusal.map_or(Ok(()), |why| Err(why.code().into()))
    }

    pub fn defeat(&self) -> Option<Defeat> {
        self.world.query_rescue(self.rules).ok()
    }

    /// What has happened since this was last asked.
    pub fn take_events(&mut self) -> Vec<Event> {
        std::mem::take(&mut self.events)
    }

    /// The fighter's look at one opponent.
    pub(crate) fn look_at(&self, foe: u32, eyes: &mut Eyes) -> (Sight, Option<ObservedId>) {
        let mut seen = self.now.seen.clone();
        let two = |id: u32| id == 0 || id == foe;
        seen.objects.combatants.retain(|c| two(c.observed_id));
        eyes.look(&seen, &mut Ask::new(&self.world))
    }

    /// What the shop shows. Every price without a refusal is tried on a copy of the world, and
    /// every refusal too.
    pub fn trade_view(&self, with: ObservedId) -> Result<Result<TradeView, TradeRefusal>, Defect> {
        let view = match self.world.query_trade(with) {
            Ok(view) => view,
            Err(why) => return Ok(Err(why)),
        };
        let buy = |id| TradeAction::Buy(id);
        let sell = |id| TradeAction::Sell(id);
        let rows = view.shop.iter().map(|row| (row, buy(row.item.observed_id)));
        let rows = rows.chain(view.bag.iter().map(|row| (row, sell(row.item.observed_id))));
        for (row, action) in rows {
            let deed = Deed::Trade(with, action);
            let shown = row.refusal.map_or(Ok(()), |r| Err(r.code().into()));
            self.try_out(&deed, |answer| *answer == shown)?;
        }
        Ok(Ok(view))
    }

    /// What lies in a chest, a sack or on a body, with every offer tried the same way.
    pub fn loot_view(&self, from: ObservedId) -> Result<Result<LootView, LootRefusal>, Defect> {
        let view = match self.world.query_loot(from) {
            Ok(view) => view,
            Err(why) => return Ok(Err(why)),
        };
        let bag = &self.now.seen.objects.bag;
        for row in &view.items {
            let too_heavy = bag.weight_g.saturating_add(row.item.weight_g) > bag.max_weight_g;
            for &verb in &row.actions {
                let deed = Deed::Loot(from, LootAction::Row(row.item.observed_id, verb));
                // Only what the bag and the body show already: no room, too heavy, no need.
                let plain = |why: &str| {
                    why == LootRefusal::NoSpace.code()
                        || (too_heavy && why == LootRefusal::TooHeavy.code())
                        || (verb == LootVerb::TakeUse && why == LootRefusal::NoEffect.code())
                };
                self.try_out(&deed, |answer| {
                    answer.as_ref().err().is_none_or(|e| plain(e))
                })?;
            }
        }
        // Of nothing there is nothing to take, and no reason is owed.
        if !view.items.is_empty() {
            let shown = view
                .take_all_blocked
                .map_or(Ok(()), |r| Err(r.code().into()));
            self.try_out(&Deed::Loot(from, LootAction::TakeAll), |a| *a == shown)?;
        }
        Ok(Ok(view))
    }

    /// A row of the bag may refuse what it offers only for a reason the player has in sight:
    /// nothing to heal or mend, no room for what comes off, or their own fall.
    fn try_bag(&self) -> Result<(), Defect> {
        for row in self.bag() {
            for &action in &row.actions {
                let id = row.observed_id;
                let (deed, reason) = match action {
                    ItemAction::Equip => (BagAction::Equip(id), Some(BagRefusal::NoSpace)),
                    ItemAction::Unequip => (BagAction::Unequip(id), Some(BagRefusal::NoSpace)),
                    ItemAction::Rotate => (BagAction::Rotate(id), Some(BagRefusal::NoSpace)),
                    ItemAction::Use => (BagAction::Use(id), Some(BagRefusal::NoEffect)),
                    // A mended piece may take more cells than its broken half.
                    ItemAction::Repair => (BagAction::Repair(id), Some(BagRefusal::NoSpace)),
                    ItemAction::Identify => (BagAction::Identify(id), None),
                    ItemAction::IdentifyScroll => (BagAction::IdentifyScroll(id), None),
                    ItemAction::Drop => (BagAction::Drop(id), None),
                    // To which cell is for the player to say.
                    ItemAction::Move => continue,
                };
                let fallen = self.health().0 == 0;
                let reason = if fallen {
                    Some(BagRefusal::Fallen)
                } else {
                    reason
                };
                let reason = reason.map(BagRefusal::code);
                self.try_out(&Deed::Bag(deed), |answer| {
                    answer
                        .as_ref()
                        .err()
                        .is_none_or(|e| Some(e.as_str()) == reason)
                })?;
            }
        }
        Ok(())
    }

    /// `fits` says whether the answer is what the screen made one expect.
    fn try_out(&self, deed: &Deed, fits: impl Fn(&Answer) -> bool) -> Result<(), Defect> {
        let mut trial = self.world.clone();
        let answer = carry_out(&mut trial, deed, self.rules);
        if !fits(&answer) {
            return Err(self.defect(format!("{deed:?} is offered and answered with {answer:?}")));
        }
        let touched = || told(&trial) != self.now || trial.gauges() != self.world.gauges();
        if answer.is_err() && touched() {
            return Err(self.defect(format!("{deed:?} was refused and changed something")));
        }
        Ok(())
    }

    fn defect(&self, what: String) -> Defect {
        format!("tick {}: {what}", self.now.seen.tick())
    }

    /// Whatever this order uses up: one of the row it names, here or where it lies, or the scroll
    /// or kit it needs.
    fn permit(&self, deed: &Deed) -> Option<Permit> {
        let tool = |effect: &str| {
            let mut rows = self.bag().iter();
            rows.find(|row| row.appearance == effect)
                .map(|row| row.observed_id)
        };
        let row = match deed {
            Deed::Bag(BagAction::Use(id)) => Some(*id),
            Deed::Bag(BagAction::IdentifyScroll(_)) => tool("scroll_identify"),
            Deed::Bag(BagAction::Repair(_)) => tool("repair_kit"),
            Deed::Loot(_, LootAction::Row(id, LootVerb::TakeUse)) => {
                return self.world.permit(Lifecycle::ConsumeFound(*id));
            }
            _ => None,
        };
        self.world.permit(Lifecycle::Consume(row?))
    }

    /// Saves and loads the twin, if this journey can be closed, and compares all there is of both
    /// worlds, told or not. What a save leaves out is found here before anything comes of it. Only
    /// the living can save.
    pub fn close(&mut self) -> Result<(), Defect> {
        if let Some(reopen) = self.reopen {
            let (twin, _) = reopen(self.twin.as_ref().unwrap_or(&self.world))?;
            if twin != self.world {
                return Err(self.defect("a loaded journey is not the one that was saved".into()));
            }
            self.twin = Some(twin);
        }
        Ok(())
    }

    /// The journey that was never closed and the one that was have to leave the same record. False
    /// if there is no second one yet.
    pub fn compare_records(&self) -> Result<bool, Defect> {
        let Some((twin, reopen)) = self.twin.as_ref().zip(self.reopen) else {
            return Ok(false);
        };
        if reopen(twin)?.1 != reopen(&self.world)?.1 {
            return Err(self.defect("a loaded journey is saved as another".into()));
        }
        Ok(true)
    }

    /// What the shop shows of this deed: its price and what changes hands. None for no trade, and
    /// for one the shop has no price for.
    fn deal(&self, deed: &Deed) -> Option<Deal> {
        let deal = |with, gives: &[_], gets: &[_], out, back| {
            let (gives, gets) = (gives.to_vec(), gets.to_vec());
            let was = self.world.query_trade(with).ok()?;
            Some(Deal {
                with,
                was,
                gives,
                gets,
                out,
                back,
            })
        };
        match deed {
            &Deed::Trade(with, action) => {
                let view = self.world.query_trade(with).ok()?;
                let price = |rows: &[TradeRow], id| {
                    let mut rows = rows.iter();
                    rows.find(|row| row.item.observed_id == id)?.price_money
                };
                match action {
                    TradeAction::Sell(id) => deal(with, &[id], &[], 0, price(&view.bag, id)?),
                    TradeAction::Buy(id) | TradeAction::BuyTo(id, ..) => {
                        deal(with, &[], &[id], price(&view.shop, id)?, 0)
                    }
                }
            }
            Deed::Exchange(with, piece, goods) => {
                let terms = self.world.query_exchange(*with, *piece, goods).ok()?;
                let (out, back) = (terms.goods_money, terms.price_money);
                deal(*with, &[*piece], goods, out, back)
            }
            _ => None,
        }
    }

    /// Gives the order, and answers as the game does.
    pub fn act(&mut self, deed: Deed) -> Result<Answer, Defect> {
        if self.untried {
            self.try_bag()?;
            self.untried = false;
        }
        let expected = match deed {
            Deed::Command(Command::Attack(id)) => Some(self.query(Query::Attack(id))),
            Deed::Command(Command::UseStairs) => Some(self.query(Query::UseStairs)),
            Deed::Command(Command::PickUp(id)) => Some(self.query(Query::PickUp(id))),
            Deed::Command(Command::Open(id)) => Some(self.query(Query::Open(id))),
            Deed::Exchange(with, piece, ref goods) => Some(self.terms(with, piece, goods)),
            _ => None,
        };
        let deal = self.deal(&deed);
        let defeat = matches!(deed, Deed::Rescue)
            .then(|| self.defeat())
            .flatten();
        let permit = self.permit(&deed);
        // Steering handles nothing, and is given anew at every tick of a fight.
        let steers = matches!(deed, Deed::Command(Command::SetMove(_)));
        if !steers {
            let sound = self.audit.check_later(&self.world);
            sound.map_err(|e| self.defect(format!("before {deed:?}: conservation: {e}")))?;
        }
        let uses = matches!(
            deed,
            Deed::Bag(BagAction::Use(_)) | Deed::Loot(_, LootAction::Row(_, LootVerb::TakeUse))
        );
        let mends = uses || matches!(deed, Deed::Bag(BagAction::Repair(_)));
        let wear = (!steers && !mends).then(|| self.world.gauges());
        let spends = permit.is_some();
        // Only the fallen are refused a step, and to copy a world for each step takes long.
        let was = (!steers || self.health().0 == 0).then(|| self.world.clone());
        let answer = carry_out(&mut self.world, &deed, self.rules);
        if wear.is_some_and(|wear| wear != self.world.gauges()) {
            return Err(self.defect(format!("{deed:?} wore or mended something")));
        }
        // All of it, told or not, and whatever may come of it later.
        if answer.is_err() && was.as_ref() != Some(&self.world) {
            return Err(self.defect(format!("{deed:?} was refused and changed something")));
        }
        if expected.is_some_and(|expected| expected != answer) {
            return Err(self.defect(format!("{deed:?} was not answered as asked: {answer:?}")));
        }
        if !steers {
            let sound = match permit {
                Some(permit) => self
                    .audit
                    .check_permitted(&self.world, permit, answer.is_ok()),
                // A rescue lets hours pass.
                None => self.audit.check_later(&self.world),
            };
            sound.map_err(|e| self.defect(format!("after {deed:?}: conservation: {e}")))?;
        }
        if let Some(twin) = &mut self.twin {
            // It is asked as well, but never hears of an order that is refused.
            let other = match answer {
                Ok(()) => carry_out(twin, &deed, self.rules),
                Err(_) => carry_out(&mut twin.clone(), &deed, self.rules),
            };
            if other != answer {
                return Err(
                    self.defect(format!("{deed:?} after a load: {other:?}, not {answer:?}"))
                );
            }
        }
        if answer.is_err() && self.reopen.is_some() && self.twin.is_none() {
            self.twin = was;
        }
        let before = std::mem::replace(&mut self.now, told(&self.world));
        let trades = deal.is_some();
        self.accounts(
            &deed,
            &before,
            deal.filter(|_| answer.is_ok()),
            defeat.clone(),
        )?;
        if answer.is_ok() && !(trades || spends || defeat.is_some()) {
            self.found_again(&deed, &before)?;
        }
        self.settle(&before, mends)?;
        if answer.is_ok() && uses {
            self.tally.supplies_used += 1;
        }
        if answer.is_ok() {
            match &deed {
                Deed::Command(Command::PickUp(id) | Command::PickUpTo(id, ..)) => {
                    self.put_down.remove(id);
                }
                Deed::Command(Command::UseStairs) | Deed::Rescue => self.moves += 1,
                _ => {}
            }
        }
        if answer.is_ok() && !steers {
            self.show()?;
        }
        Ok(answer)
    }

    fn show(&self) -> Result<(), Defect> {
        self.watch.map_or(Ok(()), |watch| watch(self))
    }

    /// Whatever left the bag, and was neither used up nor traded, lies within reach and can be
    /// taken up again, piece by piece, until the bag is as it was.
    fn found_again(&mut self, deed: &Deed, before: &Told) -> Result<(), Defect> {
        // By their looks: what the traveller learns of a piece changes all else a row tells.
        let looks = |told: &Told| {
            let mut looks = BTreeMap::<_, u32>::new();
            for row in &told.seen.objects.bag.items {
                *looks.entry(row.appearance.clone()).or_default() += row.count;
            }
            looks
        };
        let (had, has) = (looks(before), looks(&self.now));
        if had.iter().all(|(look, n)| has.get(look) >= Some(n)) {
            return Ok(());
        }
        let (was, is) = (lying(before), lying(&self.now));
        let new: Vec<_> = is.difference(&was).copied().collect();
        let mut trial = self.world.clone();
        for &id in &new {
            if let Err(why) = trial.apply(Command::PickUp(id)) {
                let what = format!("{deed:?}: what it put down cannot be taken up: {why:?}");
                return Err(self.defect(what));
            }
        }
        if carried(&told(&trial)) != carried(before) {
            return Err(self.defect(format!("{deed:?}: not all it put down is to be found")));
        }
        let moves = self.moves;
        self.put_down.extend(new.into_iter().map(|id| (id, moves)));
        Ok(())
    }

    /// The money and the pieces of a trade, and what a rescue took.
    fn accounts(
        &mut self,
        deed: &Deed,
        before: &Told,
        deal: Option<Deal>,
        defeat: Option<Defeat>,
    ) -> Result<(), Defect> {
        let (had, has) = (before.money.unwrap_or(0), self.money());
        if let Some(defeat) = defeat {
            if had - has != defeat.paid_money {
                return Err(self.defect(format!(
                    "a rescue for {} took {}",
                    defeat.paid_money,
                    had - has
                )));
            }
            self.tally.coins_for_rescue += had - has;
            let kept = before.seen.objects.bag.items.iter();
            let kept = kept.filter(|row| !defeat.left.contains(&row.observed_id));
            let whole = |row: &&CarriedItem| {
                self.bag().iter().any(|now| {
                    let same = now.observed_id == row.observed_id && now.count == row.count;
                    same && now.durability == row.durability
                })
            };
            if kept.clone().count() != self.bag().len() || !kept.clone().all(|row| whole(&row)) {
                return Err(self.defect("a rescue changed what it left in the bag".into()));
            }
        } else if let Some(deal) = deal {
            let Ok(is) = self.world.query_trade(deal.with) else {
                return Err(self.defect(format!("the shop closed over {deed:?}")));
            };
            let was = &deal.was;
            if has + deal.out != had + deal.back {
                return Err(self.defect(format!(
                    "{deed:?} took the purse from {had} to {has}, not {} less {}",
                    deal.back, deal.out
                )));
            }
            let moved = |rows: &[TradeRow], ids: &[ObservedId], to: &mut BTreeMap<_, _>, by| {
                for id in ids {
                    if let Some(row) = rows.iter().find(|row| row.item.observed_id == *id) {
                        *to.entry(kind(&row.item)).or_insert(0) += by;
                    }
                }
            };
            let mut wanted = BTreeMap::new();
            moved(&was.bag, &deal.gives, &mut wanted, -1);
            moved(&was.shop, &deal.gets, &mut wanted, 1);
            wanted.retain(|_, by| *by != 0);
            let came = change(&was.bag, &is.bag);
            let went = change(&is.shop, &was.shop);
            if came != wanted || went != wanted || grams(was) != grams(&is) {
                return Err(self.defect(format!(
                    "{deed:?} brought {came:?} and took {went:?} from the shop, not {wanted:?}"
                )));
            }
            self.tally.coins_earned += has.saturating_sub(had);
            self.tally.coins_spent += had.saturating_sub(has);
        } else if had != has {
            return Err(self.defect(format!("{deed:?} took the purse from {had} to {has}")));
        }
        Ok(())
    }

    /// Lets time pass, at most as many ticks as the game runs at once.
    pub fn wait(&mut self, ticks: u64) -> Result<(), Defect> {
        assert!(ticks <= MAX_TICKS_PER_ADVANCE, "{ticks} ticks at once");
        self.wait_micros(ticks * TICK_MICROS)
    }

    /// The same, but not in whole ticks: the rest counts towards the next.
    pub fn wait_micros(&mut self, micros: u64) -> Result<(), Defect> {
        let events = self.world.advance(micros);
        if let Some(twin) = &mut self.twin
            && twin.advance(micros) != events
        {
            return Err(self.defect("other events after a load".into()));
        }
        let rows = &self.now.seen.objects.combatants;
        self.tally.count(&events, |id| {
            match &rows.iter().find(|row| row.observed_id == id)?.kind {
                CombatantKind::Creature(kind) | CombatantKind::Animal(kind) => {
                    Some(kind.to_string())
                }
                _ => None,
            }
        });
        self.events.extend(events);
        let before = std::mem::replace(&mut self.now, told(&self.world));
        self.settle(&before, false)?;
        self.show()
    }

    /// Holds what is told now against what was told before, and against the twin.
    fn settle(&mut self, before: &Told, mends: bool) -> Result<(), Defect> {
        if let Some(twin) = &self.twin
            && told(twin) != self.now
        {
            return Err(self.defect("a loaded journey shows something else".into()));
        }
        let was = &before.seen.objects.bag.items;
        for row in self.now.seen.objects.bag.items.iter() {
            let old = was.iter().find(|old| old.observed_id == row.observed_id);
            let left = |row: &CarriedItem| row.durability.map(|d| d.left);
            let Some((old, new)) = old.and_then(left).zip(left(row)) else {
                continue;
            };
            if new > old && !mends {
                return Err(self.defect(format!("{} was mended by nothing", row.name)));
            }
            self.tally.wear += old.saturating_sub(new);
        }
        let mine = |told: &Told| {
            let mut rows = told.seen.objects.combatants.iter();
            rows.find(|c| c.observed_id == 0).and_then(|c| c.health)
        };
        if let Some(((old, _), (new, _))) = mine(before).zip(mine(&self.now)) {
            self.tally.health_lost += u32::from(old.saturating_sub(new));
        }
        self.untried |= was != &self.now.seen.objects.bag.items;
        if before.below != self.now.below || before.stairs != self.now.stairs {
            // Every floor counts what was learnt of it on its own.
            self.land.clear();
            self.revision = 0;
        }
        self.learn();
        Ok(())
    }

    fn learn(&mut self) {
        let news = self.world.land_since(self.revision);
        self.land
            .extend(news.into_iter().map(|view| (view.cell, view)));
        self.revision = self.now.seen.character.land_revision;
    }

    /// Whether the fall is over, so that a rescue can be asked for.
    pub fn at_rest(&self) -> bool {
        self.world.at_rest()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// 1 to 3 are creatures and 4 to 6 people. Every blow that one of them, or the traveller, can
    /// deal another, all in one stretch and each of them the end of who takes it.
    #[test]
    fn only_the_travellers_own_blows_count() {
        let cue = |observed_id, cue| Event::Combat {
            tick: 0,
            observed_id,
            cue,
            weapon: None,
            through: None,
            outside: None,
        };
        let pairs = (0..=6).flat_map(|a| (0..=6).map(move |b| (a, b)));
        let blows = pairs.filter(|(a, b)| a != b);
        let events = blows.flat_map(|(a, b)| {
            let (hit, hurt) = (cue(a, Cue::Hit), cue(b, Cue::Hurt));
            [cue(a, Cue::Swing), hit, hurt, cue(b, Cue::Fall)]
        });
        let events: Vec<_> = events.collect();
        let mut tally = Tally::default();
        tally.count(&events, |id| (id <= 3).then(|| format!("kind {id}")));
        // Six blows either way, three of them with creatures. Everybody takes one of each other.
        assert_eq!((tally.blows_landed, tally.hits_taken), (6, 6));
        assert_eq!(tally.felled, 3 * 6);
        let each = Versus {
            blows_landed: 1,
            hits_taken: 1,
            felled: 6,
        };
        let kinds = (1..=3).map(|id| (format!("kind {id}"), each));
        assert_eq!(tally.versus, kinds.collect());
    }
}
