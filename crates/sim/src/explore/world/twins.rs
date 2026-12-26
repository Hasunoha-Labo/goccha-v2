//! A game in which only those look who have a change near them, beside the same game in which
//! everybody looks at everything on every tick. Whatever a client does in both, it is told the
//! same, and the same is saved.
use super::*;
use crate::explore::appraisal::KnowledgeSource;
use crate::explore::ecs::{CarriedBy, Components};
use crate::explore::items::inventory::Placement;
use crate::explore::items::shipped::{CONTENT, edited};
use crate::explore::step::Sightings;
use crate::explore::tests::budget::WORK;
use crate::explore::{
    BagAction, Content, Definitions, Dungeons, Kind, LootAction, ObservedId, Query, RegionInput,
    TICK_MICROS, TradeAction,
};
use goccha_items::Item;
use std::collections::BTreeMap;
use std::fmt::Debug;

const APPRAISAL: &str = include_str!("../../../../../content/knowledge/appraisal.tsv");
const COMBAT: &str = include_str!("../../../../../client/combat.tsv");
const VITALS: &str = include_str!("../../../../../content/vitals/metabolism.tsv");

fn defs(content: &Content) -> Definitions<'_> {
    Definitions {
        content: Some(content),
        appraisal: Some(APPRAISAL),
        combat: Some(COMBAT),
        vitals: Some(VITALS),
        dungeons: Some(Dungeons::built_in()),
    }
}

/// Of a sequence that is the same on every run.
struct Dice(u64);

impl Dice {
    fn below(&mut self, n: usize) -> usize {
        self.0 ^= self.0 << 13;
        self.0 ^= self.0 >> 7;
        self.0 ^= self.0 << 17;
        (self.0 % n as u64) as usize
    }

    fn pick<T>(&mut self, mut from: Vec<T>) -> Option<T> {
        (!from.is_empty()).then(|| from.swap_remove(self.below(from.len())))
    }
}

struct Twins {
    game: World,
    full: World,
    content: Content,
    dice: Dice,
    /// How often each kind of order was taken.
    taken: BTreeMap<&'static str, u32>,
}

impl Twins {
    fn new(seed: u64) -> Self {
        // A short sleep: it is not about its length.
        let content = edited(&CONTENT, Kind::Rescue, None, [("/asleep_minutes", 2)]);
        let region = RegionInput::from_seed(seed, SurfaceTuning::for_radius(64));
        let world = World::expedition(
            seed,
            &region,
            &content,
            APPRAISAL,
            COMBAT,
            VITALS,
            Dungeons::built_in(),
        );
        let game = world.unwrap().with_foe_ahead();
        Self {
            full: game.clone(),
            game,
            content,
            dice: Dice(seed + 1),
            taken: BTreeMap::new(),
        }
    }

    fn both<R: PartialEq + Debug>(&mut self, act: impl Fn(&mut World) -> R) -> R {
        let told = act(&mut self.game);
        self.full.individuals.alter();
        assert_eq!(told, act(&mut self.full), "at tick {}", self.game.tick);
        self.compare();
        told
    }

    fn order<E: PartialEq + Debug>(
        &mut self,
        kind: &'static str,
        act: impl Fn(&mut World) -> Result<(), E>,
    ) {
        let taken = self.both(act).is_ok();
        *self.taken.entry(kind).or_default() += u32::from(taken);
    }

    fn compare(&self) {
        let (game, full) = (&self.game, &self.full);
        assert_eq!(game.observe(), full.observe());
        assert_eq!(game.objects(), full.objects(), "at tick {}", game.tick);
        assert_eq!(game.things_after(None), full.things_after(None));
    }

    fn run(&mut self, ticks: usize) {
        for _ in 0..ticks {
            self.both(|w| w.advance(TICK_MICROS));
        }
        assert!(self.game == self.full, "at tick {}", self.game.tick);
    }

    /// The same file from both. The game goes on from it, with nothing derived yet.
    fn save(&mut self) {
        let dir = tempfile::tempdir().unwrap();
        let slots = ["game", "full"].map(|name| dir.path().join(name));
        self.game.save_with(&slots[0], defs(&self.content)).unwrap();
        self.full.save_with(&slots[1], defs(&self.content)).unwrap();
        let [saved, full] = slots.each_ref().map(|slot| std::fs::read(slot).unwrap());
        assert!(saved == full, "at tick {}", self.game.tick);
        self.game = World::resume_with(&slots[0], defs(&self.content)).unwrap();
        // What the tests count of it is not saved.
        self.game.plans = self.full.plans;
        self.compare();
        *self.taken.entry("save").or_default() += 1;
    }

