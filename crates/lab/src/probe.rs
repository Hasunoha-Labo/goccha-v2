//! Everything a player can tell the game to do, tried wherever a journey leads. Whoever plays the
//! journey is not disturbed: at seeded moments it is forked, and each order there is gets tried on
//! the fork, once so that the game takes it and once so that it refuses, as far as either can be
//! had. What must hold at every order is the journey's own to check. Added here is a save and a
//! load after an order that was taken, and the way back to what was put down.
use crate::fight::Draw;
use crate::journey::{Deed, Defect, Journey, Reopen};
use crate::wayfarer;
use goccha_sim::explore::{
    BagAction, Cell, Command, Feature, ItemAction, Leads, LootAction, LootRefusal, LootVerb,
    MoveIntent, ObservedId, Phase, PickupRefusal, Pos, Query, Rejected, TICK_MICROS, TradeAction,
    UNITS_PER_TILE,
};
use std::cell::RefCell;
use std::collections::{BTreeMap, BTreeSet};

/// Where and how the traveller is. More than one may hold at a time.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub enum Situation {
    Town,
    OpenLand,
    FirstFloor,
    DeeperFloor,
    Fight,
    Shop,
    /// Beside a chest, shut at first.
    Chest,
    /// Beside a cart that nobody pulls.
    Cart,
    /// Something within reach finds no room, or is too much to carry.
    FullBag,
    Paused,
    Fallen,
}

impl Situation {
    pub const ALL: [Self; 11] = [
        Self::Town,
        Self::OpenLand,
        Self::FirstFloor,
        Self::DeeperFloor,
        Self::Fight,
        Self::Shop,
        Self::Chest,
        Self::Cart,
        Self::FullBag,
        Self::Paused,
        Self::Fallen,
    ];

    fn holds(self, journey: &Journey) -> bool {
        let seen = journey.seen();
        let here = seen.character.player.cell;
        let above = journey.below().is_none();
        // Of all floors the first alone has the way out, and whoever came down it knows of it.
        let first = || journey.stairs().iter().any(|stair| stair.outside);
        match self {
            Self::Town => above && houses_near(journey, here),
            Self::OpenLand => above && !houses_near(journey, here),
            Self::FirstFloor => !above && first(),
            Self::DeeperFloor => !above && !first(),
            Self::Fight => {
                let mut sides = seen.objects.combatants.iter();
                journey.health().0 > 0
                    && sides.any(|c| {
                        let strikes = matches!(c.phase, Phase::Windup | Phase::Strike);
                        c.tell.is_some() || strikes || c.phase == Phase::Hurt
                    })
            }
            Self::Shop => trader(journey).is_some(),
            Self::Chest => {
                let mut chests = seen.objects.chests.iter().map(|chest| chest.observed_id);
                chests.any(|id| shut(journey, id) || journey.look_into(id).is_some())
            }
            Self::Cart => {
                let carts = seen.objects.carts.iter();
                let mut free = carts.filter(|cart| !cart.pulled);
                free.any(|cart| journey.look_into(cart.observed_id).is_some())
            }
            Self::FullBag => {
                let full =
                    |why: LootRefusal| matches!(why, LootRefusal::NoSpace | LootRefusal::TooHeavy);
                let sources = journey.sources().iter();
                let mut found = sources.filter_map(|s| journey.look_into(s.observed_id));
                found.any(|view| view.take_all_blocked.is_some_and(full))
                    || trader(journey).is_some_and(|with| {
                        let goods = journey.offers(with).map_or(Vec::new(), |view| view.shop);
                        let mut why = goods.iter().filter_map(|row| row.refusal);
                        why.any(|why| ["no_space", "too_heavy"].contains(&why.code()))
                    })
            }
            Self::Paused => seen.character.paused,
            Self::Fallen => journey.health().0 == 0,
        }
    }
}

fn shut(journey: &Journey, chest: ObservedId) -> bool {
    journey.query(Query::Open(chest)).is_ok()
}

fn houses_near(journey: &Journey, here: Cell) -> bool {
    const NEAR: i32 = 8;
    let mut around = (-NEAR..=NEAR).flat_map(|y| (-NEAR..=NEAR).map(move |x| (x, y)));
    around.any(|(x, y)| {
        let land = journey.land().get(&Cell::new(here.x + x, here.y + y));
        land.is_some_and(|l| l.tile.feature == Some(Feature::House))
    })
}

