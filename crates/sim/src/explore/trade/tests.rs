//! Trades in the game's own land, on foot, with every individual and coin audited throughout.
use super::*;
use crate::explore::Dungeons;
use crate::explore::ecs::Components;
use crate::explore::items::shipped::{
    self, CONTENT, OWN, cached, cells_for, circulating, edited, every_shape, gather, holds_only,
    unweighed,
};
use crate::explore::spatial::Plane;
use crate::explore::trade::{TRADE_REACH, Terms, TradeRow};
use crate::explore::world::audit::Audit;
use crate::explore::{
    BagAction, Calling, CarriedItem, Change, Definitions, Kind, LootAction, PickupRefusal, Pos,
    Query, RegionInput, Rejected, SaveError, SurfaceTuning, TICK_MICROS, TICKS_PER_SECOND,
};
use TradeAction::{Buy, BuyTo, Sell};
use TradeRefusal::*;
use goccha_definitions::json;
use goccha_items::POINT;
use std::{path::Path, sync::LazyLock};

#[path = "caravan_tests.rs"]
mod caravan;
#[path = "duty_tests.rs"]
mod duty;
#[path = "shop_tests.rs"]
mod shop;

const APPRAISAL: &str = include_str!("../../../../../content/knowledge/appraisal.tsv");
const COMBAT: &str = include_str!("../../../../../client/combat.tsv");
const VITALS: &str = include_str!("../../../../../content/vitals/metabolism.tsv");

fn journey(seed: u64, content: &Content) -> World {
    let region = RegionInput::from_seed(seed, SurfaceTuning::for_radius(64));
    World::expedition(
        seed,
        &region,
        content,
        APPRAISAL,
        COMBAT,
        VITALS,
        Dungeons::built_in(),
    )
    .unwrap()
}

fn defs(content: &Content) -> Definitions<'_> {
    Definitions {
        content: Some(content),
        appraisal: Some(APPRAISAL),
        combat: Some(COMBAT),
        vitals: Some(VITALS),
        dungeons: Some(Dungeons::built_in()),
    }
}

/// A land with a departure, a shop and prices of its own, so what ships can take any values.
static MARKET: LazyLock<Content> = LazyLock::new(|| {
    let gear = |item, material, labelled| {
        let gear = json!({
            "item": item, "material": material, "worn_points": 0, "labelled": labelled,
        });
        json!({"gear": gear})
    };
    let supply = |item, count| json!({"supply": {"item": item, "count": count}});
    let worths = [
        ("sword", 60),
        ("spear", 92),
        ("scale_armor", 132),
        ("vest", 66),
        ("salve", 12),
        ("whetstone", 16),
        ("scroll_identify", 41),
        ("stone_chunk", 7),
    ];
    let worths = worths.map(|(item, money)| json!({"item": item, "worth_money": money}));
    // So little that gear goes by the `value` of its material alone: 1 for iron, 2.7 for mithril and
    // 6 for gold. Clay is of tier 0 and has no price here, which nobody may learn from a piece that
    // is not identified.
    let tiers = [1, 2, 3].map(|tier| json!({"tier": tier, "scarcity_permille": 1}));
    let goods = json!([
        gear("sword", "iron", true),
        gear("spear", "iron", true),
        gear("vest", "iron", true),
        gear("scale_armor", "iron", true),
        gear("sword", "mithril", false),
        supply("whetstone", 2),
        supply("salve", 2),
        supply("scroll_identify", 1),
    ]);
    let stock = json!([
        gear("sword", "iron", true),
        gear("vest", "iron", true),
        supply("salve", 3),
        supply("whetstone", 2),
        supply("scroll_identify", 2),
    ]);
    let lots = [("whetstone", 6), ("salve", 9), ("scroll_identify", 6)];
    let lots = json!(lots.map(|(item, count)| json!({"item": item, "count": count})));
    let price = |field: &str, value| Change::new(Kind::Prices, None, field, value);
    OWN.with(&[
        price("/shop_asks_permille", json!(1000)),
        price("/shop_pays_permille", json!(500)),
        price("/unidentified_permille", json!(500)),
        price("/worn_out_permille", json!(500)),
        price("/items", json!(worths)),
        price("/tiers", json!(tiers)),
        Change::new(Kind::Departure, None, "/goods", goods),
        Change::new(Kind::Shop, None, "/stock", stock),
        Change::new(Kind::Shop, None, "/money", 500),
        Change::new(Kind::TradingHouse, None, "/supplies", lots),
    ])
    .unwrap()
});

/// The traveller beside the shopkeeper, and the audit since the journey began.
#[derive(Clone)]
struct Visit {
    world: World,
    audit: Audit,
    keeper: ObservedId,
}

impl Visit {
    fn new(content: &Content) -> Self {
        Self::begun(journey(7, content))
    }

    /// Picks up what fits at the departure, then walks to the store and waits there.
    fn begun(mut world: World) -> Self {
        let mut audit = world.audit().unwrap();
        for item in world.objects().items {
            gather(&mut world, item.observed_id).ok();
            audit.check(&world).unwrap();
        }
        let keeper = to_the_store(&mut world, &mut audit);
        Self {
            world,
            audit,
            keeper,
        }
    }

    /// Back at the counter. Whoever went out of sight is known by nothing from before.
    fn meet_again(&mut self) {
        let store = store(&mut self.world);
        self.keeper = shown_at(&self.world, store).unwrap();
    }

    /// With the iron sword and the vest worn, and the rest packed to one side.
    fn dressed(mut self) -> Self {
        for name in ["鉄製の剣", "鉄製の胸当て"] {
            let id = named(&self.view().bag, name).item.observed_id;
            self.world.bag_action(BagAction::Equip(id)).unwrap();
        }
        self.world.bag_action(BagAction::Pack).unwrap();
        self.audit = self.world.audit().unwrap();
        self
    }

    fn view(&self) -> TradeView {
        self.world.query_trade(self.keeper).unwrap()
    }

    fn shop(&self) -> crate::explore::identity::PersistentId {
        let keeper = self.target(self.keeper);
        self.world.individuals.kept_shop(keeper).unwrap()
    }

    fn purses(&self) -> (u64, u64) {
        let people = &self.world.individuals;
        (
            self.world.money().unwrap(),
            people.purse(self.shop()).unwrap(),
        )
    }

    fn target(&self, id: ObservedId) -> crate::explore::identity::PersistentId {
        let me = self.world.control.0;
        let read = self.world.individuals.read_observer(me, |seen, _| {
            seen.unwrap().records.get(&id).map(|k| k.target)
        });
        read.unwrap()
    }

    /// The game's answer. The price shown moves with an accepted piece, a refusal is the one
    /// the row showed and changes nothing at all, and nothing is ever gained or lost.
    fn trade(&mut self, action: TradeAction) -> Result<(), TradeRefusal> {
        let view = self.view();
        let (rows, id) = match action {
            Buy(id) | BuyTo(id, ..) => (&view.shop, id),
            Sell(id) => (&view.bag, id),
        };
        let row = rows.iter().find(|row| row.item.observed_id == id);
        let (before, (mine, theirs)) = (self.world.clone(), self.purses());
        assert_eq!((view.money, view.shop_money), (mine, theirs));
        let answer = self.world.trade(self.keeper, action);
        assert_eq!(answer.err(), row.map_or(Some(Unavailable), |r| r.refusal));
        if answer.is_err() {
            assert!(self.world == before, "{answer:?} changed the world");
        } else {
            let money = row.unwrap().price_money.unwrap();
            let expected = match action {
                Buy(_) | BuyTo(..) => (mine - money, theirs + money),
                Sell(_) => (mine + money, theirs - money),
            };
            assert_eq!(self.purses(), expected);
        }
        self.audit.check(&self.world).unwrap();
        answer
    }

    /// The same for an exchange: it answers what its terms told, and keeps them.
    fn exchange(&mut self, piece: ObservedId, goods: &[ObservedId]) -> Result<(), TradeRefusal> {
        let told = self.terms(piece, goods);
        let (before, (mine, theirs)) = (self.world.clone(), self.purses());
        let answer = self.world.exchange(self.keeper, piece, goods);
        assert_eq!(answer.err(), told.map_or_else(Some, |t| t.refusal));
        if answer.is_err() {
            assert!(self.world == before, "{answer:?} changed the world");
        } else {
            let Terms {
                price_money: price,
                goods_money: worth,
                ..
            } = told.unwrap();
            assert_eq!(
                self.purses(),
                (mine + price - worth, theirs + worth - price)
            );
        }
        self.audit.check(&self.world).unwrap();
        answer
    }

    fn terms(&self, piece: ObservedId, goods: &[ObservedId]) -> Result<Terms, TradeRefusal> {
        let before = self.world.clone();
        let told = self.world.query_exchange(self.keeper, piece, goods);
        assert!(self.world == before);
        told
    }

    /// The shop kept by `who` filled to `money`.
    fn fund(&mut self, who: ObservedId, money: u64) {
        let shop = self.world.individuals.kept_shop(self.target(who)).unwrap();
        self.world.individuals.fund(shop, money);
        self.audit = self.world.audit().unwrap();
    }

