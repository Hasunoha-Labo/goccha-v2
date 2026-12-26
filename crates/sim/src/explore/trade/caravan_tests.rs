//! The visits of the caravan: when it comes, what it takes and leaves against a second reckoning
//! of the same rules, that waiting never pays, and that a save makes no difference.
use super::*;
use crate::explore::ecs::audit::{Flaw, Spoil};
use crate::explore::identity::PersistentId;
use crate::explore::spatial::Plane;
use crate::explore::time::{TICKS_PER_GAME_MINUTE as MINUTE, TICKS_PER_HOUR as HOUR};
use crate::explore::{EntityKind, MAX_TICKS_PER_ADVANCE, dungeon::mix};
use goccha_definitions::{Value, departure::Good};
use std::{cmp::Reverse, collections::BTreeMap};

fn tuned<V: Into<Value>, const N: usize>(content: &Content, fields: [(&str, V); N]) -> Content {
    edited(content, Kind::Caravan, None, fields)
}

/// It comes at six and at seven and takes what has been there for a minute, six seconds of play.
static BRISK: LazyLock<Content> = LazyLock::new(|| {
    let hours = ("/visit_hours", json!([6, 7]));
    tuned(&MARKET, [hours, ("/least_stay_minutes", json!(1))])
});

/// The tick of the first visit of a journey that began so many minutes before six.
fn six(before: u64) -> u64 {
    before * MINUTE
}

/// At the counter, on a journey that began so many minutes before six.
fn before_six(content: &Content, minutes: u8) -> Visit {
    let world = journey(7, content).opening_at(5, 60 - minutes);
    let visit = Visit::begun(world);
    assert!(visit.world.tick + MINUTE < six(minutes.into()));
    visit
}

impl Visit {
    fn until(&mut self, tick: u64) {
        while self.world.tick < tick {
            self.world.advance(TICK_MICROS);
            self.audit.check(&self.world).unwrap();
        }
        assert_eq!(self.world.tick, tick);
    }

    /// Hours on end, checked where they end.
    fn wait(&mut self, tick: u64) {
        let held = |visit: &Self| (books(&visit.world), visit.world.objects().bag);
        let before = held(self);
        while self.world.tick < tick {
            let ticks = (tick - self.world.tick).min(MAX_TICKS_PER_ADVANCE);
            self.world.advance(ticks * TICK_MICROS);
            assert!(!self.world.fallen());
        }
        assert_eq!(self.world.tick, tick);
        assert_eq!(held(self), before);
        self.audit = self.world.audit().unwrap();
    }

    fn sell(&mut self, name: &str) -> ObservedId {
        let id = named(&self.view().bag, name).item.observed_id;
        self.trade(Sell(id)).unwrap();
        id
    }

    fn buy(&mut self, name: &str) -> ObservedId {
        let id = named(&self.view().shop, name).item.observed_id;
        self.trade(Buy(id)).unwrap();
        id
    }

    fn sell_unknown(&mut self) -> ObservedId {
        let id = unknown(&self.view().bag).item.observed_id;
        self.trade(Sell(id)).unwrap();
        id
    }

    /// There at once: how the traveller comes there is no matter of these tests.
    fn put(&mut self, at: Pos) {
        let me = self.world.control.0;
        let stay = |_, _: &mut _| ();
        self.world
            .individuals
            .change_plane(me, Plane::default(), at, stay);
        self.world.refresh_objects();
        self.until(self.world.tick + 1);
        assert_eq!(self.world.observe().player.position, at);
    }

    fn shown(&self, id: ObservedId) -> bool {
        ids(&self.view().shop).contains(&id)
    }

    fn count(&self, name: &str) -> usize {
        let shop = self.view().shop;
        shop.iter().filter(|r| r.item.name == name).count()
    }
}

/// All that a visit changes: with whom each piece of the two is and since when, and their money.
#[derive(Clone, Debug, PartialEq, Eq)]
struct Books {
    shop: PersistentId,
    house: PersistentId,
    pieces: BTreeMap<PersistentId, (PersistentId, u64)>,
    money: BTreeMap<PersistentId, u64>,
}

fn books(world: &World) -> Books {
    let (mut pieces, mut money) = (BTreeMap::new(), BTreeMap::new());
    let (mut shops, mut houses) = (Vec::new(), Vec::new());
    for (id, parts) in world.individuals.projection().1 {
        if let Some(by) = parts.stocked_by {
            pieces.insert(id, (by.shop, by.since));
        }
        if parts.shop.is_some() {
            shops.push(id);
        }
        if parts.trading_house.is_some() {
            houses.push(id);
        }
        if let Some(purse) = parts.purse.filter(|_| id != world.control.0) {
            money.insert(id, purse.0);
        }
    }
    let ([shop], [house]) = (&shops[..], &houses[..]) else {
        panic!("{shops:?} {houses:?}");
    };
    Books {
        shop: *shop,
        house: *house,
        pieces,
        money,
    }
}