fn trader(journey: &Journey) -> Option<ObservedId> {
    let people = journey.seen().objects.residents.iter();
    let mut near = people.filter(|p| p.visible).map(|p| p.observed_id);
    near.find(|&id| journey.offers(id).is_some())
}

/// Names something for an order: mostly what it is meant for, now and then anything at all.
struct Pick<'p, 'a> {
    journey: &'p Journey<'a>,
    draw: &'p mut Draw,
}

impl Pick<'_, '_> {
    fn below(&mut self, n: usize) -> usize {
        self.draw.within((0, n as u64 - 1)) as usize
    }

    fn one<T: Copy>(&mut self, from: &[T]) -> Option<T> {
        (!from.is_empty()).then(|| from[self.below(from.len())])
    }

    fn id(&mut self, meant: impl IntoIterator<Item = ObservedId>) -> ObservedId {
        let meant: Vec<_> = meant.into_iter().collect();
        if self.below(5) > 0
            && let Some(id) = self.one(&meant)
        {
            return id;
        }
        let all = self.all();
        let last = all.last().map_or(0, |id| id.0.get());
        let unknown = ObservedId((last + 9).try_into().unwrap());
        self.one(&all)
            .filter(|_| self.below(5) > 0)
            .unwrap_or(unknown)
    }

    /// Every handle the traveller has been given that is still told of.
    fn all(&self) -> Vec<ObservedId> {
        let objects = &self.journey.seen().objects;
        let mut all: BTreeSet<_> = self.journey.bag().iter().map(|r| r.observed_id).collect();
        all.extend(self.combatants());
        all.extend(objects.items.iter().map(|i| i.observed_id));
        all.extend(objects.residents.iter().map(|r| r.observed_id));
        for source in self.journey.sources() {
            all.insert(source.observed_id);
            all.extend(self.rows(source.observed_id));
        }
        if let Some(with) = trader(self.journey) {
            all.extend(self.goods(with));
        }
        all.into_iter().collect()
    }

    fn combatants(&self) -> Vec<ObservedId> {
        let rows = self.journey.seen().objects.combatants.iter();
        rows.filter_map(|c| Some(ObservedId(c.observed_id.try_into().ok()?)))
            .collect()
    }

    fn items(&self) -> Vec<ObservedId> {
        let items = self.journey.seen().objects.items.iter();
        items.map(|i| i.observed_id).collect()
    }

    /// A row of the bag that offers this.
    fn carried(&mut self, action: ItemAction) -> ObservedId {
        let rows = self.journey.bag().iter();
        let offers = rows.filter(|row| row.actions.contains(&action));
        self.id(offers.map(|row| row.observed_id).collect::<Vec<_>>())
    }

    fn cell(&mut self) -> (u8, u8) {
        // One more each way than any bag has.
        (self.below(9) as u8, self.below(5) as u8)
    }

    fn source(&mut self) -> ObservedId {
        let sources = self.journey.sources().iter();
        self.id(sources.map(|s| s.observed_id).collect::<Vec<_>>())
    }

    fn rows(&self, source: ObservedId) -> Vec<ObservedId> {
        let view = self.journey.look_into(source);
        let rows = view.map_or(Vec::new(), |view| view.items);
        rows.iter().map(|row| row.item.observed_id).collect()
    }

    fn loot(&mut self, verb: LootVerb) -> Deed {
        let source = self.source();
        let rows = self.rows(source);
        Deed::Loot(source, LootAction::Row(self.id(rows), verb))
    }

    fn partner(&mut self) -> ObservedId {
        let trader = trader(self.journey);
        self.id(trader)
    }

    fn goods(&self, with: ObservedId) -> Vec<ObservedId> {
        let view = self.journey.offers(with);
        let rows = view.map_or(Vec::new(), |view| view.shop);
        rows.iter().map(|row| row.item.observed_id).collect()
    }

    fn intent(&mut self) -> MoveIntent {
        let mut way = || i64::from(self.below(2001) as i32 - 1000);
        MoveIntent::new(way(), way())
    }