    /// Something of all that a client is offered now.
    fn act(&mut self) {
        if self.game.fallen() {
            let content = self.content.clone();
            self.order("rescue", |w| w.rescue(&content).map(|_| ()));
            return;
        }
        let seen = self.game.objects();
        let row = self
            .dice
            .pick(seen.bag.items.iter().map(|i| i.observed_id).collect());
        let bodies = seen.combatants.iter().skip(1);
        let foes: Vec<_> = bodies
            .filter_map(|foe| Some(ObservedId(foe.observed_id.try_into().ok()?)))
            .collect();
        let holders = seen.chests.iter().map(|c| c.observed_id);
        let holders = holders
            .chain(seen.sacks.iter().map(|s| s.observed_id))
            .chain(seen.carts.iter().map(|c| c.observed_id))
            .chain(foes.iter().copied());
        let holders: Vec<_> = holders.collect();
        for id in seen.items.iter().map(|i| i.observed_id) {
            if self.game.query(Query::PickUp(id)).is_ok() && self.dice.below(3) > 0 {
                self.order("pick up", |w| w.apply(Command::PickUp(id)));
            }
        }
        for id in &foes {
            if self.game.query(Query::Attack(*id)).is_ok() {
                self.order("attack", |w| w.apply(Command::Attack(*id)));
            }
        }
        for chest in seen.chests.iter().filter(|c| !c.opened) {
            self.order("open", |w| w.apply(Command::Open(chest.observed_id)));
        }
        for id in holders {
            if self
                .game
                .query_loot(id)
                .is_ok_and(|loot| !loot.items.is_empty())
            {
                self.order("loot", |w| w.loot_action(id, LootAction::TakeAll));
            }
        }
        for person in seen.residents.iter().map(|r| r.observed_id) {
            let Ok(shop) = self.game.query_trade(person) else {
                continue;
            };
            let goods = shop.shop.iter().map(|row| row.item.observed_id).collect();
            if let Some(id) = self.dice.pick(goods) {
                self.order("buy", |w| w.trade(person, TradeAction::Buy(id)));
            }
            if let Some(id) = row {
                self.order("sell", |w| w.trade(person, TradeAction::Sell(id)));
            }
        }
        let Some(id) = row else {
            return;
        };
        match self.dice.below(6) {
            0 | 1 => self.order("equip", |w| w.bag_action(BagAction::Equip(id))),
            2 => self.order("drop", |w| w.bag_action(BagAction::Drop(id))),
            3 => self.order("use", |w| w.bag_action(BagAction::Use(id))),
            4 => self.order("identify", |w| w.bag_action(BagAction::Identify(id))),
            _ => self.order("crouch", |w| w.apply(Command::Crouch(id.0.get() % 2 == 0))),
        }
    }

    /// To one of all the places the traveller knows of something at.
    fn go(&mut self) {
        let seen = self.game.objects();
        let here = self.game.observe().player.position;
        let mut places: Vec<_> = seen.items.iter().map(|i| i.position).collect();
        places.extend(seen.combatants.iter().skip(1).map(|c| c.position));
        places.extend(seen.residents.iter().map(|r| r.position));
        places.extend(seen.chests.iter().map(|c| c.position));
        places.extend(seen.sacks.iter().map(|s| s.position));
        places.retain(|&at| at != here);
        if let Some(at) = self.dice.pick(places) {
            self.order("go", |w| w.apply(Command::MoveTo(at)));
        }
    }

    fn live(&mut self, orders: usize) {
        for _ in 0..orders {
            self.act();
            if !self.game.fallen() {
                self.go();
            }
            let ticks = 1 + self.dice.below(60);
            self.run(ticks);
            if self.dice.below(8) == 0 {
                self.save();
            }
        }
    }

    /// Straight on, whatever comes in between.
    fn walk(&mut self, to: Pos) {
        for _ in 0..80 {
            if self.game.fallen() || self.game.observe().player.position == to {
                return;
            }
            self.order("go", |w| w.apply(Command::MoveTo(to)));
            self.run(64);
        }
    }

    fn stairs(&mut self, to: Pos) {
        self.walk(to);
        self.order("stairs", |w| w.apply(Command::UseStairs));
    }

    fn below(&mut self) {
        self.stairs(crate::explore::dungeon::nearest_rooms(&self.game.area));
    }

    /// To a chest of this floor, seen or not.
    fn chest(&mut self) {
        let people = &self.game.individuals;
        let chests = people.chests(people.plane(self.game.control.0)).to_vec();
        if let Some((_, at)) = self.dice.pick(chests) {
            self.walk(at);
            self.act();
        }
    }

    /// Of nothing in particular, and to town.
    fn fall(&mut self) {
        self.both(|w| w.injure(w.control.0, u32::MAX, &mut Vec::new()));
        self.act();
        self.run(1);
    }
}