impl Books {
    fn with(&self, keeper: PersistentId) -> Vec<PersistentId> {
        let own = self.pieces.iter().filter(|(_, by)| by.0 == keeper);
        own.map(|(&id, _)| id).collect()
    }

    fn give(&mut self, id: PersistentId, (from, to): (PersistentId, PersistentId), price: u64) {
        *self.money.get_mut(&from).unwrap() += price;
        *self.money.get_mut(&to).unwrap() -= price;
        assert_eq!(self.pieces.get(&id).unwrap().0, from);
    }
}

/// What a visit at `tick` has to come to, reckoned one piece at a time and from the definitions,
/// not from what the world made of them.
fn foretold(world: &World, content: &Content, tick: u64) -> Books {
    let (rules, prices) = (content.caravan(), Prices::new(content));
    let people = &world.individuals;
    let known = |id| {
        let item = people.item(id).unwrap();
        people.recognizes(world.control.0, id, &item)
    };
    let like = |id| {
        let item = people.item(id).unwrap();
        let made_of = item.source().map(|gear| gear.material.clone());
        known(id).then(|| (item.appearance().to_owned(), made_of))
    };
    let ask = |id| prices.ask(&people.item(id).unwrap(), known(id)).unwrap();
    let opened_with = |kind: &(String, Option<String>)| {
        let count = |good: &Good| match good {
            Good::Gear(g) => {
                let own = (g.item.to_string(), Some(g.material.to_string()));
                usize::from(own == *kind)
            }
            Good::Supply(s) if (s.item.to_string(), None) == *kind => s.count.get() as usize,
            Good::Supply(_) => 0,
        };
        content.shop().stock.iter().map(count).sum::<usize>()
    };
    let mut books = books(world);
    let (shop, house) = (books.shop, books.house);
    let stay = u64::from(rules.least_stay_minutes.get()) * MINUTE;

    // The shop keeps a piece if fewer like it than it opened with were there before.
    let shelf = books.with(shop);
    let came = |id: PersistentId| (books.pieces[&id].1, id);
    let beyond = |id: &PersistentId| match like(*id) {
        None => true,
        Some(kind) => {
            let same = shelf.iter().filter(|&&other| like(other) == like(*id));
            same.filter(|&&other| came(other) < came(*id)).count() >= opened_with(&kind)
        }
    };
    let mut going: Vec<_> = shelf.iter().copied().filter(beyond).collect();
    going.retain(|&id| tick >= came(id).0 + stay);
    let mut order: BTreeMap<_, _> = going.iter().map(|&id| (id, came(id))).collect();
    let mut left = books.money[&house].min(rules.visit_money.get().into());
    let price = |id| ask(id) * u64::from(rules.pays_permille.get()) / 1000;
    while let Some((&id, _)) = order
        .iter()
        .filter(|&(&id, _)| price(id) <= left)
        .max_by_key(|&(&id, &came)| (ask(id), Reverse(came)))
    {
        left -= price(id);
        books.give(id, (shop, house), price(id));
        books.pieces.insert(id, (house, tick));
        order.remove(&id);
    }

    let price = |id| ask(id) * u64::from(rules.asks_permille.get()) / 1000;
    let short = |books: &Books, id| {
        let Some(kind @ (_, None)) = like(id) else {
            return false;
        };
        let there = books.with(shop).into_iter();
        there.filter(|&other| like(other) == like(id)).count() < opened_with(&kind)
    };
    while let Some(id) = books
        .with(house)
        .into_iter()
        .filter(|&id| short(&books, id) && price(id) <= books.money[&shop])
        .min_by_key(|&id| (ask(id), like(id), id))
    {
        books.give(id, (house, shop), price(id));
        books.pieces.insert(id, (shop, tick));
    }
    books
}

/// The next tick is the tick of a visit, and it comes to what it has to.
fn receive(visit: &mut Visit, content: &Content) -> (Books, Books) {
    let before = books(&visit.world);
    let expected = foretold(&visit.world, content, visit.world.tick + 1);
    visit.until(visit.world.tick + 1);
    let after = books(&visit.world);
    assert_eq!(after, expected);
    (before, after)
}