    fn place(&mut self) -> Pos {
        let here = self.journey.seen().character.player.position;
        let far = [1, 6, 30, 1000][self.below(4)] * UNITS_PER_TILE;
        let mut off = |at| at + self.below(2 * far as usize) as i32 - far;
        let (x, y) = (off(here.x), off(here.y));
        Pos { x, y }
    }
}

/// Every order there is, by the match and by how to make one. The match has no rest: a new kind
/// of order does not compile until it has a row here, and then it is tried like all the others.
macro_rules! orders {
    ($($name:literal: $order:pat => $make:expr;)*) => {
        const ORDERS: &[(&str, fn(&mut Pick) -> Deed)] = &[$(($name, $make)),*];

        fn name(deed: &Deed) -> &'static str {
            match deed { $($order => $name,)* }
        }
    };
}

orders! {
    "attack": Deed::Command(Command::Attack(_)) => |p| {
        let foes = p.combatants();
        Deed::Command(Command::Attack(p.id(foes)))
    };
    "use stairs": Deed::Command(Command::UseStairs) => |_| Deed::Command(Command::UseStairs);
    "pick up": Deed::Command(Command::PickUp(_)) => |p| {
        let items = p.items();
        Deed::Command(Command::PickUp(p.id(items)))
    };
    "pick up to": Deed::Command(Command::PickUpTo(..)) => |p| {
        let items = p.items();
        let (id, (x, y)) = (p.id(items), p.cell());
        Deed::Command(Command::PickUpTo(id, x, y))
    };
    "open": Deed::Command(Command::Open(_)) => |p| {
        let chests = p.journey.seen().objects.chests.iter();
        let chests: Vec<_> = chests.map(|c| c.observed_id).collect();
        Deed::Command(Command::Open(p.id(chests)))
    };
    "walk": Deed::Command(Command::SetMove(_)) => |p| Deed::Command(Command::SetMove(p.intent()));
    "go to": Deed::Command(Command::MoveTo(_)) => |p| Deed::Command(Command::MoveTo(p.place()));
    "stop": Deed::Command(Command::Stop) => |_| Deed::Command(Command::Stop);
    "crouch": Deed::Command(Command::Crouch(_)) => |p| {
        Deed::Command(Command::Crouch(p.below(2) == 0))
    };
    "pause": Deed::Command(Command::SetPaused(_)) => |p| {
        Deed::Command(Command::SetPaused(p.below(2) == 0))
    };
    "slow": Deed::Command(Command::SetTimeScale { .. }) => |p| {
        let scales = [(1, 1), (1, 2), (2, 3), (1, 7), (0, 1), (3, 2), (1, 0), (1, 1_000_001)];
        let (num, den) = scales[p.below(scales.len())];
        Deed::Command(Command::SetTimeScale { num, den })
    };
    "equip": Deed::Bag(BagAction::Equip(_)) => |p| {
        Deed::Bag(BagAction::Equip(p.carried(ItemAction::Equip)))
    };
    "unequip": Deed::Bag(BagAction::Unequip(_)) => |p| {
        Deed::Bag(BagAction::Unequip(p.carried(ItemAction::Unequip)))
    };
    "use": Deed::Bag(BagAction::Use(_)) => |p| {
        Deed::Bag(BagAction::Use(p.carried(ItemAction::Use)))
    };
    "move": Deed::Bag(BagAction::Move(..)) => |p| {
        let (id, (x, y)) = (p.carried(ItemAction::Move), p.cell());
        Deed::Bag(BagAction::Move(id, x, y))
    };
    "rotate": Deed::Bag(BagAction::Rotate(_)) => |p| {
        Deed::Bag(BagAction::Rotate(p.carried(ItemAction::Rotate)))
    };
    "pack": Deed::Bag(BagAction::Pack) => |_| Deed::Bag(BagAction::Pack);
    "sort": Deed::Bag(BagAction::SortWeight) => |_| Deed::Bag(BagAction::SortWeight);
    "identify": Deed::Bag(BagAction::Identify(_)) => |p| {
        Deed::Bag(BagAction::Identify(p.carried(ItemAction::Identify)))
    };
    "read a scroll": Deed::Bag(BagAction::IdentifyScroll(_)) => |p| {
        Deed::Bag(BagAction::IdentifyScroll(p.carried(ItemAction::IdentifyScroll)))
    };
    "repair": Deed::Bag(BagAction::Repair(_)) => |p| {
        Deed::Bag(BagAction::Repair(p.carried(ItemAction::Repair)))
    };
    "drop": Deed::Bag(BagAction::Drop(_)) => |p| {
        Deed::Bag(BagAction::Drop(p.carried(ItemAction::Drop)))
    };
    "take": Deed::Loot(_, LootAction::Row(_, LootVerb::Take)) => |p| p.loot(LootVerb::Take);
    "take and equip": Deed::Loot(_, LootAction::Row(_, LootVerb::TakeEquip)) => |p| {
        p.loot(LootVerb::TakeEquip)
    };
    "take and use": Deed::Loot(_, LootAction::Row(_, LootVerb::TakeUse)) => |p| {
        p.loot(LootVerb::TakeUse)
    };
    "take to": Deed::Loot(_, LootAction::TakeTo(..)) => |p| {
        let source = p.source();
        let rows = p.rows(source);
        let (id, (x, y)) = (p.id(rows), p.cell());
        Deed::Loot(source, LootAction::TakeTo(id, x, y))
    };
    "take all": Deed::Loot(_, LootAction::TakeAll) => |p| {
        Deed::Loot(p.source(), LootAction::TakeAll)
    };
    "buy": Deed::Trade(_, TradeAction::Buy(_)) => |p| {
        let with = p.partner();
        let goods = p.goods(with);
        Deed::Trade(with, TradeAction::Buy(p.id(goods)))
    };
    "buy to": Deed::Trade(_, TradeAction::BuyTo(..)) => |p| {
        let with = p.partner();
        let goods = p.goods(with);
        let (id, (x, y)) = (p.id(goods), p.cell());
        Deed::Trade(with, TradeAction::BuyTo(id, x, y))
    };
    "sell": Deed::Trade(_, TradeAction::Sell(_)) => |p| {
        let bag: Vec<_> = p.journey.bag().iter().map(|row| row.observed_id).collect();
        Deed::Trade(p.partner(), TradeAction::Sell(p.id(bag)))
    };
    "exchange": Deed::Exchange(..) => |p| {
        let with = p.partner();
        let goods = p.goods(with);
        let bag: Vec<_> = p.journey.bag().iter().map(|row| row.observed_id).collect();
        // None, some, or the same one twice.
        let wanted = (0..p.below(4)).map(|_| p.id(goods.iter().copied())).collect();
        Deed::Exchange(with, p.id(bag), wanted)
    };
    "rescue": Deed::Rescue => |_| Deed::Rescue;
}