    /// The traveller's own purse filled to `money`.
    fn earn(&mut self, money: u64) {
        let me = self.world.control.0;
        self.world.individuals.fund(me, money);
        self.audit = self.world.audit().unwrap();
    }
}

fn ids(rows: &[TradeRow]) -> Vec<ObservedId> {
    rows.iter().map(|r| r.item.observed_id).collect()
}

fn shown_at(world: &World, place: Pos) -> Option<ObservedId> {
    let people = world.objects().residents.into_iter();
    let mut there = people.filter(|r| r.visible && r.position == place);
    there.next().map(|r| r.observed_id)
}

fn store(world: &mut World) -> Pos {
    let keeper = world.individuals.residents()[0];
    let (x, y) = world
        .individuals
        .resident_mut(keeper)
        .1
        .round
        .as_ref()
        .unwrap()
        .stops[0]
        .place;
    Pos { x, y }
}

/// Walks to the store and waits there for the one who keeps it.
fn to_the_store(world: &mut World, audit: &mut Audit) -> ObservedId {
    let store = store(world);
    world.apply(Command::MoveTo(store)).unwrap();
    for _ in 0..20 * TICKS_PER_SECOND {
        world.advance(TICK_MICROS);
        audit.check(world).unwrap();
        if let Some(keeper) = shown_at(world, store)
            && world.query_trade(keeper).is_ok()
        {
            world.apply(Command::Stop).unwrap();
            return keeper;
        }
    }
    panic!("no trade at the store");
}

fn row(rows: &[TradeRow], is: impl Fn(&CarriedItem) -> bool) -> &TradeRow {
    rows.iter().find(|row| is(&row.item)).unwrap()
}

fn named<'a>(rows: &'a [TradeRow], name: &str) -> &'a TradeRow {
    row(rows, |item| item.name == name)
}

fn unknown(rows: &[TradeRow]) -> &TradeRow {
    row(rows, |item| !item.identified)
}

/// `content` where a shop deals in `item` at `worth`, or not at all.
fn worth(content: &Content, item: &str, worth: Option<u32>) -> Content {
    let items = &content.prices().items;
    let at = items.iter().position(|w| w.item.as_str() == item).unwrap();
    let field = format!("/items/{at}/worth_money");
    let change = Change::new(Kind::Prices, None, &field, json!(worth));
    content.with(&[change]).unwrap()
}

/// The shop asks the worth and pays half. An unidentified piece counts for half of its type.
#[test]
fn a_price_follows_from_the_type_the_material_and_what_is_known() {
    let mut visit = Visit::new(&MARKET);
    let TradeView {
        money,
        shop_money,
        shop,
        bag,
    } = visit.view();
    assert_eq!((money, shop_money), (0, 500));
    let shown = |rows: &[TradeRow]| -> Vec<_> {
        let line = |r: &TradeRow| (r.item.name.clone(), r.item.count, r.price_money.unwrap());
        rows.iter().map(line).collect()
    };
    let line = |name: &str, count, money| (name.to_owned(), count, money);
    assert_eq!(
        shown(&shop),
        [
            line("鉄製の剣", 1, 60),
            line("鉄製の胸当て", 1, 66),
            line("薬草軟膏", 1, 12),
            line("薬草軟膏", 1, 12),
            line("薬草軟膏", 1, 12),
            line("砥石", 1, 16),
            line("砥石", 1, 16),
            line("鑑定の巻物", 1, 41),
            line("鑑定の巻物", 1, 41),
        ]
    );
    let pays = shown(&bag);
    for expected in [
        line("鉄製の剣", 1, 30),
        line("未鑑定の剣", 1, 15),
        line("薬草軟膏", 2, 6),
        line("鑑定の巻物", 1, 20),
    ] {
        assert!(pays.contains(&expected), "{expected:?} in {pays:?}");
    }
    for r in shop {
        assert_eq!(r.refusal, Some(InsufficientMoney));
        assert!(r.item.identified && r.item.actions.is_empty() && r.item.x == -1);
    }
    let rare = unknown(&bag).item.observed_id;
    visit.trade(Sell(rare)).unwrap();
    assert_eq!(unknown(&visit.view().shop).price_money, Some(30));
}

/// Where being rare is worth nothing, gear goes by what its material is worth by itself.
#[test]
fn gear_is_worth_no_less_than_its_substance() {
    let prices = Prices::new(&MARKET);
    let catalog = crate::explore::catalog(&MARKET);
    for (item, iron, mithril) in [
        ("sword", 60, 162),
        ("spear", 92, 248),
        ("vest", 66, 178),
        ("scale_armor", 132, 356),
    ] {
        for (material, asked) in [("iron", iron), ("mithril", mithril)] {
            let piece = catalog.equipment(item, material).unwrap();
            assert_eq!(prices.ask(&piece, true), Some(asked), "{material} {item}");
            assert_eq!(prices.ask(&piece, false), Some(iron / 2), "{item}");
        }
    }
}

/// The numbers of iron the owner agreed to (#124), and what the others are worth beside it by what
/// they do (#283), as the shipped files give them: they are to change there and here together.
#[test]
#[ignore = "balance: sword, vest, spear and scale armor of iron 240, 240, 120, 480 (#124), of steel 1156, 1291, 522, 2748, of mithril 4746, 4915, 2157, 10551 (#283, #414); the shop has 3000 and a sword and a vest of iron and of steel, plus an iron dagger 180, hatchet 290 and mace 510; the unlabelled sword 60, once read 396"]
fn shipped_gear_is_worth_what_was_agreed() {
    let prices = Prices::new(&CONTENT);
    let catalog = crate::explore::catalog(&CONTENT);
    for (material, expected) in [
        ("iron", [240, 240, 120, 480]),
        ("steel", [1156, 1291, 522, 2748]),
        ("mithril", [4746, 4915, 2157, 10551]),
    ] {
        let asked = ["sword", "vest", "spear", "scale_armor"].map(|item| {
            let piece = catalog.equipment(item, material).unwrap();
            prices.ask(&piece, true).unwrap()
        });
        println!("sword, vest, spear, scale armor of {material}: {asked:?}");
        assert_eq!(asked, expected, "{material}");
    }
    // What the shop opens with to pay for it all, and the gear on its shelf.
    let mut visit = Visit::new(&CONTENT);
    assert_eq!(visit.purses(), (0, 3000));
    let shelf = visit.view().shop;
    let gear = shelf.iter().filter(|row| !row.item.slot.is_empty());
    let gear: Vec<_> = gear
        .map(|row| (row.item.name.as_str(), row.price_money.unwrap()))
        .collect();
    let agreed = [
        ("鉄製の剣", 240),
        ("鉄製の胸当て", 240),
        ("鋼製の剣", 1156),
        ("鋼製の胸当て", 1291),
        ("鉄製の短剣", 180),
        ("鉄製の手斧", 290),
        ("鉄製のメイス", 510),
    ];
    println!("on the shelf: {gear:?}");
    assert_eq!(gear, agreed);
    // The unlabelled sword of the departure, unknown and known.
    let unlabelled = unknown(&visit.view().bag).clone();
    assert_eq!(
        (unlabelled.item.name.as_str(), unlabelled.price_money),
        ("未鑑定の剣", Some(60))
    );
    let id = unlabelled.item.observed_id;
    visit
        .world
        .bag_action(BagAction::IdentifyScroll(id))
        .unwrap();
    let known = named(&visit.view().bag, "銀製の剣").clone();
    println!(
        "the unlabelled sword: {:?}, once read {:?}",
        unlabelled.price_money, known.price_money
    );
    assert_eq!((known.item.observed_id, known.price_money), (id, Some(396)));
}

/// The owner (#120): 「傷みに応じて値が下がる」, 「半分まで」. What is left of the
/// worth is rounded up, and what the shop pays of it down.
#[test]
fn the_price_of_a_known_piece_falls_with_its_wear_to_half() {
    let catalog = crate::explore::catalog(&MARKET);
    let priced = |prices: &Prices, item, wear, known| {
        let mut piece = catalog.equipment(item, "iron").unwrap();
        piece.damage(wear * POINT);
        (
            prices.ask(&piece, known).unwrap(),
            prices.pay(&piece, known).unwrap(),
        )
    };
    // The market's gear goes by its substance, which is 1 for iron.
    let at = |item, whole| worth(&MARKET, item, Some(whole));
    for (item, whole, wear, expected) in [
        ("sword", 240, 0, (240, 120)),
        ("sword", 240, 1, (237, 118)),
        // As it lies at the departure, 28 of 40.
        ("sword", 240, 12, (204, 102)),
        ("sword", 240, 39, (123, 61)),
        ("sword", 240, 40, (120, 60)),
        ("sword", 240, 41, (120, 60)),
        // 1,141.55 and 578 are left of 1,156, 236.57 of 240.
        ("sword", 1156, 1, (1142, 571)),
        ("sword", 1156, 40, (578, 289)),
        ("vest", 240, 1, (237, 118)),
        ("vest", 240, 35, (120, 60)),
    ] {
        let prices = Prices::new(&at(item, whole));
        let told = priced(&prices, item, wear, true);
        assert_eq!(told, expected, "{item} of {whole} worn by {wear}");
        // Unread it is a piece of its type, however worn.
        let told = priced(&prices, item, wear, false);
        let half = (u64::from(whole) / 2, u64::from(whole) / 4);
        assert_eq!(told, half, "{item} of {whole} worn by {wear}");
    }
    // How far is the definitions' to say.
    for (share, broken) in [(750, (180, 90)), (1000, (240, 120))] {
        let other = [("/worn_out_permille", share)];
        let prices = Prices::new(&edited(&at("sword", 240), Kind::Prices, None, other));
        assert_eq!(priced(&prices, "sword", 40, true), broken);
    }
}