#[test]
fn a_game_where_only_those_near_a_change_look_is_the_one_where_everybody_does() {
    let mut taken = BTreeMap::<_, u32>::new();
    for seed in [7, 11, 23] {
        let mut twins = Twins::new(seed);
        twins.live(12);
        twins.below();
        twins.chest();
        twins.live(20);
        if let Some(stair) = twins.game.return_stair() {
            twins.stairs(stair);
        }
        twins.live(5);
        twins.fall();
        // What was left lies in a sack below, if the fall was there.
        twins.below();
        twins.live(12);
        twins.fall();
        twins.below();
        twins.live(12);
        println!("{seed}: {} ticks, {:?}", twins.game.tick, twins.taken);
        for (kind, n) in twins.taken {
            *taken.entry(kind).or_default() += n;
        }
    }
    let wanted = ["pick up", "drop", "equip", "stairs", "rescue", "save", "go"];
    for kind in wanted {
        assert!(taken[kind] > 0, "no order of this kind was taken: {kind}");
    }
}

/// Whoever stands by and is spared a look, for what is written without any body going anywhere.
struct Standing {
    world: World,
    me: PersistentId,
    /// A creature that lives, beside the traveller.
    foe: PersistentId,
    /// Somebody who owns no money, before the counter of the shop.
    guest: PersistentId,
}

impl Standing {
    fn new() -> Self {
        let mut world = Twins::new(7).game;
        let me = world.control.0;
        // The eyes of everybody else. The traveller's own look about by turns, changed or not.
        let (area, tuning) = (&world.area, world.tuning);
        world.individuals.move_character(me, |at, _, land| {
            *land = Knowledge::new(area, tuning);
            land.perceive(area, at.cell(), 0);
        });
        let people = &world.individuals;
        let place = |id| people.read_character(id, |at, _, _| at);
        let (here, plane) = (place(me), people.plane(me));
        let mut creatures = people.creatures().into_iter();
        let foe = creatures.find(|&id| people.plane(id) == plane).unwrap();
        let mut residents = people.residents().into_iter();
        let keeper = residents
            .find(|&id| people.kept_shop(id).is_some())
            .unwrap();
        let (counter, area) = (place(keeper), &world.area);
        let guest = people.read_character(me, |_, motion, land| {
            let mut land = land.clone();
            land.perceive(area, counter.cell(), 0);
            (0, counter, motion.clone(), land)
        });
        let [(_, guest)] = world.individuals.spawn_characters([guest]);
        world.individuals.move_character(foe, |at, _, land| {
            *at = here;
            land.perceive(area, here.cell(), 0);
        });
        Self {
            world,
            me,
            foe,
            guest,
        }
    }

    fn seen(&self) -> [Option<Sightings>; 2] {
        let people = &self.world.individuals;
        [self.me, self.guest].map(|id| people.read_observer(id, |seen, _| seen.cloned()))
    }

    /// Beside the traveller, in no place yet.
    fn spawn(&mut self, item: Item, parts: Components) -> PersistentId {
        let item = Some(item);
        self.world
            .individuals
            .spawn_one(Components { item, ..parts })
    }

    fn lie(&mut self, item: Item) -> PersistentId {
        let people = &self.world.individuals;
        let position = Some(people.read_character(self.me, |at, _, _| at));
        let plane = Some(people.plane(self.me));
        self.spawn(
            item,
            Components {
                position,
                plane,
                ..Components::default()
            },
        )
    }

    /// The creature has fallen, with one more piece in its bag.
    fn left(&mut self, item: Item, knows: bool) -> PersistentId {
        let place = Placement::Grid {
            x: 0,
            y: 0,
            rotated: false,
        };
        let link = CarriedBy(self.foe, place);
        let piece = self.spawn(
            item,
            Components {
                carried_by: Some(link),
                ..Components::default()
            },
        );
        if knows {
            self.world.individuals.remember_carried(self.foe, piece);
        }
        self.world.injure(self.foe, u32::MAX, &mut Vec::new());
        piece
    }
}