/// How often an order was tried.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Tries {
    pub taken: u32,
    pub refused: u32,
    /// How often the journey was saved, loaded and compared right after it was taken.
    pub saved: u32,
}

/// What was tried, and what was not to be had.
#[derive(Clone, Debug, Default)]
pub struct Tried {
    pub orders: BTreeMap<(Situation, &'static str), Tries>,
    pub saves: u32,
    /// How often a journey that had been loaded, or spared what was refused, and the one that had
    /// not were both saved and the bytes compared.
    pub records: u32,
    /// Pieces the traveller put down and went back for: taken up again, refused for want of room
    /// alone, and not gone back to because the traveller fell, was on another floor or did not get
    /// there with others about.
    pub fetched: u32,
    pub no_room: u32,
    pub not_fetched: u32,
}

impl Tried {
    pub fn add(&mut self, other: &Self) {
        for (key, tries) in &other.orders {
            let sum = self.orders.entry(*key).or_default();
            sum.taken += tries.taken;
            sum.refused += tries.refused;
            sum.saved += tries.saved;
        }
        self.saves += other.saves;
        self.records += other.records;
        self.fetched += other.fetched;
        self.no_room += other.no_room;
        self.not_fetched += other.not_fetched;
    }

    /// What has still to come of this order in any situation.
    fn owed(&self, order: &str) -> Vec<&'static str> {
        let tries = || Situation::ALL.map(|s| self.orders.get(&(s, order)).copied());
        let none = |of: fn(Tries) -> u32| tries().into_iter().flatten().all(|t| of(t) == 0);
        let mut owed = Vec::new();
        if none(|t| t.taken) {
            owed.push("taken");
        }
        // Time can always be stopped, by the fallen too.
        if order != "pause" && none(|t| t.refused) {
            owed.push("refused");
        }
        if none(|t| t.saved) {
            owed.push("saved after");
        }
        owed
    }