/// More wear never makes a piece dearer, and no worn piece costs less than the shop pays for it
/// once mended, down to the last coin.
#[test]
fn a_worn_piece_is_never_dearer_nor_worth_mending_for_the_shop() {
    // As close together as what the shop asks and pays may be.
    let close = [
        ("/shop_pays_permille", 1000),
        ("/shop_asks_permille", 2000),
        ("/worn_out_permille", 500),
    ];
    let close = edited(&CONTENT, Kind::Prices, None, close);
    let cheap = [1, 2, 3, 7].map(|money| worth(&MARKET, "sword", Some(money)));
    let mut seen = 0;
    for content in [&*CONTENT, &*MARKET, &close].into_iter().chain(&cheap) {
        let prices = Prices::new(content);
        let catalog = crate::explore::catalog(content);
        for item in shipped::weapons().chain(shipped::armors()) {
            for made_of in content.materials() {
                let mut piece = catalog.equipment(item, made_of.id.as_str()).unwrap();
                let Some(whole) = prices.pay(&piece, true) else {
                    continue;
                };
                let (mut asked, mut paid) = (u64::MAX, u64::MAX);
                // Hundredths of a point, down to the last.
                let gauge = piece.gauge().unwrap();
                for wear in (0..gauge.whole).step_by(7).chain([gauge.whole]) {
                    let ask = prices.ask(&piece, true).unwrap();
                    let pay = prices.pay(&piece, true).unwrap();
                    let what = format!("{} {item} worn by {wear}", made_of.id);
                    assert!(ask <= asked && pay <= paid, "{what}");
                    assert!(whole <= ask, "{what}: {whole} for {ask}");
                    (asked, paid) = (ask, pay);
                    seen += 1;
                    piece.damage(7);
                }
            }
        }
    }
    assert!(seen > 1000, "{seen}");
}

/// A worn sword off the shelf, made whole with stones that cost nothing, brings less than it was
/// bought for. Every row on the way goes by the wear the piece has then.
#[test]
fn buying_mending_and_selling_never_pays() {
    let sword = |material: &str, worn: u16| {
        json!({"gear": {
            "item": "sword", "material": material, "worn_points": worn, "labelled": true,
        }})
    };
    let stones = json!([{"supply": {"item": "whetstone", "count": 5}}]);
    let content = MARKET.with(&[
        Change::new(Kind::Departure, None, "/goods", stones),
        Change::new(Kind::Shop, None, "/stock", json!([sword("iron", 39)])),
    ]);
    let mut visit = Visit::new(&content.unwrap());
    visit.earn(100);
    let bought = named(&visit.view().shop, "鉄製の剣").clone();
    // Of the 60 of a whole one, 30.75.
    assert_eq!(bought.price_money, Some(31));
    let id = bought.item.observed_id;
    visit.trade(Buy(id)).unwrap();
    let is = |r: &CarriedItem| r.observed_id == id;
    let mut paid = vec![row(&visit.view().bag, is).price_money.unwrap()];
    visit.world.bag_action(BagAction::Equip(id)).unwrap();
    for _ in 0..5 {
        let stone = named(&visit.view().bag, "砥石").item.observed_id;
        visit.world.bag_action(BagAction::Use(stone)).unwrap();
        let mut bare = visit.world.clone();
        bare.bag_action(BagAction::Unequip(id)).unwrap();
        let view = bare.query_trade(visit.keeper).unwrap();
        paid.push(row(&view.bag, is).price_money.unwrap());
    }
    // With 1, 9, 17, 25, 33 and 40 of 40 left.
    assert_eq!(paid, [15, 18, 21, 24, 27, 30]);
    visit.world.bag_action(BagAction::Unequip(id)).unwrap();
    visit.audit = visit.world.audit().unwrap();
    visit.trade(Sell(id)).unwrap();
    assert_eq!(visit.purses().0, 100 - 31 + 30);
    // Mended, it is dearer to have back.
    assert_eq!(row(&visit.view().shop, is).price_money, Some(60));
}

/// The same with a kit of the shop's own, at the prices that ship.
#[test]
#[ignore = "balance: whoever buys a worn piece and a kit, mends and sells loses money"]
fn buying_a_kit_to_mend_what_is_bought_never_pays() {
    let gear = |item: &str, worn: u16| {
        json!({"gear": {
            "item": item, "material": "iron", "worn_points": worn, "labelled": true,
        }})
    };
    let kits = json!({"supply": {"item": "repair_kit", "count": 2}});
    let stock = json!([gear("sword", 39), gear("vest", 34), kits]);
    let content = edited(&CONTENT, Kind::Shop, None, [("/stock", stock)]);
    let mut visit = Visit::new(&content).dressed();
    visit.earn(1000);
    for name in ["鉄製の剣", "鉄製の胸当て"] {
        let before = visit.purses().0;
        let piece = named(&visit.view().shop, name).clone();
        let kit = named(&visit.view().shop, "修理キット").clone();
        let id = piece.item.observed_id;
        visit.trade(Buy(id)).unwrap();
        visit.trade(Buy(kit.item.observed_id)).unwrap();
        visit.world.bag_action(BagAction::Repair(id)).unwrap();
        visit.audit = visit.world.audit().unwrap();
        visit.trade(Sell(id)).unwrap();
        let after = visit.purses().0;
        println!("{name}: {before} before, {after} after");
        assert!(after < before, "{name}");
    }
}

/// The rule of #124 has no number for tiers 4 and 5, so the shipped files leave them out.
#[test]
fn no_shop_deals_in_a_known_piece_whose_material_has_no_price() {
    let raised = edited(&CONTENT, Kind::Loot, None, [("/circulating_tier", 4)]);
    let mut visit = Visit::new(&cached(&raised, "adamantite"));
    // Unknown it is a sword like any other.
    let id = unknown(&visit.view().bag).item.observed_id;
    assert_eq!(unknown(&visit.view().bag).price_money, Some(60));
    visit
        .world
        .bag_action(BagAction::IdentifyScroll(id))
        .unwrap();
    visit.audit = visit.world.audit().unwrap();
    let known = named(&visit.view().bag, "アダマンタイト製の剣").clone();
    assert_eq!((known.price_money, known.refusal), (None, Some(NotTraded)));
    assert_eq!(visit.trade(Sell(id)), Err(NotTraded));
}

/// The game as it ships, whatever its values: what can be sold is sold, and what that buys bought.
#[test]
fn the_shipped_shop_trades() {
    let mut visit = Visit::new(&CONTENT);
    let sold = ids(&visit.view().bag).into_iter();
    assert!(sold.filter(|&id| visit.trade(Sell(id)).is_ok()).count() > 0);
    let bought = ids(&visit.view().shop).into_iter();
    let bought = bought.filter(|&id| visit.trade(Buy(id)).is_ok());
    assert!(bought.count() > 0);
}

/// What a scrap brings is settled with the prices of gear in mind: 15 times what its material
/// multiplies a value by (#124).
#[test]
fn scraps_off_a_body_sell_one_by_one_and_come_back() {
    let prices = Prices::new(&CONTENT);
    let catalog = crate::explore::catalog(&CONTENT);
    let mut visit = Visit::new(&CONTENT);
    // For what the scraps cost to buy back.
    let bag = visit.view().bag;
    let gear = bag
        .iter()
        .find(|r| !r.item.slot.is_empty() && r.refusal.is_none());
    visit.trade(Sell(gear.unwrap().item.observed_id)).unwrap();
    for (id, asked, paid) in [("chitin_scrap", 21, 10), ("leather_scrap", 13, 6)] {
        let scrap = catalog.supply(id).unwrap().with_label(true);
        let price = (prices.ask(&scrap, true), prices.pay(&scrap, true));
        assert_eq!(price, (Some(asked), Some(paid)), "{id}");

        let people = &mut visit.world.individuals;
        let traveller = visit.world.control.0;
        let at = people.read_character(traveller, |at, _, _| at);
        let plane = people.plane(traveller);
        for _ in 0..2 {
            people.spawn_one(Components {
                item: Some(scrap.clone()),
                position: Some(at),
                plane: Some(plane),
                ..Components::default()
            });
        }
        visit.world.refresh_objects();
        visit.audit = visit.world.audit().unwrap();
        for item in visit.world.objects().items {
            if item.appearance == id {
                visit
                    .world
                    .apply(Command::PickUp(item.observed_id))
                    .unwrap();
            }
        }
        let name = scrap.identified_name();
        let pile = named(&visit.view().bag, &name).clone();
        assert_eq!((pile.item.count, pile.price_money), (2, Some(paid)));
        let money = visit.view().money;
        visit.trade(Sell(pile.item.observed_id)).unwrap();
        let shelf = named(&visit.view().shop, &name).clone();
        assert_eq!((shelf.item.count, shelf.price_money), (1, Some(asked)));
        assert_eq!(visit.view().money, money + paid);
        let piece = visit.target(shelf.item.observed_id);
        visit.trade(Buy(shelf.item.observed_id)).unwrap();
        assert_eq!(visit.target(shelf.item.observed_id), piece);
        assert_eq!(named(&visit.view().bag, &name).item.count, 2);
    }
}