/// The day is the world's: the ticks of a visit follow from the time the journey began at.
#[test]
fn it_comes_on_the_first_tick_of_its_hours() {
    let mut bought = Visit::new(&MARKET);
    bought.earn(100);
    bought.buy("薬草軟膏");
    let whole = |world: &World| {
        let now = books(world);
        now.with(now.shop).len() == 9
    };
    assert!(!whole(&bought.world));
    for (begins, hours) in [
        (0, [6, 18]),
        (8 * 60, [6, 18]),
        (5 * 60 + 59, [6, 18]),
        (6 * 60, [6, 18]),
        (8 * 60, [0, 23]),
    ] {
        let content = match hours {
            [6, 18] => None,
            _ => Some(tuned(&MARKET, [("/visit_hours", json!(hours))])),
        };
        let mut world = content.map_or(bought.world.clone(), |content| {
            let mut other = Visit::new(&content);
            other.earn(100);
            other.buy("薬草軟膏");
            other.world
        });
        world.start_minute = begins;
        let begins = begins as u64;
        let mut came = Vec::new();
        // Over the first day and a night, on both sides of every hour and once between.
        for hour in 1..=36 {
            let Some(at) = (hour * HOUR)
                .checked_sub(begins * MINUTE)
                .filter(|&t| t > 0)
            else {
                continue;
            };
            let mut world = world.clone();
            world.tick = at - 1;
            world.advance(TICK_MICROS);
            assert_eq!(world.tick, at);
            assert_eq!(world.calendar().minute, 0);
            if whole(&world) {
                came.push(hour % 24);
            }
            for quiet in [at + 1, at + MINUTE, at + HOUR / 2] {
                let mut world = world.clone();
                let before = books(&world);
                world.tick = quiet - 1;
                world.advance(TICK_MICROS);
                assert_eq!(books(&world), before, "{quiet}");
            }
        }
        let expected = (1..=36).filter(|hour| hour * 60 > begins && hours.contains(&(hour % 24)));
        assert_eq!(came, expected.map(|hour| hour % 24).collect::<Vec<_>>());
    }
}

/// The caravan delivers to the shop itself (#124), whether a living keeper is on duty, the
/// keeper has fallen or nobody holds the duty at all.
#[test]
fn it_delivers_to_the_shop_even_without_a_living_keeper() {
    let mut visit = Visit::new(&MARKET);
    visit.earn(100);
    visit.buy("薬草軟膏");
    let keeper = visit.world.individuals.residents()[0];
    let mut results = Vec::new();
    for state in ["alive", "fallen", "vacant"] {
        let mut world = visit.world.clone();
        match state {
            "alive" => {}
            "fallen" => {
                world.injure(keeper, u32::MAX, &mut Vec::new());
            }
            "vacant" => {
                world.individuals.relieve_shop(keeper);
                world.refresh_objects();
            }
            _ => unreachable!(),
        }
        let mut audit = world.audit().unwrap();
        let before = books(&world);
        for hour in 1..=24 {
            world.tick = hour * HOUR - 1;
            let expected =
                (hour == 6 || hour == 18).then(|| foretold(&world, &MARKET, hour * HOUR));
            world.advance(TICK_MICROS);
            audit.check_later(&world).unwrap();
            if let Some(expected) = expected {
                assert_eq!(books(&world), expected, "{state} hour {hour}");
            }
        }
        let after = books(&world);
        assert_ne!(after, before, "{state}");
        results.push(after);
    }
    assert_eq!(results[1], results[0]);
    assert_eq!(results[2], results[0]);
}

/// No visit while the game is paused, for no tick passes. What was there then goes on the first
/// tick after.
#[test]
fn a_paused_game_is_not_visited() {
    let mut visit = before_six(&BRISK, 5);
    let rare = visit.sell_unknown();
    visit.until(six(5) - 1);
    visit.world.apply(Command::SetPaused(true)).unwrap();
    let before = books(&visit.world);
    visit.world.advance(60_000_000);
    assert_eq!(books(&visit.world), before);
    visit.world.apply(Command::SetPaused(false)).unwrap();
    assert!(visit.shown(rare));
    receive(&mut visit, &BRISK);
    assert!(!visit.shown(rare));
}

/// One tick short of the time a piece stays for certain it is there for another round.
#[test]
fn a_piece_stays_for_its_time_and_goes_with_the_next_visit() {
    for (since, goes) in [
        (six(5) - MINUTE - 1, true),
        (six(5) - MINUTE, true),
        (six(5) - MINUTE + 1, false),
        (six(5) - 1, false),
    ] {
        let mut visit = before_six(&BRISK, 5);
        visit.until(since);
        let armor = visit.sell("鉄製の鱗鎧");
        visit.until(six(5) - 1);
        receive(&mut visit, &BRISK);
        assert_eq!(visit.shown(armor), !goes, "{since}");
        if !goes {
            visit.wait(six(5) + HOUR - 1);
            receive(&mut visit, &BRISK);
            assert!(!visit.shown(armor));
        }
    }
}