/// Everything that somebody standing still can be shown by a single write. The look after it is
/// held against a full one, as every look is.
#[test]
fn whoever_stands_still_is_shown_what_is_written_beside_them() {
    type Write = fn(&mut Standing, PersistentId);
    let catalog = crate::explore::catalog(&CONTENT);
    let salve = catalog.supply("salve").unwrap();
    let sword = catalog.equipment("sword", "mithril").unwrap();
    let base = Standing::new();
    let check = |name: &str, prepare: &dyn Fn(&mut Standing) -> PersistentId, write: Write| {
        let mut s = Standing {
            world: base.world.clone(),
            ..base
        };
        let target = prepare(&mut s);
        for _ in 0..2 {
            s.world.refresh_objects();
        }
        let before = s.seen();
        s.world.refresh_objects();
        assert!(s.seen() == before, "{name}: something changes anyway");
        write(&mut s, target);
        s.world.refresh_objects();
        assert!(s.seen() != before, "{name}: nobody is shown anything");
    };
    check("a piece is gone", &|s| s.lie(salve.clone()), |s, piece| {
        s.world.individuals.forget_entity(piece);
    });
    check("somebody is gone", &|s| s.foe, |s, foe| {
        s.world.individuals.forget_entity(foe);
    });
    check("a piece is known", &|s| s.lie(sword.clone()), |s, piece| {
        let own = s.world.individuals.appraiser_mut(s.me).unwrap();
        own.reveal(piece, KnowledgeSource::Scroll).unwrap();
    });
    let left = |s: &mut Standing| s.left(salve.clone(), true);
    check("a body lost a piece", &left, |s, piece| {
        let people = &mut s.world.individuals;
        let row = people.read_observer(s.foe, |seen, _| {
            let mut known = seen.unwrap().records.iter();
            *known.find(|(_, k)| k.target == piece).unwrap().0
        });
        people.consume(s.foe, row, piece);
    });
    check("a body has another piece", &left, |s, piece| {
        let people = &mut s.world.individuals;
        let bag = people.read_observer(s.foe, |_, bag| bag.unwrap().clone());
        let (_, place) = people.carried(s.foe, piece).unwrap();
        let other = crate::explore::catalog(&CONTENT)
            .supply("whetstone")
            .unwrap();
        people.store_bag(s.foe, bag, std::iter::once((piece, other, place)));
    });
    check(
        "a body has one piece more",
        &|s| s.left(salve.clone(), false),
        |s, piece| {
            s.world.individuals.remember_carried(s.foe, piece);
        },
    );
    check("a body tells nothing any more", &left, |s, _| {
        s.world.individuals.close_eyes(s.foe);
    });
    let blind = |s: &mut Standing| {
        s.world.individuals.close_eyes(s.me);
        s.me
    };
    check("eyes open", &blind, |s, me| {
        s.world.individuals.open_eyes(me, Sightings::default());
    });
    let bodiless = |s: &mut Standing| {
        let own = s
            .world
            .individuals
            .read_character(s.me, |at, motion, land| {
                (0, at, motion.clone(), land.clone())
            });
        let [(_, id)] = s.world.individuals.spawn_characters([own]);
        id
    };
    check("somebody has a body", &bodiless, |s, id| {
        let body = s.world.individuals.fighter(s.foe).unwrap();
        s.world.individuals.make_fighter(id, body);
    });
    check("somebody has money", &|s| s.guest, |s, guest| {
        s.world.individuals.fund(guest, 5);
    });
    check(
        "somebody takes over a shop",
        &|s| {
            let people = &mut s.world.individuals;
            let keeper = people
                .residents()
                .into_iter()
                .find(|&id| people.kept_shop(id).is_some())
                .unwrap();
            let shop = people.kept_shop(keeper).unwrap();
            let empty = people.open_shop(
                0,
                crate::explore::trade::Prices::new(&CONTENT),
                Vec::new(),
                None,
                Default::default(),
            );
            people.fund(s.guest, 5);
            // Already holds `KeepsShop` so `assign_shop` updates in place (no archetype move).
            people.assign_shop(keeper, empty);
            shop
        },
        |s, shop| {
            let keeper = s.world.individuals.residents()[0];
            s.world.individuals.assign_shop(keeper, shop);
        },
    );
}

/// The traveller looks about on every tick, and nobody else has to because of that.
#[test]
fn nobody_else_looks_in_vain() {
    let mut w = Twins::new(7).game;
    w.refresh_objects();
    let mut work = |change: fn(&mut World)| {
        change(&mut w);
        WORK.set(0);
        w.refresh_objects();
        WORK.get()
    };
    let [still, all] = [work(|_| ()), work(|w| w.individuals.alter())];
    println!("work of a look: {still} with nothing changed, {all} of everybody");
    assert!(still * 2 < all);
}

/// Where chests stand is kept beside them. The look at the end holds it against all there are.
#[test]
fn a_chest_that_is_gone_is_in_nobodys_way() {
    let mut w = Twins::new(7).game;
    let people = &w.individuals;
    let mut floors = people.creatures().into_iter().map(|id| people.plane(id));
    let floor = floors.find(|&on| !people.chests(on).is_empty()).unwrap();
    let before = people.chests(floor).to_vec();
    w.individuals.forget_entity(before[0].0);
    assert_eq!(w.individuals.chests(floor), &before[1..]);
    for _ in 0..2 {
        w.refresh_objects();
    }
}