/// Nor from the item definitions, which give each its size and its name.
#[test]
fn nothing_in_the_world_is_missing_from_the_prices() {
    let prices = Prices::new(&CONTENT);
    let mut finds = std::collections::BTreeSet::new();
    for seed in [1, 7, 42] {
        for (_, parts) in journey(seed, &CONTENT).individuals.projection().1 {
            let Some(item) = parts.item else { continue };
            assert!(prices.names(&item), "{}", item.appearance());
            finds.insert(item.appearance().to_owned());
        }
    }
    for lying in ["stone_chunk", "silver_ring"] {
        assert!(finds.contains(lying), "{lying}");
    }
}

#[test]
fn trading_all_one_can_both_ways_keeps_every_coin_and_piece() {
    // The unknown sword is of mithril and worth much once identified, so the money runs out.
    let content = edited(&MARKET, Kind::Shop, None, [("/money", 60)]);
    let mut visit = Visit::new(&content);
    let total = visit.purses().0 + visit.purses().1;
    let mut refused = Vec::new();
    let mut trades = 0;
    let sword = named(&visit.view().bag, "鉄製の剣").item.observed_id;
    visit.world.bag_action(BagAction::Equip(sword)).unwrap();
    for round in 0..3 {
        for buying in [false, true] {
            // One piece of each row in turn, until nothing more changes hands.
            loop {
                let view = visit.view();
                let rows = if buying { view.shop } else { view.bag };
                let mut any = false;
                for id in rows.iter().map(|r| r.item.observed_id) {
                    match visit.trade(if buying { Buy(id) } else { Sell(id) }) {
                        Ok(()) => (any, trades) = (true, trades + 1),
                        Err(why) => refused.push(why),
                    }
                }
                if !any {
                    break;
                }
            }
            assert_eq!(visit.purses().0 + visit.purses().1, total, "round {round}");
        }
    }
    assert!(trades > 20, "{trades}");
    for why in [Equipped, GoodsNeeded, InsufficientMoney] {
        assert!(refused.contains(&why), "{why:?} never came up");
    }
}

/// As from a body: onto the stack there or into free cells, or not at all.
#[test]
fn a_purchase_for_one_cell_goes_there_or_nowhere() {
    let mut visit = Visit::new(&MARKET).dressed();
    visit.earn(200);
    let bag = visit.view().bag;
    let corner = |r: &TradeRow| (r.item.x as u8, r.item.y as u8);
    let stones = corner(named(&bag, "砥石"));
    let spear = corner(named(&bag, "鉄製の槍"));
    let id = |visit: &Visit, name: &str| named(&visit.view().shop, name).item.observed_id;
    let (stone, vest) = (id(&visit, "砥石"), id(&visit, "鉄製の胸当て"));
    // On another piece, over the edge, and past it, though there is room elsewhere.
    let before = visit.world.clone();
    let nowhere = [
        (vest, stones),
        (stone, spear),
        (vest, (7, 0)),
        (stone, (8, 0)),
        (stone, (0, 9)),
    ];
    for (piece, (x, y)) in nowhere {
        let answer = visit.world.trade(visit.keeper, BuyTo(piece, x, y));
        assert_eq!(answer, Err(NoSpace), "{x}, {y}");
        assert!(visit.world == before);
    }
    visit.trade(BuyTo(stone, stones.0, stones.1)).unwrap();
    assert_eq!(named(&visit.view().bag, "砥石").item.count, 3);
    let shape = |r: &TradeRow| (r.item.width, r.item.height);
    let (width, height) = shape(named(&visit.view().shop, "鉄製の胸当て"));
    let free = |x: u8, y: u8| {
        let mut taken = visit.view().bag;
        taken.retain(|r| !r.item.equipped);
        taken.retain(|r| {
            let (at, (w, h)) = (corner(r), shape(r));
            x < at.0 + w && at.0 < x + width && y < at.1 + h && at.1 < y + height
        });
        taken.is_empty()
    };
    // The last free place, which is not where it would go by itself.
    let mut cells = (0..4u8).flat_map(|y| (0..=8 - width).map(move |x| (x, y)));
    let (x, y) = cells
        .rfind(|&(x, y)| y + height <= 4 && free(x, y))
        .unwrap();
    let mut anywhere = visit.clone();
    visit.trade(BuyTo(vest, x, y)).unwrap();
    anywhere.trade(Buy(vest)).unwrap();
    let lies = |visit: &Visit| {
        let bag = visit.view().bag;
        corner(bag.iter().find(|r| r.item.observed_id == vest).unwrap())
    };
    assert_eq!(lies(&visit), (x, y));
    assert_ne!(lies(&anywhere), (x, y));
}

/// Off the ground and out of the shop, by itself and to every cell.
#[test]
fn whatever_an_empty_bag_holds_goes_into_it_off_the_ground_and_over_the_counter() {
    let mut visit = Visit::new(&MARKET);
    visit.earn(10_000);
    for row in visit.view().bag {
        let id = row.item.observed_id;
        visit.world.bag_action(BagAction::Drop(id)).unwrap();
    }
    let here = visit.world.observe().player.position;
    for (item, cells) in every_shape() {
        let mut visit = visit.clone();
        let piece = visit.world.individuals.spawn_one(Components {
            item: Some(item.clone()),
            position: Some(here),
            plane: Some(Plane::default()),
            ..Components::default()
        });
        visit.world.refresh_objects();
        let known = visit
            .world
            .individuals
            .read_observer(visit.world.control.0, |seen, _| {
                let mut records = seen.unwrap().records.iter();
                records.find(|(_, k)| k.target == piece).map(|(&id, _)| id)
            });
        let id = known.unwrap();
        let [free, not] = cells_for(cells);
        let lying = visit.world.clone();
        visit.world.apply(Command::PickUp(id)).unwrap();
        holds_only(&visit.world, id, &item, cells, None);
        visit.audit = visit.world.audit().unwrap();
        visit.trade(Sell(id)).unwrap();
        let mut bought = visit.clone();
        bought.trade(Buy(id)).unwrap();
        holds_only(&bought.world, id, &item, cells, None);
        for (x, y) in free {
            let mut w = lying.clone();
            w.apply(Command::PickUpTo(id, x, y)).unwrap();
            holds_only(&w, id, &item, cells, Some((x, y)));
            let mut w = visit.world.clone();
            w.trade(visit.keeper, BuyTo(id, x, y)).unwrap();
            holds_only(&w, id, &item, cells, Some((x, y)));
        }
        for (x, y) in not {
            let mut w = lying.clone();
            let refused = Err(Rejected::Pickup(PickupRefusal::NoSpace));
            assert_eq!(w.apply(Command::PickUpTo(id, x, y)), refused);
            assert!(w == lying);
            let mut w = visit.world.clone();
            assert_eq!(w.trade(visit.keeper, BuyTo(id, x, y)), Err(NoSpace));
            assert!(w == visit.world);
        }
    }
}

/// v1 `reputation_tests.gd`: no round trip leaves the traveller richer.
#[test]
fn selling_and_buying_back_never_pays() {
    for money in [1, 2, 3, 7] {
        let mut visit = Visit::new(&worth(&MARKET, "salve", Some(money)));
        let salve = named(&visit.view().bag, "薬草軟膏").clone();
        assert_eq!(salve.price_money, Some((money as u64 / 2).max(1)));
        visit.trade(Sell(salve.item.observed_id)).unwrap();
        let ask = named(&visit.view().shop, "薬草軟膏").price_money.unwrap();
        assert_eq!(ask, u64::from(money.max(2)));
        assert!(ask > salve.price_money.unwrap());
    }
}

#[test]
fn a_piece_sold_and_bought_back_is_the_same_one_under_the_same_handle() {
    let mut visit = Visit::new(&MARKET);
    let bag = visit.view().bag;
    let spear = named(&bag, "鉄製の槍").item.clone();
    let vest = named(&bag, "鉄製の胸当て").item.observed_id;
    let piece = visit.target(spear.observed_id);
    let item = visit.world.individuals.item(piece).unwrap();
    visit.trade(Sell(vest)).unwrap();
    visit.trade(Sell(spear.observed_id)).unwrap();
    // It is no longer the traveller's, for any other command.
    let bag = |w: &World| w.objects().bag;
    let mine = |w: &World| bag(w).items.iter().any(|r| r.name == "鉄製の槍");
    assert!(!mine(&visit.world));
    assert!(visit.world.query(Query::PickUp(spear.observed_id)).is_err());
    let equip = BagAction::Equip(spear.observed_id);
    assert!(visit.world.bag_action(equip).is_err());
    assert_eq!(
        visit.world.individuals.stocked(visit.shop(), piece),
        Some(item.clone())
    );
    // 33 for the vest and 46 for the spear do not make its 92.
    let shelf = named(&visit.view().shop, "鉄製の槍").clone();
    assert_eq!(shelf.item.observed_id, spear.observed_id);
    assert_eq!(visit.trade(Buy(spear.observed_id)), Err(InsufficientMoney));
    let armor = named(&visit.view().bag, "鉄製の鱗鎧").item.observed_id;
    visit.trade(Sell(armor)).unwrap();
    visit.trade(Buy(spear.observed_id)).unwrap();
    assert!(mine(&visit.world));
    assert_eq!(visit.target(spear.observed_id), piece);
    assert_eq!(visit.world.individuals.item(piece), Some(item));
    visit.world.bag_action(equip).unwrap();
    visit.audit.check(&visit.world).unwrap();
}