/// The shop keeps what it opened with and sells the rest, and is brought supplies and no gear.
#[test]
fn the_shop_is_brought_back_to_what_it_opened_with() {
    // Few things of the traveller's own, so that all that is bought fits.
    let gear = |item, material, labelled| {
        json!({"gear": {
            "item": item, "material": material, "worn_points": 0, "labelled": labelled,
        }})
    };
    let goods = json!([
        gear("sword", "iron", true),
        gear("spear", "iron", true),
        gear("sword", "mithril", false),
    ]);
    let content = edited(&BRISK, Kind::Departure, None, [("/goods", goods)]);
    let mut visit = before_six(&content, 5);
    visit.earn(300);
    let own = visit.buy("鉄製の剣");
    let vest = visit.buy("鉄製の胸当て");
    for _ in 0..3 {
        visit.buy("薬草軟膏");
    }
    visit.buy("鑑定の巻物");
    // One sword too many, two pieces it never had and its own sword, which came back.
    visit.trade(Sell(own)).unwrap();
    let (spear, rare) = (visit.sell("鉄製の槍"), visit.sell_unknown());
    visit.until(visit.world.tick + 1);
    let sword = visit.sell("鉄製の剣");
    visit.until(six(5) - 1);
    let (before, after) = receive(&mut visit, &content);
    for (piece, there) in [
        (own, true),
        (spear, false),
        (rare, false),
        (sword, false),
        (vest, false),
    ] {
        assert_eq!(visit.shown(piece), there);
    }
    let supplies = ["薬草軟膏", "砥石", "鑑定の巻物", "鉄製の胸当て"];
    assert_eq!(supplies.map(|name| visit.count(name)), [3, 2, 2, 0]);
    // 60 % of 92, 60 and 30, for half of three times 12 and of 41.
    let gain = 55 + 36 + 18 - (3 * 6 + 20);
    let (shop, house) = (before.shop, before.house);
    assert_eq!(after.money[&shop], before.money[&shop] + gain);
    assert_eq!(after.money[&house], before.money[&house] - gain);
    // Nothing to do is nothing done, and its own sword stays for good.
    visit.wait(six(5) + HOUR - 1);
    let (before, after) = receive(&mut visit, &content);
    assert_eq!(before, after);
    assert!(visit.shown(own));
}

/// Neither more than one visit pays, nor more than the house has: the dearest go first, and one
/// that is too dear leaves its place to a cheaper one.
#[test]
fn it_takes_the_dearest_that_its_money_covers() {
    let names = ["鉄製の鱗鎧", "鉄製の槍", "鉄製の胸当て", "鉄製の剣"];
    // Of what the shop asks, 132, 92, 66 and 60, the caravan pays 79, 55, 39 and 36.
    for (money, gone) in [
        (35u32, [false; 4]),
        (36, [false, false, false, true]),
        (78, [false, true, false, false]),
        (91, [true, false, false, false]),
        (115, [true, false, false, true]),
        (209, [true; 4]),
    ] {
        let visits = tuned(&BRISK, [("/visit_money", money)]);
        let house = edited(&BRISK, Kind::TradingHouse, None, [("/money", money)]);
        for content in [visits, house] {
            let bare = edited(&content, Kind::Shop, None, [("/stock", json!([]))]);
            let mut visit = before_six(&bare, 5);
            let sold = names.map(|name| visit.sell(name));
            visit.until(six(5) - 1);
            let (before, after) = receive(&mut visit, &bare);
            assert_eq!(sold.map(|id| !visit.shown(id)), gone, "{money}");
            let paid = after.money[&before.shop] - before.money[&before.shop];
            assert!(paid <= money.into());
        }
    }
}

/// Supplies are bought, not given, and there are only so many of them.
#[test]
fn supplies_come_for_money_while_there_are_any() {
    let few = json!([{"item": "salve", "count": 1}, {"item": "whetstone", "count": 6}]);
    let few = edited(&BRISK, Kind::TradingHouse, None, [("/supplies", few)]);
    // Of 12 and 16 the shop pays half: three salves for 18, and a whetstone for 8.
    for (content, money, left, counts) in [
        (&*BRISK, 5, 5, [0, 0]),
        (&BRISK, 17, 5, [2, 0]),
        (&BRISK, 25, 7, [3, 0]),
        (&BRISK, 26, 0, [3, 1]),
        (&BRISK, 99, 65, [3, 2]),
        (&few, 99, 77, [1, 2]),
    ] {
        let mut visit = before_six(content, 5);
        visit.earn(300);
        for name in ["薬草軟膏", "薬草軟膏", "薬草軟膏", "砥石", "砥石"] {
            visit.buy(name);
        }
        visit.fund(visit.keeper, money);
        visit.until(six(5) - 1);
        receive(&mut visit, content);
        assert_eq!(visit.view().shop_money, left);
        assert_eq!(["薬草軟膏", "砥石"].map(|name| visit.count(name)), counts);
    }
}

/// A choice of the traveller that is gone is not to be had, and what the shop could pay is asked
/// anew.
#[test]
fn an_exchange_for_what_was_taken_meanwhile_changes_nothing() {
    let mut visit = before_six(&BRISK, 5);
    let (rare, spear) = (visit.sell_unknown(), visit.sell("鉄製の槍"));
    let armor = named(&visit.view().bag, "鉄製の鱗鎧").item.observed_id;
    visit.fund(visit.keeper, 0);
    assert_eq!(visit.terms(armor, &[]).unwrap().refusal, Some(GoodsNeeded));
    assert_eq!(visit.terms(armor, &[spear]).unwrap().goods_money, 92);
    visit.until(six(5) - 1);
    receive(&mut visit, &BRISK);
    assert_eq!(visit.exchange(armor, &[spear]), Err(Unavailable));
    assert_eq!(visit.trade(Buy(rare)), Err(Unavailable));
    // With 55 and 18 from the caravan it can pay the 66 itself.
    assert_eq!(visit.view().shop_money, 73);
    visit.exchange(armor, &[]).unwrap();
}