    /// Whether to try this order here could still fill a gap.
    fn open(&self, situation: Situation, order: &'static str) -> bool {
        !self.orders.contains_key(&(situation, order)) || !self.owed(order).is_empty()
    }

    /// What is missing for each order to have been tried in each situation, and to have been taken,
    /// refused and saved after somewhere.
    pub fn gaps(&self) -> Vec<String> {
        let mut gaps = Vec::new();
        for &(order, _) in ORDERS {
            let all = Situation::ALL.into_iter();
            let untried = all.filter(|&s| !self.orders.contains_key(&(s, order)));
            gaps.extend(untried.map(|s| format!("{order} never tried in {s:?}")));
            let owed = self.owed(order).into_iter();
            gaps.extend(owed.map(|what| format!("{order} never {what}")));
        }
        gaps
    }
}

impl std::fmt::Display for Tried {
    /// One row for each order, and for each situation how often it was taken and refused there.
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "{:16}", "taken/refused")?;
        for situation in Situation::ALL {
            write!(f, "{:>12}", format!("{situation:?}"))?;
        }
        for (name, _) in ORDERS {
            write!(f, "\n{name:16}")?;
            for situation in Situation::ALL {
                let cell = self.orders.get(&(situation, *name));
                let cell = cell.map(|t| format!("{}/{}", t.taken, t.refused));
                write!(f, "{:>12}", cell.unwrap_or_else(|| "not tried".into()))?;
            }
        }
        let Self {
            saves,
            records,
            fetched,
            no_room,
            not_fetched,
            ..
        } = self;
        write!(
            f,
            "\n{saves} saves, {records} records compared; of what was put down {fetched} fetched, {no_room} without room, \
             {not_fetched} not gone back for"
        )
    }
}

/// Watches a journey and tries everything on forks of it.
pub struct Probe<'a> {
    reopen: Reopen<'a>,
    state: RefCell<State>,
}

struct State {
    draw: Draw,
    /// Where nothing was tried yet.
    left: BTreeSet<Situation>,
    before: Tried,
    /// How many more times to go through with a rescue: hours go by until it comes.
    rescues: u32,
    tried: Tried,
}

impl<'a> Probe<'a> {
    /// Tries once in each situation whatever was not to be had `before`.
    pub fn new(seed: u64, before: Tried, rescues: u32, reopen: Reopen<'a>) -> Self {
        let mut left = BTreeSet::from(Situation::ALL);
        left.retain(|&s| ORDERS.iter().any(|(order, _)| before.open(s, order)));
        Self {
            reopen,
            state: RefCell::new(State {
                draw: Draw(seed),
                left,
                before,
                rescues,
                tried: Tried::default(),
            }),
        }
    }

    pub fn tried(self) -> Tried {
        self.state.into_inner().tried
    }

    /// To be shown the journey at every step of it.
    pub fn watch(&self, journey: &Journey) -> Result<(), Defect> {
        let state = &mut *self.state.borrow_mut();
        for situation in Situation::ALL {
            if !state.left.contains(&situation) || !near(situation, journey) {
                continue;
            }
            // What lasts comes round again and again, and what is over in a moment must be seized.
            let moments = match situation {
                Situation::Town
                | Situation::OpenLand
                | Situation::FirstFloor
                | Situation::Paused => 40,
                Situation::Chest => 1,
                _ => 3,
            };
            if state.draw.within((1, moments)) > 1 {
                continue;
            }
            let Some(start) = self.brought(situation, journey)? else {
                continue;
            };
            state.left.remove(&situation);
            let tick = start.seen().tick();
            let tries = Burst {
                start,
                situation,
                reopen: self.reopen,
                state: &mut *state,
                trail: Vec::new(),
            };
            tries
                .run()
                .map_err(|e| format!("{situation:?} from tick {tick}: {e}"))?;
        }
        Ok(())
    }