/// The last of a row goes first, so what stays is still the row a quick slot or a hand names.
#[test]
fn what_is_left_of_a_row_in_the_bag_keeps_its_handle() {
    let mut visit = Visit::new(&MARKET);
    let salve = named(&visit.view().bag, "薬草軟膏").item.clone();
    assert_eq!(salve.count, 2);
    let weight = visit.world.objects().bag.weight_g;
    visit.trade(Sell(salve.observed_id)).unwrap();
    let left = named(&visit.view().bag, "薬草軟膏").item.clone();
    assert_eq!((left.observed_id, left.count), (salve.observed_id, 1));
    let bag = visit.world.objects().bag;
    assert_eq!(bag.weight_g, weight - left.weight_g);
}

/// Among others just like it, whether the shop's own were seen before it or after.
#[test]
fn a_supply_sold_is_the_very_one_that_is_bought_back() {
    let salves = |visit: &Visit| -> Vec<ObservedId> {
        let shop = visit.view().shop;
        let salves = shop.iter().filter(|r| r.item.name == "薬草軟膏");
        salves
            .inspect(|r| assert_eq!(r.item.count, 1))
            .map(|r| r.item.observed_id)
            .collect()
    };
    for theirs_seen_first in [false, true] {
        let mut visit = Visit::new(&MARKET);
        let vest = named(&visit.view().bag, "鉄製の胸当て").item.observed_id;
        visit.trade(Sell(vest)).unwrap();
        if theirs_seen_first {
            // One of the shop's own goes into the bag and is the one sold again.
            let theirs = *salves(&visit).last().unwrap();
            visit.trade(Buy(theirs)).unwrap();
        }
        let before = salves(&visit);
        let row = named(&visit.view().bag, "薬草軟膏").item.observed_id;
        visit.trade(Sell(row)).unwrap();
        let after = salves(&visit);
        let sold: Vec<_> = after.iter().filter(|id| !before.contains(id)).collect();
        let &[&sold] = &sold[..] else {
            panic!("{before:?} became {after:?}")
        };
        assert_eq!(sold > before[0], theirs_seen_first);
        let piece = visit.target(sold);
        visit.trade(Buy(sold)).unwrap();
        assert_eq!(visit.target(sold), piece);
        assert_eq!(salves(&visit), before);
        let people = &visit.world.individuals;
        assert!(people.carried(visit.world.control.0, piece).is_some());
    }
}

/// What the owner asked for (#120): a shop short of money makes up for it in goods. Whatever is
/// chosen, it comes to what selling the piece and then buying the goods one by one comes to where
/// the shop has money enough: the same refused, and the same world down to every cell and coin.
#[test]
fn an_exchange_is_a_sale_and_then_the_purchases() {
    let mut begun = Visit::new(&MARKET);
    begun.earn(20);
    let mut refused = Vec::new();
    let mut kept = 0;
    let TradeView { shop, bag, .. } = begun.view();
    let bag = ids(&bag);
    // The gear, two of the salves, a whetstone and a scroll.
    let shelf = ids(&[&shop[..4], &shop[5..6], &shop[7..8]].concat());
    for (piece, chosen) in bag
        .iter()
        .flat_map(|&b| (0..1 << shelf.len()).map(move |c| (b, c)))
    {
        let goods: Vec<_> = (0..shelf.len()).filter(|i| chosen >> i & 1 == 1).collect();
        let goods: Vec<_> = goods.into_iter().map(|i| shelf[i]).collect();

        let mut one_by_one = begun.world.clone();
        let keeper = begun.keeper;
        // On this shelf the larger pieces come first, which is the order an exchange packs in.
        let bought = one_by_one.trade(keeper, Sell(piece)).and_then(|()| {
            let mut goods = goods.iter();
            goods.try_for_each(|&id| one_by_one.trade(keeper, Buy(id)))
        });
        let mut at_once = begun.clone();
        let answer = at_once.exchange(piece, &goods);
        assert_eq!(answer.is_ok(), bought.is_ok(), "{piece:?} for {goods:?}");
        if answer.is_ok() {
            assert!(at_once.world == one_by_one, "{piece:?} for {goods:?}");
        }

        // The same at a shop with hardly any money, but for what it cannot pay.
        let mut poor = begun.clone();
        poor.fund(keeper, 10);
        let terms = poor.terms(piece, &goods).unwrap();
        let rest = terms.price_money.saturating_sub(terms.goods_money);
        assert_eq!(terms.short_money, rest.saturating_sub(10));
        match poor.exchange(piece, &goods) {
            Ok(()) => {
                kept += 1;
                let left = poor.purses().1 + begun.purses().1 - 10;
                poor.fund(keeper, left);
                assert!(poor.world == one_by_one, "{piece:?} for {goods:?}");
            }
            Err(why) if matches!(why, GoodsNeeded | ShopCannotPay) => {
                assert!(terms.short_money > 0);
                refused.push(why);
            }
            Err(why) => {
                assert_eq!(answer, Err(why));
                refused.push(why);
            }
        }
    }
    for why in [GoodsNeeded, InsufficientMoney] {
        assert!(refused.contains(&why), "{why:?} never came up");
    }
    assert!(kept > 50, "{kept}");
}

/// The bag's row tells whether to sell, to choose goods or to keep the piece.
#[test]
fn a_shop_short_of_money_says_whether_goods_can_make_up_for_it() {
    let content = edited(&MARKET, Kind::Shop, None, [("/money", 10)]);
    let mut visit = Visit::new(&content);
    let bag = visit.view().bag;
    let of = |name: &str| {
        (
            named(&bag, name).item.observed_id,
            named(&bag, name).refusal,
        )
    };
    // 6, and 66 with 276 on the shelf.
    assert_eq!(of("薬草軟膏").1, None);
    let (armor, refusal) = of("鉄製の鱗鎧");
    assert_eq!(refusal, Some(GoodsNeeded));
    assert_eq!(visit.trade(Sell(armor)), Err(GoodsNeeded));

    let shop = visit.view().shop;
    let on = |name: &str| named(&shop, name).item.observed_id;
    let salves: Vec<_> = shop.iter().filter(|r| r.item.name == "薬草軟膏").collect();
    let salves = salves.iter().map(|r| r.item.observed_id);
    let terms = |goods_money, short_money, refusal| {
        let price_money = 66;
        Ok(Terms {
            price_money,
            goods_money,
            short_money,
            refusal,
        })
    };
    let mut goods: Vec<_> = salves.collect();
    assert_eq!(visit.terms(armor, &[]), terms(0, 56, Some(GoodsNeeded)));
    assert_eq!(visit.terms(armor, &goods), terms(36, 20, Some(GoodsNeeded)));
    assert_eq!(visit.exchange(armor, &goods), Err(GoodsNeeded));
    goods.push(on("砥石"));
    assert_eq!(visit.terms(armor, &goods), terms(52, 4, Some(GoodsNeeded)));
    // Another whetstone is worth more than the armor, by 2 the traveller does not have.
    let whetstones = shop.iter().filter(|r| r.item.name == "砥石");
    let both = whetstones.map(|r| r.item.observed_id);
    let dear: Vec<_> = goods[..3].iter().copied().chain(both).collect();
    assert_eq!(
        visit.terms(armor, &dear),
        terms(68, 0, Some(InsufficientMoney))
    );
    // The 10 the shop has and the sword: it keeps 4 of them.
    assert_eq!(visit.terms(armor, &[on("鉄製の剣")]), terms(60, 0, None));
    visit.exchange(armor, &[on("鉄製の剣")]).unwrap();
    assert_eq!(visit.purses(), (6, 4));
    let sold = named(&visit.view().shop, "鉄製の鱗鎧").clone();
    assert_eq!(
        (sold.item.observed_id, sold.price_money),
        (armor, Some(132))
    );

    // A shelf that cannot make it up, and one that could but for its price.
    for (stock, purse, expected) in [
        (
            json!({"supply": {"item": "salve", "count": 1}}),
            0,
            ShopCannotPay,
        ),
        (
            json!({"gear": {
                "item": "sword", "material": "gold", "worn_points": 0, "labelled": true,
            }}),
            0,
            ShopCannotPay,
        ),
        (
            json!({"gear": {
                "item": "sword", "material": "gold", "worn_points": 0, "labelled": true,
            }}),
            400,
            GoodsNeeded,
        ),
    ] {
        let stock = Change::new(Kind::Shop, None, "/stock", json!([stock]));
        let mut visit = Visit::new(&content.with(&[stock]).unwrap());
        visit.earn(purse);
        let armor = named(&visit.view().bag, "鉄製の鱗鎧").clone();
        assert_eq!(armor.refusal, Some(expected));
        let armor = armor.item.observed_id;
        assert_eq!(visit.terms(armor, &[]), terms(0, 56, Some(expected)));
        let all = ids(&visit.view().shop);
        let answer = visit.exchange(armor, &all);
        assert_eq!(answer.is_ok(), expected == GoodsNeeded, "{answer:?}");
    }
}