/// What is hidden of a piece shows neither in what goes nor in what is paid.
#[test]
fn a_visit_tells_nothing_of_what_an_unidentified_piece_is() {
    // The shop had a steel sword of its own and sold it, so that one of steel would stay in its
    // place if the shop could tell.
    let own = json!({"gear": {
        "item": "sword", "material": "steel", "worn_points": 0, "labelled": true,
    }});
    let mut stock = goccha_definitions::to_value(&MARKET.shop().stock).unwrap();
    stock.as_array_mut().unwrap().push(own);
    let content = BRISK.with(&[
        Change::new(Kind::Shop, None, "/stock", stock),
        // Enough for the armor and either sword, not for all three.
        Change::new(Kind::Caravan, None, "/visit_money", 100),
    ]);
    let content = content.unwrap();
    let told = |material: &str, wear: u32, stays: bool| {
        let content = cached(&content, material);
        let mut visit = before_six(&content, 5);
        let rare = unknown(&visit.view().bag).item.observed_id;
        let piece = visit.target(rare);
        visit.world.individuals.wear_item(piece, wear);
        visit.earn(90);
        // Its weight makes room for the other.
        visit.sell("鉄製の槍");
        visit.buy("鋼製の剣");
        let mut seen = vec![(visit.view(), visit.world.objects())];
        if stays {
            visit.until(six(5) - MINUTE + 1);
        }
        let rare = visit.sell_unknown();
        visit.sell("鉄製の鱗鎧");
        visit.sell("鉄製の剣");
        let mut kept = Vec::new();
        // What came too late for the first visit goes with the second.
        let visits = if stays { 2 } else { 1 };
        for at in (0..visits).map(|n| six(5) + n * HOUR) {
            visit.wait(at - 1);
            receive(&mut visit, &content);
            seen.push((visit.view(), visit.world.objects()));
            kept.push((books(&visit.world), visit.shown(rare)));
        }
        (seen, kept)
    };
    for stays in [false, true] {
        let shipped = told("silver", 0, stays);
        assert_eq!(shipped.1[0].1, stays);
        assert!(!shipped.1.last().unwrap().1);
        // Of one weight, to the last thing shown.
        assert!(told("bronze", 0, stays) == shipped);
        // The very same but for its wear.
        for wear in [1, 1200, u32::MAX] {
            assert!(told("silver", wear, stays) == shipped, "{wear}");
        }
        // Of another, one the shop has itself and one no shop deals in, in all but the weight.
        let weightless = |(seen, kept): (Vec<(TradeView, _)>, _)| {
            let level = |(mut view, objects): (TradeView, _)| {
                let rows = view.shop.iter_mut().chain(&mut view.bag);
                let unknown = rows.filter(|row| !row.item.identified);
                unknown.for_each(|row| row.item.weight_g = 0);
                (view, unweighed(objects))
            };
            (seen.into_iter().map(level).collect::<Vec<_>>(), kept)
        };
        let shipped = weightless(shipped);
        for (material, wear) in [("steel", 0), ("clay", 500), ("gold", 0), ("iron", u32::MAX)] {
            let other = weightless(told(material, wear, stays));
            assert!(other == shipped, "{material} {wear}");
        }
    }
}

/// Everything the traveller could make of what they have: their money, their pieces at what a
/// shop with money enough gives for them once mended for nothing, and what a piece nobody has read
/// may be worth beyond what the shop asks for it. The better of what shows and what is true, so
/// that neither reading it nor mending it counts as a gain.
fn fortune(world: &World, prices: &Prices) -> u64 {
    let (people, me) = (&world.individuals, world.control.0);
    let mut sum = world.money().unwrap();
    for (id, parts) in people.projection().1 {
        let Some(item) = parts.item else { continue };
        let known = people.recognizes(me, id, &item);
        let mut whole = item.clone();
        whole.mend(u32::MAX);
        let worth = prices.pay(&whole, true).max(prices.pay(&item, known));
        let worth = worth.unwrap_or(0);
        if parts.carried_by.is_some_and(|by| by.0 == me) {
            sum += worth;
        } else if !known && parts.stocked_by.is_some() {
            sum += worth.saturating_sub(prices.ask(&item, false).unwrap());
        }
    }
    sum
}