    /// A fork in that situation: this moment, or a little later if ordinary play leads there.
    fn brought<'j>(
        &'j self,
        situation: Situation,
        journey: &Journey<'j>,
    ) -> Result<Option<Journey<'j>>, Defect> {
        let mut fork = journey.fork(None);
        if !situation.holds(&fork) {
            match situation {
                Situation::DeeperFloor => {
                    wayfarer::descend(&mut fork)?;
                }
                Situation::Fallen => {
                    fork.act(Deed::Command(Command::Stop))?.ok();
                    for _ in 0..1000 {
                        if fork.health().0 == 0 {
                            break;
                        }
                        fork.wait(8)?;
                    }
                }
                Situation::Paused => {
                    fork.act(Deed::Command(Command::SetPaused(true)))?.ok();
                }
                Situation::FullBag => fill(&mut fork)?,
                _ => {}
            }
        }
        Ok(situation.holds(&fork).then(|| fork.fork(Some(self.reopen))))
    }
}

/// Whether the situation holds, or ordinary play may lead to it from here.
fn near(situation: Situation, journey: &Journey) -> bool {
    match situation {
        Situation::DeeperFloor => {
            let mut ways = journey.stairs().iter();
            ways.any(|stair| stair.leads == Leads::Down)
        }
        Situation::Fallen => Situation::Fight.holds(journey),
        Situation::FullBag => Situation::Cart.holds(journey),
        Situation::Paused => journey.health().0 > 0,
        Situation::Chest => {
            let mut chests = journey.seen().objects.chests.iter();
            chests.any(|chest| shut(journey, chest.observed_id))
        }
        // With the money for something.
        Situation::Shop => trader(journey).is_some_and(|with| {
            let goods = journey.offers(with).map_or(Vec::new(), |view| view.shop);
            goods.iter().any(|row| row.refusal.is_none())
        }),
        _ => situation.holds(journey),
    }
}

/// Takes up what lies about, and then what is in reach in carts and chests, until no more goes in.
fn fill(journey: &mut Journey) -> Result<(), Defect> {
    let lying = journey.seen().objects.items.iter().map(|i| i.observed_id);
    for id in lying.collect::<Vec<_>>() {
        journey.act(Deed::Command(Command::PickUp(id)))?.ok();
    }
    let sources = journey.sources().iter().map(|s| s.observed_id);
    for source in sources.collect::<Vec<_>>() {
        journey.act(Deed::Loot(source, LootAction::TakeAll))?.ok();
    }
    Ok(())
}

struct Burst<'s, 'a> {
    start: Journey<'a>,
    situation: Situation,
    reopen: Reopen<'a>,
    state: &'s mut State,
    /// What was ordered since the start, to do it again by.
    trail: Vec<String>,
}

impl Burst<'_, '_> {
    fn run(mut self) -> Result<(), Defect> {
        let before = &self.state.before;
        let mut orders: Vec<_> = (0..ORDERS.len())
            .filter(|&i| before.open(self.situation, ORDERS[i].0))
            .flat_map(|i| [(i, true), (i, false)])
            .collect();
        for i in (1..orders.len()).rev() {
            orders.swap(i, self.state.draw.within((0, i as u64)) as usize);
        }
        let done = self.each(&orders);
        done.map_err(|e| format!("{e}\nafter {}", self.trail.join(", ")))
    }

    fn each(&mut self, orders: &[(usize, bool)]) -> Result<(), Defect> {
        let mut one = self.start.fork(Some(self.reopen));
        for &(order, wanted) in orders {
            if !self.situation.holds(&one) {
                self.end(one)?;
                self.trail.clear();
                one = self.start.fork(Some(self.reopen));
            }
            // A rescue takes so long that it is not gone through with a twin beside it.
            let alone = wanted && ORDERS[order].0 == "rescue";
            if alone || !self.order(&mut one, order, wanted)? && wanted && !self.trail.is_empty() {
                // What came before may have used up what it takes.
                let trail = std::mem::take(&mut self.trail);
                let mut aside = self.start.fork(Some(self.reopen));
                self.order(&mut aside, order, wanted)?;
                aside.wait(1)?;
                self.trail = trail;
            }
            let ticks = [0, 0, 1, 3, 9][self.state.draw.within((0, 4)) as usize];
            let micros = ticks * TICK_MICROS + self.state.draw.within((0, TICK_MICROS - 1));
            self.trail.push(format!("{micros} µs"));
            one.wait_micros(micros)?;
        }
        self.end(one)
    }