/// With every sum told where there is a price, so that whoever chooses sees what is amiss.
#[test]
fn an_exchange_is_refused_for_what_is_amiss_with_it() {
    let mut visit = Visit::new(&worth(&MARKET, "spear", None));
    let view = visit.view();
    let sword = named(&view.bag, "鉄製の剣").item.observed_id;
    let spear = named(&view.bag, "鉄製の槍").item.observed_id;
    let salve = named(&view.shop, "薬草軟膏").item.observed_id;
    let nothing = ObservedId(u32::MAX.try_into().unwrap());
    let keeper = visit.keeper;
    assert_eq!(visit.exchange(spear, &[]), Err(NotTraded));
    for (piece, goods) in [
        (nothing, &[salve][..]),
        (salve, &[]),
        (sword, &[nothing]),
        (sword, &[keeper]),
        (sword, &[sword]),
        (sword, &[salve, salve]),
    ] {
        assert_eq!(visit.exchange(piece, goods), Err(Unavailable), "{goods:?}");
    }
    assert_eq!(
        visit.world.query_exchange(sword, sword, &[salve]),
        Err(Unavailable)
    );
    // What was on the shelf a moment ago.
    let mut later = visit.clone();
    later.earn(100);
    later.trade(Buy(salve)).unwrap();
    assert_eq!(later.exchange(sword, &[salve]), Err(Unavailable));
    visit.world.bag_action(BagAction::Equip(sword)).unwrap();
    assert_eq!(visit.exchange(sword, &[salve]), Err(Equipped));

    // By the bag as it is without the piece sold: one armor for another, never for two.
    let armor = json!({"gear": {
        "item": "scale_armor", "material": "iron", "worn_points": 0, "labelled": true,
    }});
    let stock = Change::new(Kind::Shop, None, "/stock", json!(vec![armor; 8]));
    for (grams, full) in [(8000, TooHeavy), (100, NoSpace)] {
        let weight = Change::new(Kind::Item, Some("scale_armor"), "/base_weight_grams", grams);
        let mut visit = Visit::new(&MARKET.with(&[stock.clone(), weight]).unwrap()).dressed();
        visit.earn(10_000);
        let shelf = ids(&visit.view().shop);
        let refused = shelf.iter().find_map(|&id| visit.trade(Buy(id)).err());
        assert_eq!(refused, Some(full));
        let armor = named(&visit.view().bag, "鉄製の鱗鎧").item.observed_id;
        let left = ids(&visit.view().shop);
        let terms = visit.terms(armor, &left[..2]).unwrap();
        assert_eq!((terms.price_money, terms.goods_money), (66, 264));
        assert_eq!(visit.exchange(armor, &left[..2]), Err(full));
        visit.exchange(armor, &left[..1]).unwrap();

        let me = visit.world.control.0;
        visit.world.injure(me, 10_000, &mut Vec::new());
        assert_eq!(visit.exchange(armor, &left[1..2]), Err(Fallen));
    }
}

/// The order of choosing decides nothing: a small piece never takes the only place for a large one.
#[test]
fn what_is_chosen_goes_into_the_bag_the_largest_first() {
    let gear = |item| {
        let gear = json!({
            "item": item, "material": "iron", "worn_points": 0, "labelled": true,
        });
        json!({"gear": gear})
    };
    let supply = |item, count| json!({"supply": {"item": item, "count": count}});
    // Five of the bag's eight columns.
    let mut goods = vec![gear("spear"); 4];
    goods.push(supply("salve", 2));
    let stock = json!([supply("whetstone", 1), gear("vest")]);
    let content = MARKET.with(&[
        Change::new(Kind::Departure, None, "/goods", json!(goods)),
        Change::new(Kind::Shop, None, "/stock", stock),
        Change::new(Kind::Item, Some("spear"), "/base_weight_grams", 100),
    ]);
    let mut visit = Visit::new(&content.unwrap());
    visit.earn(100);
    let salve = named(&visit.view().bag, "薬草軟膏").item.observed_id;
    // The last three columns are what is left. The block of stone picked up on the way is at their
    // top, and without it there are two free rows above the salves, the only place for the vest.
    let block = named(&visit.view().bag, "石材").item.observed_id;
    for to in [
        BagAction::Pack,
        BagAction::Move(salve, 6, 2),
        BagAction::Move(block, 5, 0),
    ] {
        visit.world.bag_action(to).unwrap();
    }
    visit.audit = visit.world.audit().unwrap();
    let (stone, vest) = (
        named(&visit.view().shop, "砥石").item.observed_id,
        named(&visit.view().shop, "鉄製の胸当て").item.observed_id,
    );
    let mut small_first = visit.clone();
    small_first.trade(Sell(block)).unwrap();
    small_first.trade(Buy(stone)).unwrap();
    // Bought one by one the vest still goes in: what lies in its way moves.
    small_first.trade(Buy(vest)).unwrap();
    let mut other = visit.clone();
    visit.exchange(block, &[stone, vest]).unwrap();
    other.exchange(block, &[vest, stone]).unwrap();
    assert!(visit.world == other.world);
}

/// Only purses and places change, which every record holds.
#[test]
fn an_exchange_is_kept_by_a_save() {
    let content = edited(&MARKET, Kind::Shop, None, [("/money", 10)]);
    let mut visit = Visit::new(&content);
    let armor = named(&visit.view().bag, "鉄製の鱗鎧").item.observed_id;
    let sword = named(&visit.view().shop, "鉄製の剣").item.observed_id;
    visit.exchange(armor, &[sword]).unwrap();
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("journey");
    visit.world.save_with(&path, defs(&content)).unwrap();
    let kept = visit.view();
    visit.world = World::resume_with(&path, defs(&content)).unwrap();
    assert_eq!(visit.view(), kept);
    assert!(kept.bag.iter().any(|r| r.item.observed_id == sword));
    // And back again: the sword brings half of what it counted for.
    let back = visit.terms(sword, &[armor]).unwrap();
    assert_eq!((back.price_money, back.goods_money), (30, 132));
}

/// Whoever keeps the shop looks like it, the same after a save, and only while in view.
#[test]
fn a_shopkeeper_is_known_by_sight() {
    for seed in [7, 11, 42] {
        let visit = Visit::begun(journey(seed, &MARKET));
        let (mut w, id) = (visit.world, visit.keeper);
        let look = |w: &World| {
            w.objects()
                .residents
                .into_iter()
                .find(|r| r.observed_id == id)
                .and_then(|r| r.look)
        };
        let seen = look(&w).unwrap();
        assert_eq!(seen.calling, Some(Calling::Shopkeeper));
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("journey");
        w.save_with(&path, defs(&MARKET)).unwrap();
        let back = World::resume_with(&path, defs(&MARKET)).unwrap();
        assert_eq!(look(&back), Some(seen));
        let keeper = w.individuals.residents()[0];
        w.individuals
            .move_character(keeper, |p, _, _| *p = Pos { x: 512, y: 512 });
        w.refresh_objects();
        assert_eq!(look(&w), None);
    }
}

/// Of a piece that is not identified, only its type and the weight one feels are told.
#[test]
fn trade_tells_nothing_of_what_an_unidentified_piece_is() {
    let told = |content: &Content, wear: u32| {
        let mut visit = Visit::new(content);
        let id = unknown(&visit.view().bag).item.observed_id;
        let piece = visit.target(id);
        visit.world.individuals.wear_item(piece, wear);
        let mut seen = vec![visit.view()];
        let shelf = ids(&visit.view().shop);
        let terms = [&[][..], &shelf[..1], &shelf].map(|goods| visit.terms(id, goods).unwrap());
        visit.trade(Sell(id)).unwrap();
        seen.push(visit.view());
        assert_eq!(visit.trade(Buy(id)), Err(InsufficientMoney));
        for name in ["鉄製の剣", "鉄製の槍"] {
            let id = named(&visit.view().bag, name).item.observed_id;
            visit.trade(Sell(id)).unwrap();
        }
        seen.push(visit.view());
        visit.trade(Buy(id)).unwrap();
        seen.push(visit.view());
        for row in seen
            .iter_mut()
            .flat_map(|v| v.shop.iter_mut().chain(&mut v.bag))
        {
            if !row.item.identified {
                row.item.weight_g = 0;
            }
        }
        assert_eq!(unknown(&seen[0].bag).price_money, Some(15));
        assert_eq!(unknown(&seen[1].shop).price_money, Some(30));
        (seen, terms, unweighed(visit.world.objects()))
    };
    let shipped = told(&MARKET, 0);
    for (material, wear) in [
        ("mithril", 700),
        ("mithril", u32::MAX),
        ("gold", 0),
        ("clay", 300),
        ("iron", 0),
        ("iron", u32::MAX),
    ] {
        assert!(circulating().iter().any(|m| m == material));
        let content = if material == "mithril" {
            MARKET.clone()
        } else {
            cached(&MARKET, material)
        };
        assert!(told(&content, wear) == shipped, "{material} {wear}");
    }
}