/// Neither waiting for the caravan nor any trade around it earns anything, and every visit comes
/// to what the second reckoning gives.
#[test]
fn no_run_of_trades_and_visits_earns_anything() {
    let gear = |item, material, worn, labelled| {
        json!({"gear": {
            "item": item, "material": material, "worn_points": worn, "labelled": labelled,
        }})
    };
    let goods = json!([
        gear("sword", "mithril", 37, false),
        gear("sword", "gold", 0, false),
        gear("sword", "clay", 5, false),
        gear("sword", "iron", 12, false),
        gear("vest", "mithril", 0, false),
        gear("sword", "iron", 35, true),
        {"supply": {"item": "scroll_identify", "count": 3}},
        {"supply": {"item": "salve", "count": 2}},
    ]);
    let base = edited(&BRISK, Kind::Departure, None, [("/goods", goods)]);
    let mut done = [0; 5];
    let mut taken = 0;
    for (seed, visit_money, house_money) in [(1, 4999, 99_999), (2, 60, 99_999), (3, 4999, 90)] {
        let content = tuned(&base, [("/visit_money", visit_money)]);
        let house = [("/money", house_money)];
        let content = edited(&content, Kind::TradingHouse, None, house);
        let prices = Prices::new(&content);
        let mut visit = before_six(&content, 5);
        visit.earn(400);
        let mut most = fortune(&visit.world, &prices);
        let mut draw = seed;
        let mut below = |n: usize| {
            draw = mix(draw);
            (draw % n.max(1) as u64) as usize
        };
        for _ in 0..400 {
            let TradeView { shop, bag, .. } = visit.view();
            let (shelf, mine) = (ids(&shop), ids(&bag));
            let what = below(5);
            let went = match what {
                0 => mine
                    .get(below(mine.len()))
                    .is_some_and(|&id| visit.trade(Sell(id)).is_ok()),
                1 => shelf
                    .get(below(shelf.len()))
                    .is_some_and(|&id| visit.trade(Buy(id)).is_ok()),
                2 => mine.get(below(mine.len())).is_some_and(|&id| {
                    let goods: Vec<_> = shelf.into_iter().filter(|_| below(4) == 0).collect();
                    visit.exchange(id, &goods).is_ok()
                }),
                3 => {
                    let unread = bag.iter().find(|r| !r.item.identified);
                    let read = unread.is_some_and(|r| {
                        let scroll = BagAction::IdentifyScroll(r.item.observed_id);
                        below(4) == 0 && visit.world.bag_action(scroll).is_ok()
                    });
                    // The scroll is used up.
                    visit.audit = visit.world.audit().unwrap();
                    read
                }
                _ => {
                    // Not ticks of the world's own, which would be an hour apart.
                    visit.world.tick += below(2 * MINUTE as usize) as u64;
                    visit.audit = visit.world.audit().unwrap();
                    let now = visit.world.tick;
                    let before = books(&visit.world);
                    let expected = foretold(&visit.world, &content, now);
                    let me = visit.world.control.0;
                    visit.world.individuals.receive_caravan(me, 6, now);
                    visit.world.refresh_objects();
                    visit.audit.check(&visit.world).unwrap();
                    let after = books(&visit.world);
                    assert_eq!(after, expected);
                    let gone = before.with(before.shop);
                    let gone = gone.iter().filter(|id| after.pieces[id].0 == after.house);
                    taken += gone.count();
                    before != after
                }
            };
            done[what] += usize::from(went);
            let now = fortune(&visit.world, &prices);
            assert!(now <= most, "{what} made {most} into {now}");
            most = now;
        }
    }
    assert!(
        done.iter().all(|&n| n >= 5) && taken >= 20,
        "{done:?} {taken}"
    );
}

/// Where the traveller is while the caravan comes.
#[derive(Clone, Copy, Debug)]
enum Stands {
    AtTheCounter,
    InSightOfIt,
    FarOff,
    Underground,
}

impl Visit {
    fn go(&mut self, to: Stands) {
        let entrance = |world: &World| {
            let start = world.area.start();
            let places = world.area.places().iter();
            let gates = places.filter(|p| p.kind == EntityKind::DungeonEntrance);
            let near = gates.min_by_key(|p| p.position.cell().distance_squared(start));
            near.unwrap().position
        };
        let refusal = |visit: &Self| visit.world.query_trade(visit.keeper).err();
        match to {
            Stands::AtTheCounter => {}
            Stands::InSightOfIt => {
                let store = store(&mut self.world).cell();
                let near = |x, y| Cell::new(store.x + x, store.y + y);
                let ring = [(0, 4), (4, 0), (0, -4), (-4, 0)].map(|(x, y)| near(x, y));
                let free = ring
                    .into_iter()
                    .find(|&cell| self.world.area.walkable(cell));
                self.put(free.unwrap().center());
                assert_eq!(refusal(self), Some(OutOfReach));
            }
            Stands::FarOff | Stands::Underground => {
                let gate = entrance(&self.world);
                self.put(gate);
                if matches!(to, Stands::Underground) {
                    self.world.apply(Command::UseStairs).unwrap();
                    self.audit.check(&self.world).unwrap();
                }
                assert!(refusal(self).is_some());
            }
        }
    }