    /// Gives an order of this kind that the game takes, or one that it refuses. False if there is
    /// none to be found.
    fn order(&mut self, one: &mut Journey, order: usize, wanted: bool) -> Result<bool, Defect> {
        const TRIALS: u32 = 8;
        let (kind, make) = ORDERS[order];
        let mut trials = 0;
        let mut last = None;
        let deed = loop {
            let deed = make(&mut Pick {
                journey: one,
                draw: &mut self.state.draw,
            });
            if one.would(&deed) == wanted {
                break deed;
            }
            trials += 1;
            if trials == TRIALS || last.as_ref() == Some(&deed) {
                return Ok(false);
            }
            last = Some(deed);
        };
        assert_eq!(
            name(&deed),
            kind,
            "the table makes another order than it says"
        );
        if kind == "rescue" && wanted {
            if self.state.rescues == 0 {
                return Ok(true);
            }
            self.state.rescues -= 1;
        }
        self.trail.push(format!("{deed:?}"));
        let now = Situation::ALL.into_iter().filter(|s| s.holds(one));
        let now: Vec<_> = now.collect();
        let taken = one.act(deed)?.is_ok();
        let due = self.state.tried.owed(kind).contains(&"saved after");
        // The fallen cannot save.
        let saved = taken && one.health().0 > 0 && (due || self.state.draw.within((0, 9)) == 0);
        if saved {
            self.trail.push("saved and loaded".into());
            one.close()?;
            self.state.tried.saves += 1;
        }
        for situation in now {
            let tries = &mut self.state.tried.orders;
            let tries = tries.entry((situation, kind)).or_default();
            tries.taken += u32::from(taken);
            tries.refused += u32::from(!taken);
            tries.saved += u32::from(saved);
        }
        Ok(true)
    }

    /// Lets a while pass, goes back for what was put down, and compares what both would save.
    fn end(&mut self, mut one: Journey) -> Result<(), Defect> {
        for command in [
            Command::SetPaused(false),
            Command::SetTimeScale { num: 1, den: 1 },
        ] {
            one.act(Deed::Command(command))?.ok();
        }
        for _ in 0..8 {
            one.wait(8)?;
        }
        for (id, here) in one.put_down() {
            self.fetch(&mut one, id, here)?;
        }
        if one.health().0 > 0 && self.state.draw.within((0, 2)) == 0 {
            self.state.tried.records += u32::from(one.compare_records()?);
        }
        Ok(())
    }

    /// Goes to a piece the traveller put down, and takes it up. `here` says that they never left
    /// the floor since.
    fn fetch(&mut self, one: &mut Journey, id: ObservedId, here: bool) -> Result<(), Defect> {
        let items = &one.seen().objects.items;
        let Some(at) = items
            .iter()
            .find(|i| i.observed_id == id)
            .map(|i| i.position)
        else {
            if here {
                return Err(format!("nobody knows where {id:?} is that was put down"));
            }
            self.state.tried.not_fetched += 1;
            return Ok(());
        };
        self.trail.push(format!("back for {id:?} at {at:?}"));
        if one.act(Deed::Command(Command::MoveTo(at)))?.is_ok() {
            for _ in 0..1000 {
                if one.seen().character.player.destination.is_none() {
                    break;
                }
                one.wait(8)?;
            }
        }
        let answer = one.act(Deed::Command(Command::PickUp(id)))?;
        let reason = |why: PickupRefusal| format!("{:?}", Rejected::Pickup(why));
        let room = [PickupRefusal::NoSpace, PickupRefusal::TooHeavy].map(reason);
        // Others may stand in the way there.
        let held_up = || {
            let (seen, here) = (one.seen(), one.seen().character.player.position);
            let far = wayfarer::apart(here, at) >= i64::from(UNITS_PER_TILE);
            far && seen.objects.combatants.len() + seen.objects.residents.len() > 1
        };
        match answer {
            Ok(()) => self.state.tried.fetched += 1,
            Err(why) if room.contains(&why) => self.state.tried.no_room += 1,
            Err(_) if one.health().0 == 0 || held_up() => self.state.tried.not_fetched += 1,
            Err(why) => return Err(format!("{id:?} was put down and is not to be had: {why}")),
        }
        Ok(())
    }
}