#[test]
fn a_broken_piece_counts_as_the_bare_hand_on_both_sides_of_the_counter() {
    let mut visit = Visit::new(&MARKET);
    let sword = named(&visit.view().bag, "鉄製の剣").item.observed_id;
    let target = visit.target(sword);
    visit.world.individuals.wear_item(target, u32::MAX);
    visit.fund(visit.keeper, 500);
    let me = visit.world.control.0;
    let bare = visit.world.individuals.fighter(me).unwrap().bare_hands();
    let shown = |rows: &[TradeRow]| row(rows, |r| r.observed_id == sword).item.gear_stats;
    assert_eq!(shown(&visit.view().bag), Some(bare));
    visit.trade(Sell(sword)).unwrap();
    assert_eq!(shown(&visit.view().shop), Some(bare));
}

/// Two alike would share a row if they were labelled. Sharing one would tell they are alike, and
/// so would an order: of one weight, two of a material read as two of different ones, to the last
/// field.
#[test]
fn unidentified_pieces_never_share_a_row_in_the_shop() {
    let told = |made_of: [&str; 2]| {
        let mut goods = goccha_definitions::to_value(MARKET.departure()).unwrap();
        let goods = goods.as_array_mut().unwrap();
        let at = goods.iter().position(|g| g["gear"]["labelled"] == false);
        let rare = goods.remove(at.unwrap());
        goods.extend(made_of.map(|material| {
            let mut rare = rare.clone();
            rare["gear"]["material"] = json!(material);
            rare
        }));
        let goods = Change::new(Kind::Departure, None, "/goods", goods.clone());
        let mut visit = Visit::new(&MARKET.with(&[goods]).unwrap());
        let unknown = |rows: &[TradeRow]| -> Vec<_> {
            let rows = rows.iter().filter(|r| !r.item.identified);
            rows.map(|r| (r.item.observed_id, r.item.count)).collect()
        };
        let before = (visit.view(), visit.world.objects());
        let rare = unknown(&before.0.bag);
        assert_eq!(rare.len(), 2);
        for &(id, _) in &rare {
            visit.trade(Sell(id)).unwrap();
        }
        let after = (visit.view(), visit.world.objects());
        assert_eq!(unknown(&after.0.shop), rare);
        (before, after)
    };
    let alike = told(["silver", "silver"]);
    for pair in [["silver", "bronze"], ["bronze", "silver"]] {
        assert_eq!(told(pair), alike, "{pair:?}");
    }
}

#[test]
fn an_identified_piece_goes_by_its_material_and_stays_known_through_a_sale_and_a_save() {
    let mut visit = Visit::new(&MARKET);
    let rare = unknown(&visit.view().bag).item.observed_id;
    visit
        .world
        .bag_action(BagAction::IdentifyScroll(rare))
        .unwrap();
    visit.audit = visit.world.audit().unwrap();
    let is = |r: &CarriedItem| r.observed_id == rare;
    let known = row(&visit.view().bag, is).clone();
    assert_eq!(known.price_money, Some(81));
    let knowledge = visit.world.appraisal(rare).unwrap();
    visit.trade(Sell(rare)).unwrap();
    let shelf = row(&visit.view().shop, is).clone();
    assert_eq!(shelf.price_money, Some(162));
    assert_eq!(
        (&shelf.item.name, shelf.item.identified),
        (&known.item.name, true)
    );
    for row in [&known, &shelf] {
        assert_eq!(row.item.material.as_deref(), Some("mithril"));
    }

    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("journey");
    visit.world.save_with(&path, defs(&MARKET)).unwrap();
    visit.world = World::resume_with(&path, defs(&MARKET)).unwrap();
    assert_eq!(row(&visit.view().shop, is), &shelf);
    // Selling the rest makes up the other half.
    for name in ["鉄製の鱗鎧", "鉄製の槍", "鉄製の胸当て", "鉄製の剣"] {
        let id = named(&visit.view().bag, name).item.observed_id;
        visit.trade(Sell(id)).unwrap();
    }
    visit.trade(Buy(rare)).unwrap();
    assert_eq!(visit.world.appraisal(rare).unwrap(), knowledge);
    assert_eq!(row(&visit.view().bag, is).item.name, known.item.name);
}

#[test]
fn each_refusal_names_its_reason_and_changes_nothing() {
    // A shop with nothing to pay with, too.
    let poor = edited(&MARKET, Kind::Shop, None, [("/money", 0)]);
    let mut visit = Visit::new(&poor);
    let salve = named(&visit.view().bag, "薬草軟膏").item.observed_id;
    assert_eq!(visit.purses(), (0, 0));
    assert_eq!(visit.trade(Sell(salve)), Err(ShopCannotPay));
    // No shop is stocked with what none deals in, so only the traveller can have it.
    let mut visit = Visit::new(&worth(&MARKET, "spear", None));
    let spear = named(&visit.view().bag, "鉄製の槍").clone();
    assert_eq!(spear.price_money, None);
    assert_eq!(visit.trade(Sell(spear.item.observed_id)), Err(NotTraded));

    // Handles of the wrong side, of nothing and of no shopkeeper.
    let nothing = ObservedId(u32::MAX.try_into().unwrap());
    let (keeper, sword) = (
        visit.keeper,
        named(&visit.view().bag, "鉄製の剣").item.observed_id,
    );
    let shelf = named(&visit.view().shop, "砥石").item.observed_id;
    for action in [
        Buy(sword),
        Sell(shelf),
        Buy(nothing),
        Sell(nothing),
        Buy(keeper),
    ] {
        assert_eq!(visit.trade(action), Err(Unavailable), "{action:?}");
    }
    let before = visit.world.clone();
    for partner in [sword, shelf, nothing] {
        assert_eq!(visit.world.query_trade(partner), Err(Unavailable));
        assert_eq!(visit.world.trade(partner, Sell(sword)), Err(Unavailable));
    }
    assert!(visit.world == before);

    // Just out of reach, and out of sight.
    let me = visit.world.control.0;
    let at = visit.world.observe().player.position;
    let held = visit.view().shop;
    let step = |visit: &Visit, dx| {
        let mut away = visit.clone();
        let people = &mut away.world.individuals;
        people.move_character(me, |here, _, _| {
            *here = Pos {
                x: at.x + dx,
                y: at.y,
            }
        });
        away.world.refresh_objects();
        away
    };
    let store = visit.world.objects().residents[0].position;
    assert!((store.x - at.x).abs() <= TRADE_REACH && !held.is_empty());
    let mut told = Vec::new();
    for tiles in 1..60 {
        for dx in [-tiles, tiles] {
            let mut away = step(&visit, dx * crate::explore::UNITS_PER_TILE);
            let before = away.world.clone();
            let answer = away.world.trade(keeper, Sell(sword));
            if let Err(why) = answer {
                assert_eq!(away.world.query_trade(keeper), Err(why));
                assert!(away.world == before);
                told.push(why);
            }
        }
    }
    assert!(
        told.contains(&OutOfReach) && told.contains(&Unavailable),
        "{told:?}"
    );

    // The fallen trade no more.
    visit.world.injure(me, 10_000, &mut Vec::new());
    let before = visit.world.clone();
    assert_eq!(visit.world.query_trade(keeper), Err(Fallen));
    assert_eq!(visit.world.trade(keeper, Sell(sword)), Err(Fallen));
    assert!(visit.world == before);
}

/// By the pickup's own rule, and with the money in hand.
#[test]
fn what_the_bag_cannot_take_is_not_sold() {
    let armor = json!({"gear": {
        "item": "scale_armor", "material": "iron", "worn_points": 0, "labelled": true,
    }});
    let stock = Change::new(Kind::Shop, None, "/stock", json!(vec![armor; 8]));
    for (grams, expected) in [(8000, TooHeavy), (100, NoSpace)] {
        let weight = Change::new(Kind::Item, Some("scale_armor"), "/base_weight_grams", grams);
        let content = MARKET.with(&[stock.clone(), weight]);
        let mut visit = Visit::new(&content.unwrap()).dressed();
        let me = visit.world.control.0;
        visit.world.individuals.fund(me, 10_000);
        visit.audit = visit.world.audit().unwrap();
        let refused = (0..9).find_map(|_| {
            let first = visit.view().shop.first()?.item.observed_id;
            visit.trade(Buy(first)).err()
        });
        assert_eq!(refused, Some(expected));
    }
}