    fn return_from(&mut self, from: Stands) {
        if matches!(from, Stands::Underground) {
            self.world.apply(Command::UseStairs).unwrap();
        }
        let store = store(&mut self.world);
        self.put(store);
        self.meet_again();
    }
}

/// Around both visits, saved and opened again at every tick: before, on the very one, after. The
/// journey goes on as the one that never stopped, in what is seen, in every row and in every byte.
#[test]
fn a_save_at_any_tick_around_a_visit_makes_no_difference() {
    let dir = tempfile::tempdir().unwrap();
    let path = |name: &str| dir.path().join(name);
    std::thread::scope(|scope| {
        for stands in [
            Stands::AtTheCounter,
            Stands::InSightOfIt,
            Stands::FarOff,
            Stands::Underground,
        ] {
            let own = path(&format!("{stands:?}"));
            scope.spawn(move || {
                // Too little for all that is sold, so that some of it goes with the second visit.
                let content = tuned(&BRISK, [("/visit_money", 90)]);
                let content = peaceful(&content);
                let mut live = before_six(&content, 5);
                live.earn(100);
                live.buy("薬草軟膏");
                live.sell_unknown();
                live.sell("鉄製の鱗鎧");
                live.sell("鉄製の槍");
                live.go(stands);
                let mut other = live.clone();
                let mut visited = Vec::new();
                for at in [six(5), six(5) + HOUR] {
                    live.wait(at - 3);
                    other.wait(at - 3);
                    for _ in 0..5 {
                        if live.world.tick + 1 == at {
                            let (before, after) = receive(&mut live, &content);
                            visited.push(before != after);
                        } else {
                            live.until(live.world.tick + 1);
                        }
                        other.until(other.world.tick + 1);
                        assert!(same(&live.world, &other.world), "{stands:?}");
                        other.world = reopen(&other.world, &content, &own);
                        let bytes = std::fs::read(&own).unwrap();
                        live.world.save_with(&own, defs(&content)).unwrap();
                        assert!(std::fs::read(&own).unwrap() == bytes, "{stands:?}");
                    }
                }
                assert_eq!(visited, [true, true]);
                live.return_from(stands);
                other.return_from(stands);
                assert!(same(&live.world, &other.world), "{stands:?}");
                assert_eq!(live.view(), other.view());
                assert_eq!(live.count("薬草軟膏"), 3);
            });
        }
    });
}

/// With nobody who sees further than a step or strikes hard, for a traveller who only waits.
fn peaceful(content: &Content) -> Content {
    let calm = |enemy: &str| {
        let change = |field, value| Change::new(Kind::Enemy, Some(enemy), field, value);
        let sight = change("/pursuit/sight_units", json!(UNITS_PER_TILE));
        let power = change("/attack/power_points", json!(1));
        [change("/ram", json!(null)), sight, power]
    };
    let enemies = content.enemies().iter();
    let changes: Vec<_> = enemies.flat_map(|e| calm(e.id.as_str())).collect();
    content.with(&changes).unwrap()
}

/// The caravan comes while the traveller sleeps off a fall. Not a coin nor a piece is amiss after
/// any tick of the sleep, and it takes what it would have taken from the same shop anyway. What the
/// rescue costs goes past both.
#[test]
fn it_comes_while_the_traveller_sleeps() {
    let content = edited(&BRISK, Kind::Rescue, None, [("/asleep_minutes", 10)]);
    let mut visit = before_six(&content, 5);
    visit.earn(100);
    visit.buy("薬草軟膏");
    let rare = visit.sell_unknown();
    visit.sell("鉄製の鱗鎧");
    let mut awake = visit.clone();
    awake.until(six(5) - 1);
    let (_, mut awake) = receive(&mut awake, &content);

    let me = visit.world.control.0;
    visit.world.injure(me, 10_000, &mut Vec::new());
    while !visit.world.at_rest() {
        visit.until(visit.world.tick + 1);
    }
    let fell_asleep = visit.world.tick;
    let mut audit = visit.audit.clone();
    let (mut expected, mut ticks) = (None, 0);
    let defeat = visit.world.rescue_watched(&content, |world| {
        // All the bag is in the sack, so nothing the sleeper carries is out of its mind.
        audit.check(world).unwrap();
        ticks += 1;
        if world.tick + 1 == six(5) {
            expected = Some(foretold(world, &content, six(5)));
        } else if world.tick == six(5) {
            assert_eq!(Some(books(world)), expected);
        }
    });
    let defeat = defeat.unwrap();
    assert!(!defeat.left.is_empty() && defeat.paid_money > 0);
    let rescuer = visit.world.individuals.rescuer().unwrap();
    *awake.money.get_mut(&rescuer).unwrap() += defeat.paid_money;
    assert_eq!(visit.world.tick, fell_asleep + ticks);
    assert!(fell_asleep < six(5) - 1 && visit.world.tick > six(5));
    visit.audit = audit;
    visit.audit.check(&visit.world).unwrap();
    assert_eq!(books(&visit.world), awake);
    assert_eq!(Some(&awake), expected.as_ref());

    // Awake at the shop it finds the shelf as it is.
    let dir = tempfile::tempdir().unwrap();
    visit.world = reopen(&visit.world, &content, &dir.path().join("journey"));
    let store = store(&mut visit.world);
    visit.put(store);
    visit.meet_again();
    assert!(!visit.shown(rare));
    assert_eq!(visit.count("薬草軟膏"), 3);
}