/// Goods show only where one can trade, and to one who deals in money.
#[test]
fn stock_is_told_through_the_shop_alone() {
    let visit = Visit::new(&MARKET);
    let stock = |world: &World| -> Vec<_> {
        let (_, all) = world.individuals.projection();
        all.filter_map(|(id, parts)| Some((id, parts.stocked_by?.shop)))
            .collect()
    };
    let shop = visit.shop();
    let (ids, house): (Vec<_>, Vec<_>) = stock(&visit.world)
        .into_iter()
        .partition(|&(_, by)| by == shop);
    assert_eq!((ids.len(), house.len()), (9, 21));
    let ground = visit.world.objects().items;
    let bag = visit.world.objects().bag.items;
    for row in visit.view().shop {
        let id = row.item.observed_id;
        assert!(ground.iter().all(|i| i.observed_id != id));
        assert!(bag.iter().all(|i| i.observed_id != id));
        assert!(visit.world.query(Query::PickUp(id)).is_err());
    }
    for (id, parts) in visit.world.individuals.projection().1 {
        let Some(seen) = parts.sightings else {
            continue;
        };
        let knows = |of: &[(_, _)]| {
            let mut seen = seen.records.values();
            seen.any(|k| of.iter().any(|&(piece, _)| piece == k.target))
        };
        assert_eq!(knows(&ids), id == visit.world.control.0);
        // What the caravan's house has is told to nobody.
        assert!(!knows(&house));
    }
    // At the departure nothing of it has been seen yet.
    let start = journey(7, &MARKET);
    let me = start.control.0;
    start.individuals.read_observer(me, |seen, _| {
        let mut seen = seen.unwrap().records.values();
        let stock = stock(&start);
        assert!(seen.all(|k| stock.iter().all(|&(piece, _)| piece != k.target)));
    });
}

/// Provisional hours: at the store all day but for the walk there and back.
#[test]
#[ignore = "balance: at the store for 98 % of the day or more, with a minute or more for the walk"]
fn the_shipped_shopkeeper_keeps_the_store_nearly_all_day() {
    let times = CONTENT.shopkeeper().schedule;
    let (stay, day) = (times.dwell_seconds.get(), times.day_seconds.get());
    println!("{stay} s of a day of {day} s");
    assert!(stay * 100 >= day * 98 && stay + 60 < day);
    let mut visit = Visit::new(&CONTENT);
    let store = store(&mut visit.world);
    for _ in 0..60 {
        for _ in 0..TICKS_PER_SECOND / 16 {
            visit.world.advance(16 * TICK_MICROS);
        }
        assert_eq!(visit.world.objects().residents[0].position, store);
        visit.view();
    }
}

fn reopen(world: &World, content: &Content, path: &Path) -> World {
    world.save_with(path, defs(content)).unwrap();
    let back = World::resume_with(path, defs(content)).unwrap();
    assert!(same(&back, world), "tick {}", world.tick);
    back
}

/// To every eye and in every row of a record.
fn same(a: &World, b: &World) -> bool {
    let seen = |w: &World| (w.observe(), w.objects(), w.land_since(0), w.clock.clone());
    let rows = |w: &World| w.individuals.save_rows(w.control);
    seen(a) == seen(b) && rows(a) == rows(b)
}

/// The same orders on a game that never stopped and on one saved and opened after each.
#[test]
fn trades_continue_the_same_after_every_save() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("journey");
    let live = Visit::new(&MARKET);
    let mut live = live;
    let mut other = live.clone();
    other.world = reopen(&live.world, &MARKET, &path);
    let bag = live.view().bag;
    let id = |name| named(&bag, name).item.observed_id;
    let shelf = named(&live.view().shop, "砥石").item.observed_id;
    let (rare, vest) = (unknown(&bag).item.observed_id, id("鉄製の胸当て"));
    let orders = [
        Buy(shelf),
        Sell(rare),
        Sell(id("鉄製の鱗鎧")),
        Sell(vest),
        Buy(rare),
        Sell(id("薬草軟膏")),
        Buy(shelf),
        Buy(vest),
        Buy(vest),
    ];
    let mut accepted = 0;
    for order in orders {
        let answer = live.trade(order);
        assert_eq!(other.trade(order), answer);
        accepted += u32::from(answer.is_ok());
        for _ in 0..3 {
            let events = live.world.advance(TICK_MICROS);
            assert_eq!(other.world.advance(TICK_MICROS), events);
        }
        assert_eq!(live.view(), other.view());
        assert_eq!(live.world.observe(), other.world.observe());
        assert_eq!(live.world.objects(), other.world.objects());
        other.world = reopen(&other.world, &MARKET, &path);
        assert!(same(&other.world, &live.world));
        for visit in [&mut live, &mut other] {
            visit.audit = visit.world.audit().unwrap();
        }
    }
    assert_eq!(accepted, 7);
}

/// Fallen beside the counter: what was bought lies in the sack with the rest of the bag, what was
/// sold stays on the shelf, the purse stays with the traveller but for what the rescue costs, and all
/// of it goes on from a record.
#[test]
fn goods_of_a_trade_go_into_the_sack_of_a_fall_and_back_through_a_save() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("journey");
    let mut visit = Visit::new(&MARKET);
    visit.earn(100);
    let view = visit.view();
    let sold = named(&view.bag, "鉄製の胸当て").item.observed_id;
    let bought = named(&view.shop, "鉄製の剣").item.observed_id;
    visit.trade(Sell(sold)).unwrap();
    visit.trade(Buy(bought)).unwrap();
    visit.world = reopen(&visit.world, &MARKET, &path);
    let (mut purses, bag) = (visit.purses(), ids(&visit.view().bag));
    assert!(bag.contains(&bought) && !bag.contains(&sold));

    let me = visit.world.control.0;
    visit.world.injure(me, u32::MAX, &mut Vec::new());
    let told = visit.world.rescue(&MARKET).unwrap();
    assert!(told.left.contains(&bought) && !told.left.contains(&sold));
    assert_eq!(told.paid_money, 3);
    purses.0 -= told.paid_money;
    visit.world = reopen(&visit.world, &MARKET, &path);
    // The hours asleep passed unaudited.
    visit.audit = visit.world.audit().unwrap();
    let sack = visit.world.objects().sacks[0].clone();
    for _ in 0..60 * TICKS_PER_SECOND {
        if visit.world.query_loot(sack.observed_id).is_ok() {
            break;
        }
        visit.world.apply(Command::MoveTo(sack.position)).unwrap();
        visit.world.advance(TICK_MICROS);
        visit.audit.check(&visit.world).unwrap();
    }
    visit.world.apply(Command::Stop).unwrap();
    visit
        .world
        .loot_action(sack.observed_id, LootAction::TakeAll)
        .unwrap();
    assert!(visit.world.objects().sacks.is_empty());
    visit.world = reopen(&visit.world, &MARKET, &path);
    visit.audit.check(&visit.world).unwrap();

    // The same shopkeeper still has the one and takes the other back.
    visit.keeper = to_the_store(&mut visit.world, &mut visit.audit);
    let view = visit.view();
    let (mut now, mut then) = (ids(&view.bag), bag);
    now.sort();
    then.sort();
    assert_eq!((visit.purses(), now), (purses, then));
    assert!(ids(&view.shop).contains(&sold));
    visit.trade(Sell(bought)).unwrap();
    visit.trade(Buy(sold)).unwrap();
}

#[test]
fn a_record_under_other_prices_is_refused_and_kept() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("journey");
    let mut visit = Visit::new(&MARKET);
    let rare = unknown(&visit.view().bag).item.observed_id;
    visit.trade(Sell(rare)).unwrap();
    visit.world.save_with(&path, defs(&MARKET)).unwrap();
    let bytes = std::fs::read(&path).unwrap();
    for (field, value) in [
        ("/shop_pays_permille", 499),
        ("/unidentified_permille", 499),
        ("/worn_out_permille", 501),
        ("/items/0/worth_money", 61),
        ("/tiers/0/scarcity_permille", 2),
    ] {
        let other = edited(&MARKET, Kind::Prices, None, [(field, value)]);
        let read = World::resume_with(&path, defs(&other)).err();
        assert!(matches!(read, Some(SaveError::IncompatibleDefinitions)));
        // Neither this game under those prices nor one of theirs goes over it.
        let fresh = journey(7, &other);
        for world in [&visit.world, &fresh] {
            let wrote = world.save_with(&path, defs(&other)).err();
            assert!(matches!(wrote, Some(SaveError::IncompatibleDefinitions)));
        }
        // Nor can this game be written anywhere as if it had them.
        let elsewhere = dir.path().join("elsewhere");
        let wrote = visit.world.save_with(&elsewhere, defs(&other)).err();
        assert!(matches!(wrote, Some(SaveError::LiveDefinitions)));
        assert!(!elsewhere.exists());
        assert_eq!(std::fs::read(&path).unwrap(), bytes);
    }
    // What a shop opens with is history once it has opened.
    let other = edited(&MARKET, Kind::Shop, None, [("/money", 9)]);
    let back = World::resume_with(&path, defs(&other)).unwrap();
    assert!(same(&back, &visit.world));
}

#[test]
fn no_purse_and_an_empty_one_are_told_apart() {
    let region = RegionInput::from_seed(7, SurfaceTuning::for_radius(64));
    let plain = World::prepared(7, &region, &MARKET, APPRAISAL).unwrap();
    assert_eq!(
        (plain.money(), journey(7, &MARKET).money()),
        (None, Some(0))
    );
    let dir = tempfile::tempdir().unwrap();
    let back = |world: &World, name: &str| reopen(world, &MARKET, &dir.path().join(name)).money();
    assert_eq!(back(&plain, "plain"), None);
    assert_eq!(back(&journey(7, &MARKET), "journey"), Some(0));
}