/// The rules of the visits hold for the journey, so a record under others is refused and kept.
/// What the house and the shop began with is history: another shop's range does not become this
/// one's.
#[test]
fn a_journey_keeps_the_caravan_it_began_with() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("journey");
    let mut visit = before_six(&BRISK, 5);
    visit.earn(100);
    visit.buy("薬草軟膏");
    let armor = visit.sell("鉄製の鱗鎧");
    visit.world.save_with(&path, defs(&BRISK)).unwrap();
    let bytes = std::fs::read(&path).unwrap();
    for (field, value) in [
        ("/visit_hours", json!([6])),
        ("/least_stay_minutes", json!(2)),
        ("/visit_money", json!(4999)),
        ("/pays_permille", json!(601)),
        ("/asks_permille", json!(501)),
    ] {
        let other = tuned(&BRISK, [(field, value)]);
        let read = World::resume_with(&path, defs(&other)).err();
        assert!(matches!(read, Some(SaveError::IncompatibleDefinitions)));
        let wrote = visit.world.save_with(&path, defs(&other)).err();
        assert!(matches!(wrote, Some(SaveError::IncompatibleDefinitions)));
        let elsewhere = dir.path().join("elsewhere");
        let wrote = visit.world.save_with(&elsewhere, defs(&other)).err();
        assert!(matches!(wrote, Some(SaveError::LiveDefinitions)));
        assert!(!elsewhere.exists());
        assert_eq!(std::fs::read(&path).unwrap(), bytes);
    }
    let salve = |count| json!([{"item": "salve", "count": count}]);
    let armor_too = json!([{"gear": {
        "item": "scale_armor", "material": "iron", "worn_points": 0, "labelled": true,
    }}]);
    let other = BRISK.with(&[
        Change::new(Kind::TradingHouse, None, "/money", 1),
        Change::new(Kind::TradingHouse, None, "/supplies", salve(1)),
        Change::new(Kind::Shop, None, "/stock", armor_too),
    ]);
    let other = other.unwrap();
    let mut back = visit.clone();
    back.world = World::resume_with(&path, defs(&other)).unwrap();
    for own in [&mut visit, &mut back] {
        own.until(six(5) - 1);
        receive(own, &BRISK);
        assert!(!own.shown(armor));
        assert_eq!(own.count("薬草軟膏"), 3);
    }
    assert!(same(&visit.world, &back.world));
}

/// The audit knows the house for the one that is nowhere.
#[test]
fn a_house_with_a_place_or_other_money_is_found_out() {
    let visit = Visit::new(&BRISK);
    let me = visit.world.control.0;
    let own = books(&visit.world);
    let piece = own.with(own.house)[0];
    for (spoil, target, flaw) in [
        (Spoil::Settled, piece, Flaw::Changed),
        (Spoil::ShopSettled, piece, Flaw::Changed),
        (Spoil::Lost, piece, Flaw::Missing),
        (Spoil::NoCarrier, own.house, Flaw::Changed),
        (Spoil::NoCarrier, own.shop, Flaw::Changed),
    ] {
        let mut broken = visit.clone();
        broken.world.individuals.spoil(spoil, target, me);
        let found = broken.audit.check(&broken.world).unwrap_err();
        assert_eq!(found.flaw, flaw, "{spoil:?}");
    }
    // The rescuer is nowhere either.
    let rescuer = visit.world.individuals.rescuer().unwrap();
    for (spoil, flaw) in [
        (Spoil::RescuerSettled, Flaw::Changed),
        (Spoil::BodyLost, Flaw::Missing),
    ] {
        let mut broken = visit.clone();
        let body = if spoil == Spoil::BodyLost {
            rescuer
        } else {
            me
        };
        broken.world.individuals.spoil(spoil, piece, body);
        let found = broken.audit.check(&broken.world).unwrap_err();
        assert_eq!(found.flaw, flaw, "{spoil:?}");
    }
    let mut richer = visit.clone();
    let money = own.money[&own.house];
    richer.world.individuals.fund(own.house, money + 1);
    let found = richer.audit.check(&richer.world).unwrap_err();
    assert_eq!(found.flaw, Flaw::Money);
}
